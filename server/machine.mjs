// How the machine the server runs on is doing, for the admins' Statistics: traffic used this month (against the
// host's monthly allowance; Hetzner counts outgoing traffic), network speed right now, CPU, memory, disk and uptime,
// and warnings when something looks wrong.
//
// Network numbers come from Linux (/proc/net/dev); elsewhere they're left out. Linux counts bytes since the machine
// started, so the month's total is added up here (in DATA_DIR/traffic.json), and survives restarts and reboots.
// The live and test sites run on the same machine, so both show the same machine-wide numbers.
import { readFileSync, writeFileSync, statfsSync } from 'node:fs';
import { cpus, freemem, totalmem, uptime as machineUptime, loadavg } from 'node:os';
import { join } from 'node:path';

const TB = 1e12;

/** Bytes received and sent on all network interfaces but loopback since the machine started, or null off Linux. */
export function readNetCounters(text) {
  if (text == null) {
    try { text = readFileSync('/proc/net/dev', 'utf8'); } catch { return null; }
  }
  let rx = 0, tx = 0;
  for (const line of text.split('\n').slice(2)) {
    const [name, rest] = line.split(':');
    if (!rest || name.trim() === 'lo') continue;
    const f = rest.trim().split(/\s+/).map(Number);
    rx += f[0] || 0;
    tx += f[8] || 0;
  }
  return { rx, tx };
}

/**
 * Adds what was sent and received since the last look to the month's total. [state]: { month, in, out, lastRx,
 * lastTx }. A counter lower than last time means the machine restarted: all of it is new. A new month starts at zero.
 */
export function countTraffic(state, counters, month) {
  const next = state?.month === month ? { ...state } : { month, in: 0, out: 0 };
  if (state && state.lastRx != null) {
    next.in += counters.rx >= state.lastRx ? counters.rx - state.lastRx : counters.rx;
    next.out += counters.tx >= state.lastTx ? counters.tx - state.lastTx : counters.tx;
  }
  next.lastRx = counters.rx;
  next.lastTx = counters.tx;
  return next;
}

const cpuTimes = () => cpus().reduce((t, c) => {
  const { user, nice, sys, idle, irq } = c.times;
  t.busy += user + nice + sys + irq;
  t.all += user + nice + sys + idle + irq;
  return t;
}, { busy: 0, all: 0 });

export function machineStats({ dataDir, trafficLimitTB = 20, everyMs = 5000, now = () => Date.now() } = {}) {
  const file = dataDir && dataDir !== ':memory:' ? join(dataDir, 'traffic.json') : null;
  let traffic = null;
  try { if (file) traffic = JSON.parse(readFileSync(file, 'utf8')); } catch {}
  const month = () => new Date(now()).toISOString().slice(0, 7);

  // Sampled every few seconds: speed and CPU are what happened since the sample before.
  let last = { at: now(), net: readNetCounters(), cpu: cpuTimes() };
  let speed = { inMbps: 0, outMbps: 0 };
  let cpu = 0;
  let savedAt = 0;
  const sample = () => {
    const at = now(), net = readNetCounters(), times = cpuTimes();
    const seconds = Math.max((at - last.at) / 1000, 0.001);
    if (net && last.net) {
      speed = {
        inMbps: Math.max(0, net.rx - last.net.rx) * 8 / 1e6 / seconds,
        outMbps: Math.max(0, net.tx - last.net.tx) * 8 / 1e6 / seconds,
      };
    }
    const all = times.all - last.cpu.all;
    cpu = all > 0 ? (times.busy - last.cpu.busy) / all : 0;
    if (net) {
      traffic = countTraffic(traffic, net, month());
      if (file && at - savedAt > 60e3) {
        savedAt = at;
        try { writeFileSync(file, JSON.stringify(traffic)); } catch {}
      }
    }
    last = { at, net, cpu: times };
  };
  const timer = setInterval(sample, everyMs);
  timer.unref?.();

  return {
    stop: () => clearInterval(timer),
    snapshot() {
      const memory = { used: totalmem() - freemem(), total: totalmem() };
      let disk = null;
      try {
        const s = statfsSync(dataDir && dataDir !== ':memory:' ? dataDir : '/');
        disk = { used: (s.blocks - s.bfree) * s.bsize, total: s.blocks * s.bsize };
      } catch {}
      const limit = trafficLimitTB * TB;
      let monthly = null;
      if (traffic) {
        // At this month's pace, how much it comes to by the month's end.
        const d = new Date(now());
        const start = Date.UTC(d.getUTCFullYear(), d.getUTCMonth(), 1);
        const end = Date.UTC(d.getUTCFullYear(), d.getUTCMonth() + 1, 1);
        const done = Math.max((now() - start) / (end - start), 1 / 720);
        monthly = { month: traffic.month, out: traffic.out, in: traffic.in, limit, expected: traffic.out / done };
      }
      const warnings = [];
      if (cpu > 0.85) warnings.push(`The processor is very busy (${Math.round(cpu * 100)}%): voice may stutter. Time to rescale to a bigger server?`);
      if (memory.used / memory.total > 0.9) warnings.push(`Memory is almost full (${Math.round(memory.used / memory.total * 100)}%).`);
      if (disk && disk.used / disk.total > 0.85) warnings.push(`The disk is ${Math.round(disk.used / disk.total * 100)}% full.`);
      if (monthly && monthly.out > limit * 0.8) warnings.push(`${Math.round(monthly.out / limit * 100)}% of this month's traffic is used.`);
      else if (monthly && monthly.expected > limit) warnings.push(`At this pace, this month's traffic runs out before the month ends (about ${(monthly.expected / TB).toFixed(1)} TB of ${trafficLimitTB} TB).`);
      return {
        cpu: Math.round(cpu * 100),
        cores: cpus().length,
        load: loadavg().map(n => Math.round(n * 100) / 100),
        memory,
        disk,
        speed: last.net ? { inMbps: Math.round(speed.inMbps * 10) / 10, outMbps: Math.round(speed.outMbps * 10) / 10 } : null,
        traffic: monthly,
        uptime: Math.round(machineUptime()),
        serverUptime: Math.round(process.uptime()),
        warnings,
      };
    },
  };
}
