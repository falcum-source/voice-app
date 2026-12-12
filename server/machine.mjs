// How the machine the server runs on is doing, for the admins' Statistics: traffic used this month (against the
// host's monthly allowance; Hetzner counts outgoing traffic), network speed right now, CPU, memory, disk and uptime,
// and warnings when something looks wrong.
//
// Network numbers come from Linux (/proc/net/dev); elsewhere they're left out. Linux counts bytes since the machine
// started, so the month's total is added up here (in DATA_DIR/traffic.json), and survives restarts and reboots.
// The live and test sites run on the same machine, so both show the same machine-wide numbers.
import { readFileSync, writeFileSync, statfsSync, readdirSync, readlinkSync } from 'node:fs';
import { cpus, freemem, totalmem, uptime as machineUptime, loadavg } from 'node:os';
import { join } from 'node:path';
import { performance } from 'node:perf_hooks';
import { getHeapStatistics } from 'node:v8';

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

/**
 * Processor time since the machine started: [busy] is ordinary work, [background] is work at low priority (niced, such
 * as ffmpeg making videos smaller), which gives way to voice and the site. From /proc/stat on Linux (which also counts
 * network interrupts and time the host took back), else from Node.
 */
export function readCpuTimes(text) {
  if (text == null) {
    try { text = readFileSync('/proc/stat', 'utf8'); } catch {}
  }
  const line = text?.split('\n').find(l => l.startsWith('cpu '));
  if (line) {
    const [user, nice, system, idle, iowait = 0, irq = 0, softirq = 0, steal = 0] = line.trim().split(/\s+/).slice(1).map(Number);
    return { busy: user + system + irq + softirq + steal, background: nice, all: user + nice + system + idle + iowait + irq + softirq + steal };
  }
  return cpus().reduce((t, c) => {
    const { user, nice, sys, idle, irq } = c.times;
    t.busy += user + sys + irq;
    t.background += nice;
    t.all += user + nice + sys + idle + irq;
    return t;
  }, { busy: 0, background: 0, all: 0 });
}

/** Processor time each program has used (in clock ticks), keyed by process id, or null off Linux. */
export function readProcessTimes() {
  let pids;
  try { pids = readdirSync('/proc').filter(n => /^\d+$/.test(n)); } catch { return null; }
  const out = new Map();
  for (const pid of pids) {
    try {
      const text = readFileSync(`/proc/${pid}/stat`, 'utf8');
      // pid (name) state ...: the name may hold spaces and brackets, so split at the last ')'.
      const close = text.lastIndexOf(')');
      const name = text.slice(text.indexOf('(') + 1, close);
      const f = text.slice(close + 2).split(' ');
      out.set(pid, { name, ticks: Number(f[11]) + Number(f[12]) }); // utime + stime
    } catch {}
  }
  return out;
}

/** A program's name for the list; the live and test site servers are both `node`, so say which. */
function programName(pid, name) {
  if (name !== 'node') return name;
  try {
    const cwd = readlinkSync(`/proc/${pid}/cwd`);
    if (/\/test$/.test(cwd)) return 'node (test site)';
    if (/\/live$/.test(cwd)) return 'node (live site)';
  } catch {}
  return name;
}

/**
 * Which programs used the processor between two looks, as a share of the whole machine (all cores = 100), the
 * busiest first, at most [count], leaving out those under half a percent. Programs with the same name are added up.
 */
export function busiestPrograms(before, after, allTicks, { count = 5, name = programName } = {}) {
  if (!before || !after || allTicks <= 0) return [];
  return topShares(ticksByName(before, after, name), allTicks, count);
}

/** Processor ticks each program (by name, see programName) used between two looks. */
export function ticksByName(before, after, name = programName) {
  const byName = new Map();
  if (!before || !after) return byName;
  for (const [pid, p] of after) {
    const ticks = p.ticks - (before.get(pid)?.ticks ?? p.ticks);
    if (ticks <= 0) continue;
    const n = name(pid, p.name);
    byName.set(n, (byName.get(n) ?? 0) + ticks);
  }
  return byName;
}

function topShares(byName, allTicks, count) {
  if (allTicks <= 0) return [];
  return [...byName]
    .map(([n, ticks]) => ({ name: n, cpu: Math.round(ticks / allTicks * 1000) / 10 }))
    .filter(p => p.cpu >= 0.5)
    .sort((a, b) => b.cpu - a.cpu)
    .slice(0, count);
}

// ---------- Busy times ----------
// What was going on each time the processor stayed busy, kept for two weeks (DATA_DIR/busy-times.json), so a busy
// evening can be looked into afterwards instead of only while it's happening. A busy time starts when the last
// minute averaged BUSY_FROM or more, and ends when it's back under BUSY_UNTIL. For each: how busy, the busiest
// programs over all of it, the network speed, and this site's own server: how much of its one thread it used, its
// memory, and which of its addresses were asked for most (a site server stuck asking itself, or its apps asking it,
// over and over shows there). Both sites keep their own record of the same machine-wide busy times.
const BUSY_FROM = 0.85;
const BUSY_UNTIL = 0.6;
const BUSY_KEEP_MS = 14 * 864e5;
const BUSY_KEEP = 200;

/**
 * Follows busy times from samples. [sample]({ at, cpu (0..1 of the whole machine), minute (the last minute's
 * average, null until a whole minute is known), allTicks, programs: Map name → ticks, net: { inMbps, outMbps } | null,
 * site: { busy (0..1 of one core), heapMB, heapLimitMB }, requests: Map route → count }). [list]() gives what's kept
 * (the newest first, one under way with `to: null`).
 */
export function busyTimes({ kept = [], keepMs = BUSY_KEEP_MS, keep = BUSY_KEEP, onEnd = () => {} } = {}) {
  let log = kept.filter(b => b && Number.isFinite(b.from) && b.to != null);
  let now = null; // the busy time under way
  const summary = (b, to) => ({
    from: b.from, to,
    cpu: Math.round(b.cpu / b.samples * 100),
    peak: Math.round(b.peak * 100),
    programs: topShares(b.programs, b.allTicks, 6),
    ...(b.netSamples && { inMbps: Math.round(b.inMbps / b.netSamples * 10) / 10, outMbps: Math.round(b.outMbps / b.netSamples * 10) / 10 }),
    site: {
      busy: Math.round(b.siteBusy / b.samples * 100),
      ...(b.heapMB != null && { heapMB: b.heapMB, heapLimitMB: b.heapLimitMB }),
      requests: [...b.requests].sort((x, y) => y[1] - x[1]).slice(0, 8)
        .map(([route, n]) => ({ route, perMinute: Math.round(n / Math.max((b.last - b.from) / 60e3, 1) * 10) / 10 })),
    },
  });
  return {
    sample({ at, cpu, minute, allTicks, programs, net, site, requests }) {
      if (!now) {
        if (minute == null || minute < BUSY_FROM) return;
        now = { from: at - 60e3, last: at, samples: 0, cpu: 0, peak: 0, allTicks: 0, programs: new Map(), netSamples: 0,
          inMbps: 0, outMbps: 0, siteBusy: 0, heapMB: null, heapLimitMB: null, requests: new Map() };
      }
      now.last = at;
      now.samples++;
      now.cpu += cpu;
      now.peak = Math.max(now.peak, cpu);
      now.allTicks += allTicks;
      for (const [n, t] of programs ?? []) now.programs.set(n, (now.programs.get(n) ?? 0) + t);
      if (net) { now.netSamples++; now.inMbps += net.inMbps; now.outMbps += net.outMbps; }
      now.siteBusy += site?.busy ?? 0;
      if (site?.heapMB != null && site.heapMB >= (now.heapMB ?? 0)) { now.heapMB = site.heapMB; now.heapLimitMB = site.heapLimitMB; }
      for (const [r, n] of requests ?? []) now.requests.set(r, (now.requests.get(r) ?? 0) + n);
      if (minute != null && minute < BUSY_UNTIL) {
        log = [summary(now, at), ...log].filter(b => at - b.to < keepMs).slice(0, keep);
        now = null;
        onEnd(log);
      }
    },
    list: () => now ? [summary(now, null), ...log] : log,
  };
}

export function machineStats({ dataDir, trafficLimitTB = 20, everyMs = 5000, now = () => Date.now() } = {}) {
  const file = dataDir && dataDir !== ':memory:' ? join(dataDir, 'traffic.json') : null;
  let traffic = null;
  try { if (file) traffic = JSON.parse(readFileSync(file, 'utf8')); } catch {}
  const busyFile = file && join(dataDir, 'busy-times.json');
  let keptBusy = [];
  try { if (busyFile) keptBusy = JSON.parse(readFileSync(busyFile, 'utf8')); } catch {}
  const busy = busyTimes({
    kept: Array.isArray(keptBusy) ? keptBusy : [],
    onEnd: list => { try { if (busyFile) writeFileSync(busyFile, JSON.stringify(list)); } catch {} },
  });
  // This site's own server: how busy its one thread was (event loop), and which addresses were asked for, since the
  // last sample (see countRequest).
  let elu = performance.eventLoopUtilization();
  let requests = new Map();
  const month = () => new Date(now()).toISOString().slice(0, 7);

  // Sampled every few seconds: speed and CPU are what happened since the sample before.
  let last = { at: now(), net: readNetCounters(), cpu: readCpuTimes(), procs: readProcessTimes() };
  let speed = { inMbps: 0, outMbps: 0 };
  let cpu = 0, background = 0;
  let programs = [];
  // The last minute of samples, so a short spike doesn't set off the warning.
  const recent = [];
  const minuteSamples = Math.max(1, Math.round(60e3 / everyMs));
  let savedAt = 0;
  const sample = () => {
    const at = now(), net = readNetCounters(), times = readCpuTimes(), procs = readProcessTimes();
    const seconds = Math.max((at - last.at) / 1000, 0.001);
    if (net && last.net) {
      speed = {
        inMbps: Math.max(0, net.rx - last.net.rx) * 8 / 1e6 / seconds,
        outMbps: Math.max(0, net.tx - last.net.tx) * 8 / 1e6 / seconds,
      };
    }
    const all = times.all - last.cpu.all;
    cpu = all > 0 ? (times.busy - last.cpu.busy) / all : 0;
    background = all > 0 ? (times.background - last.cpu.background) / all : 0;
    recent.push(cpu);
    if (recent.length > minuteSamples) recent.shift();
    // /proc/stat counts ticks over all cores; a program's ticks are on the same clock.
    const byName = ticksByName(last.procs, procs);
    programs = topShares(byName, all, 5);
    const eluNow = performance.eventLoopUtilization();
    const siteBusy = performance.eventLoopUtilization(eluNow, elu).utilization;
    elu = eluNow;
    const heap = getHeapStatistics();
    busy.sample({
      at, cpu, minute: recent.length >= minuteSamples ? recent.reduce((a, b) => a + b, 0) / recent.length : null,
      allTicks: all, programs: byName,
      net: net && last.net ? speed : null,
      site: { busy: siteBusy, heapMB: Math.round(heap.used_heap_size / 1e6), heapLimitMB: Math.round(heap.heap_size_limit / 1e6) },
      requests,
    });
    requests = new Map();
    if (net) {
      traffic = countTraffic(traffic, net, month());
      if (file && at - savedAt > 60e3) {
        savedAt = at;
        try { writeFileSync(file, JSON.stringify(traffic)); } catch {}
      }
    }
    last = { at, net, cpu: times, procs };
  };
  const timer = setInterval(sample, everyMs);
  timer.unref?.();

  return {
    stop: () => clearInterval(timer),
    // Counts a request to this site by its route (e.g. 'GET /api/groups/:groupId'), for the busy times.
    countRequest(route) {
      if (requests.size < 500 || requests.has(route)) requests.set(route, (requests.get(route) ?? 0) + 1);
    },
    // The busy times kept (see busyTimes), the newest first.
    busyTimes: () => busy.list(),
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
      // Only when it has stayed busy for the last minute; low-priority work (videos) gives way and isn't counted.
      const minute = recent.length ? recent.reduce((a, b) => a + b, 0) / recent.length : cpu;
      if (recent.length >= minuteSamples && minute > 0.85) {
        const top = programs[0] ? ` Busiest: ${programs[0].name} (${programs[0].cpu}%).` : '';
        warnings.push(`The processor has been very busy for the last minute (${Math.round(minute * 100)}%): voice may stutter.${top} Time for a bigger server?`);
      }
      if (memory.used / memory.total > 0.9) warnings.push(`Memory is almost full (${Math.round(memory.used / memory.total * 100)}%).`);
      if (disk && disk.used / disk.total > 0.85) warnings.push(`The disk is ${Math.round(disk.used / disk.total * 100)}% full.`);
      if (monthly && monthly.out > limit * 0.8) warnings.push(`${Math.round(monthly.out / limit * 100)}% of this month's traffic is used.`);
      else if (monthly && monthly.expected > limit) warnings.push(`At this pace, this month's traffic runs out before the month ends (about ${(monthly.expected / TB).toFixed(1)} TB of ${trafficLimitTB} TB).`);
      return {
        cpu: Math.round(cpu * 100),
        cpuMinute: Math.round((recent.length ? recent.reduce((a, b) => a + b, 0) / recent.length : cpu) * 100),
        cpuBackground: Math.round(background * 100),
        programs,
        cores: cpus().length,
        load: loadavg().map(n => Math.round(n * 100) / 100),
        memory,
        disk,
        speed: last.net ? { inMbps: Math.round(speed.inMbps * 10) / 10, outMbps: Math.round(speed.outMbps * 10) / 10 } : null,
        traffic: monthly,
        uptime: Math.round(machineUptime()),
        serverUptime: Math.round(process.uptime()),
        warnings,
        // When the processor stayed busy in the last two weeks, and what was busy then (see busyTimes).
        busyTimes: busy.list().slice(0, 20),
      };
    },
  };
}
