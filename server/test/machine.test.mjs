import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { busiestPrograms, countTraffic, machineStats, readCpuTimes, readNetCounters } from '../machine.mjs';

test('network counters add up every interface but loopback', () => {
  const text = `Inter-|   Receive                                                |  Transmit
 face |bytes    packets errs drop fifo frame compressed multicast|bytes    packets errs drop fifo colls carrier compressed
    lo: 5000 10 0 0 0 0 0 0 5000 10 0 0 0 0 0 0
  eth0: 1000 5 0 0 0 0 0 0 3000 7 0 0 0 0 0 0
  eth1: 200 1 0 0 0 0 0 0 400 2 0 0 0 0 0 0`;
  assert.deepEqual(readNetCounters(text), { rx: 1200, tx: 3400 });
});

test("the month's traffic survives restarts and starts again each month", () => {
  let s = countTraffic(null, { rx: 100, tx: 1000 }, '2026-12'); // first look: nothing counted yet
  assert.equal(s.out, 0);
  s = countTraffic(s, { rx: 150, tx: 1500 }, '2026-12');
  assert.deepEqual([s.in, s.out], [50, 500]);
  s = countTraffic(s, { rx: 20, tx: 300 }, '2026-12'); // machine restarted: counters began again
  assert.deepEqual([s.in, s.out], [70, 800]);
  s = countTraffic(s, { rx: 30, tx: 400 }, '2027-01'); // new month: starts again (with what came since the last look)
  assert.deepEqual([s.month, s.in, s.out], ['2027-01', 10, 100]);
  s = countTraffic(s, { rx: 40, tx: 450 }, '2027-01');
  assert.deepEqual([s.in, s.out], [20, 150]);
});

test('a snapshot has the machine numbers', () => {
  const m = machineStats({ dataDir: mkdtempSync(join(tmpdir(), 'machine-')), everyMs: 60e3 });
  const s = m.snapshot();
  m.stop();
  assert.ok(s.cores >= 1);
  assert.ok(s.memory.total > 0 && s.memory.used > 0);
  assert.ok(s.disk.total > 0);
  assert.ok(Array.isArray(s.warnings));
});

test('low-priority work is counted apart from ordinary work', () => {
  // user nice system idle iowait irq softirq steal
  const t = readCpuTimes('cpu  100 50 20 800 10 5 15 0\ncpu0 1 2 3 4\n');
  assert.deepEqual(t, { busy: 140, background: 50, all: 1000 });
});

test('the busiest programs are added up by name, as a share of the whole machine', () => {
  const before = new Map([['1', { name: 'livekit-server', ticks: 100 }], ['2', { name: 'ffmpeg', ticks: 0 }], ['3', { name: 'ffmpeg', ticks: 10 }], ['4', { name: 'sleepy', ticks: 5 }]]);
  const after = new Map([['1', { name: 'livekit-server', ticks: 130 }], ['2', { name: 'ffmpeg', ticks: 40 }], ['3', { name: 'ffmpeg', ticks: 30 }], ['4', { name: 'sleepy', ticks: 5 }], ['5', { name: 'new', ticks: 9 }]]);
  const list = busiestPrograms(before, after, 200, { name: (_, n) => n });
  assert.deepEqual(list, [{ name: 'ffmpeg', cpu: 30 }, { name: 'livekit-server', cpu: 15 }]);
});

test('no warning from a single busy moment', () => {
  const m = machineStats({ dataDir: mkdtempSync(join(tmpdir(), 'machine-')), everyMs: 60e3 });
  const s = m.snapshot();
  m.stop();
  assert.ok(!s.warnings.some(w => w.includes('processor')));
  assert.ok(Array.isArray(s.programs));
  assert.equal(typeof s.cpuBackground, 'number');
});
