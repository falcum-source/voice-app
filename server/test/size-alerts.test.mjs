// The owners are told when the server's disk or this month's traffic is getting full (size-alerts.mjs).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { sizeAlerts, createSizeAlerts } from '../size-alerts.mjs';
import { openDatabase } from '../db.mjs';

const GB = 1e9, TB = 1e12;
const disk = share => ({ disk: { used: share * 80 * GB, total: 80 * GB } });
const traffic = (out, { month = '2026-12', expected = out } = {}) => ({ traffic: { month, out: out * TB, limit: 20 * TB, expected: expected * TB } });

test('the disk is told once per step, and again only after going back under it', () => {
  let r = sizeAlerts(disk(0.5));
  assert.equal(r.alerts.length, 0);
  r = sizeAlerts(disk(0.72), r.told);
  assert.equal(r.alerts.length, 1);
  assert.match(r.alerts[0].title, /72% full/);
  assert.match(r.alerts[0].body, /R2/);
  assert.equal(sizeAlerts(disk(0.75), r.told).alerts.length, 0);
  r = sizeAlerts(disk(0.91), r.told);
  assert.equal(r.alerts.length, 1);
  r = sizeAlerts(disk(0.6), r.told);
  assert.equal(r.told.disk, 0);
  assert.equal(sizeAlerts(disk(0.7), r.told).alerts.length, 1);
});

test('traffic is told at 70% and 90% (or on pace to run out), once a month', () => {
  let r = sizeAlerts(traffic(5, { expected: 25 }));
  assert.match(r.alerts[0].title, /on pace/);
  assert.equal(sizeAlerts(traffic(6, { expected: 25 }), r.told).alerts.length, 0);
  r = sizeAlerts(traffic(14.5), r.told);
  assert.match(r.alerts[0].title, /73% of this month/);
  assert.equal(sizeAlerts(traffic(15), r.told).alerts.length, 0);
  r = sizeAlerts(traffic(18.2), r.told);
  assert.equal(r.alerts.length, 1);
  // A new month starts over.
  assert.equal(sizeAlerts(traffic(14.5, { month: '2027-01' }), r.told).alerts.length, 1);
});

test('alerts go to the owners by push and email, and survive a restart without repeating', () => {
  const db = openDatabase(':memory:');
  const pushed = [], mailed = [];
  let share = 0.82;
  const make = () => createSizeAlerts({
    db, machine: { snapshot: () => disk(share) }, ownerIds: () => ['owner'],
    push: (ids, alert) => pushed.push([ids, alert.title]), email: alert => mailed.push(alert.title),
    everyMs: 3600e3, log: {},
  });
  const a = make();
  assert.equal(a.check().length, 1);
  assert.deepEqual(pushed[0][0], ['owner']);
  assert.equal(mailed.length, 1);
  a.stop();
  const b = make();
  assert.equal(b.check().length, 0);
  share = 0.93;
  assert.equal(b.check().length, 1);
  b.stop();
});
