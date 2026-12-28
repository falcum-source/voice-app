// Growth charts in Statistics: how many people are online and in voice over time, who uses Destinova each day, and
// sign-ups, accounts and messages per hour, day or week.
//
// Online and voice can't be worked out afterwards, so they're recorded from now on: looked at every minute, and every
// few minutes a row (stats_samples) keeps the average and the most in that time. Who used Destinova on a Belgian day
// (and who joined voice) is noted in stats_active, kept only ACTIVE_KEEP_DAYS: long enough to count the people of the
// last week and month. Those counts are kept per day as plain numbers (stats_days), about a year like the samples.
// Sign-ups, accounts and messages come from the tables themselves, so their charts go back to the start.
import { Worker } from 'node:worker_threads';
import { growthSamples } from './core.mjs';
import { dayKey, dayBefore } from './streaks.mjs';

const KEEP_DAYS = 400;
const ACTIVE_KEEP_DAYS = 31;
const HOUR = 3600e3;

export const RANGES = {
  '24h': { label: 'last 24 hours', days: 1 },
  '7d': { label: 'last 7 days', days: 7 },
  '30d': { label: 'last 30 days', days: 30 },
  '90d': { label: 'last 90 days', days: 90 },
  '365d': { label: 'last year', days: 364 },
};

const offsetFormat = new Intl.DateTimeFormat('en-US', { timeZone: 'Europe/Brussels', timeZoneName: 'longOffset' });
/// How far Belgian time is ahead of UTC at [ms], in ms.
const offsetAt = ms => {
  const name = offsetFormat.formatToParts(new Date(ms)).find(p => p.type === 'timeZoneName')?.value ?? '';
  const m = /GMT([+-])(\d\d):(\d\d)/.exec(name);
  return m ? (m[1] === '-' ? -1 : 1) * (Number(m[2]) * 60 + Number(m[3])) * 60e3 : 0;
};
/// When the Belgian day [key] ('YYYY-MM-DD') starts.
export const startOf = key => {
  const midnightUtc = Date.parse(`${key}T00:00:00Z`);
  return midnightUtc - offsetAt(midnightUtc);
};
const dayAfter = key => new Date(Date.parse(`${key}T00:00:00Z`) + 86400e3).toISOString().slice(0, 10);
/// The [n] Belgian days up to and with [today], oldest first.
const lastDays = (today, n) => {
  const days = [today];
  while (days.length < n) days.unshift(dayBefore(days[0]));
  return days;
};

/// The stretches of time a chart of [range] is cut into, oldest first: { from, to, days } (days: the Belgian days it
/// covers, only for whole days).
export function bucketsFor(range, at) {
  if (range === '24h') {
    const hour = Math.floor(at / HOUR) * HOUR;
    return Array.from({ length: 24 }, (_, i) => ({ from: hour - (23 - i) * HOUR, to: hour - (22 - i) * HOUR, days: null }));
  }
  const days = lastDays(dayKey(at), RANGES[range].days);
  if (range === '7d') {
    return days.flatMap(day => {
      const start = startOf(day), end = startOf(dayAfter(day));
      return [0, 6, 12, 18].map(h => ({ from: start + h * HOUR, to: h === 18 ? end : start + (h + 6) * HOUR, days: null }));
    }).filter(b => b.from <= at); // today's later slots haven't started: no empty bars ending at 18:00
  }
  const size = range === '365d' ? 7 : 1;
  const out = [];
  for (let i = 0; i < days.length; i += size) {
    const group = days.slice(i, i + size);
    out.push({ from: startOf(group[0]), to: startOf(dayAfter(group.at(-1))), days: group });
  }
  return out;
}

export function createGrowth({ db, now = Date.now, online, inVoice = async () => null, tickMs = 60e3, ticksPerRow = 5, readOnly = false }) {
  const q = {
    addSample: db.prepare(`INSERT OR REPLACE INTO stats_samples (at, minutes, online_avg, online_peak, voice_avg, voice_peak, rooms_peak)
      VALUES (?, ?, ?, ?, ?, ?, ?)`),
    samples: db.prepare('SELECT at, minutes, online_avg, online_peak, voice_avg, voice_peak, rooms_peak FROM stats_samples WHERE at > ? AND at <= ? ORDER BY at'),
    earliest: db.prepare('SELECT MIN(at) AS at FROM stats_samples WHERE at > ? AND at <= ?'),
    latest: db.prepare('SELECT MAX(at) AS at FROM stats_samples WHERE at > ? AND at <= ?'),
    firstSample: db.prepare('SELECT MIN(at) AS at FROM stats_samples'),
    markActive: db.prepare('INSERT OR IGNORE INTO stats_active (day, user_id) VALUES (?, ?)'),
    markVoice: db.prepare(`INSERT INTO stats_active (day, user_id, voice) VALUES (?, ?, 1)
      ON CONFLICT (day, user_id) DO UPDATE SET voice = 1 WHERE voice != 1`),
    activeBetween: db.prepare('SELECT COUNT(DISTINCT user_id) AS n FROM stats_active WHERE day >= ? AND day <= ?'),
    dayCounts: db.prepare('SELECT COUNT(*) AS active, SUM(voice) AS voice FROM stats_active WHERE day = ?'),
    saveDay: db.prepare(`INSERT INTO stats_days (day, active, voice_users, active_week, active_month) VALUES (?, ?, ?, ?, ?)
      ON CONFLICT(day) DO UPDATE SET active = excluded.active, voice_users = excluded.voice_users,
        active_week = excluded.active_week, active_month = excluded.active_month
      WHERE active != excluded.active OR voice_users != excluded.voice_users
        OR active_week != excluded.active_week OR active_month != excluded.active_month`),
    days: db.prepare('SELECT * FROM stats_days WHERE day >= ? AND day <= ?'),
    firstDay: db.prepare('SELECT MIN(day) AS day FROM stats_days'),
    signups: db.prepare("SELECT COUNT(*) AS n FROM users WHERE created_at >= ? AND created_at < ? AND id != 'deleted'"),
    accountsBefore: db.prepare("SELECT COUNT(*) AS n FROM users WHERE created_at < ? AND id != 'deleted'"),
    messages: db.prepare('SELECT COUNT(*) AS n FROM messages WHERE created_at >= ? AND created_at < ? AND kind IS NULL'),
    pruneSamples: db.prepare('DELETE FROM stats_samples WHERE at < ?'),
    pruneDays: db.prepare('DELETE FROM stats_days WHERE day < ?'),
    pruneActive: db.prepare('DELETE FROM stats_active WHERE day < ?'),
  };
  // Older Node 22 releases only return objects. Arrays avoid creating seven
  // named properties per sample on servers with a full year of history.
  q.samples.setReturnArrays?.(true);
  const count = (stmt, ...args) => stmt.get(...args).n;

  // Who has been marked today already, so each person costs one write a day (and one more if they join voice).
  let today = null, todayEnds = 0;
  const marked = new Set(), voiced = new Set();
  const day = () => {
    const t = now();
    if (t >= todayEnds) {
      today = dayKey(t);
      todayEnds = startOf(dayAfter(today));
      marked.clear();
      voiced.clear();
    }
    return today;
  };

  /// Today's and yesterday's counts, from who was noted (yesterday's last minutes are only in after midnight).
  let savedThrough;
  function saveDays() {
    const key = dayKey(now());
    if (savedThrough === key) return;
    for (const d of [dayBefore(key), key]) {
      const { active, voice } = q.dayCounts.get(d);
      if (!active) continue;
      const back = n => lastDays(d, n)[0];
      q.saveDay.run(d, active, voice, count(q.activeBetween, back(7), d), count(q.activeBetween, back(30), d));
    }
    savedThrough = key;
  }

  // The minutes since the last row.
  const fresh = () => ({ since: now(), ticks: 0, onlineSum: 0, onlinePeak: 0, voiceSum: 0, voiceTicks: 0, voicePeak: null, roomsPeak: null });
  let acc = fresh();
  let lastPrune = 0;

  async function tick() {
    const people = online();
    const voice = await inVoice().catch(() => null);
    acc.ticks++;
    acc.onlineSum += people;
    acc.onlinePeak = Math.max(acc.onlinePeak, people);
    if (voice) {
      acc.voiceTicks++;
      acc.voiceSum += voice.people;
      acc.voicePeak = Math.max(acc.voicePeak ?? 0, voice.people);
      acc.roomsPeak = Math.max(acc.roomsPeak ?? 0, voice.rooms);
    }
    if (acc.ticks >= ticksPerRow) flush();
  }

  let generation = 0;
  function flush() {
    const t = now();
    const prune = t - lastPrune > HOUR;
    db.exec('SAVEPOINT growth_flush');
    try {
      if (acc.ticks) {
        q.addSample.run(t, Math.max(1, (t - acc.since) / 60e3), acc.onlineSum / acc.ticks, acc.onlinePeak,
          acc.voiceTicks ? acc.voiceSum / acc.voiceTicks : null, acc.voicePeak, acc.roomsPeak);
      }
      saveDays();
      if (prune) {
        q.pruneSamples.run(t - KEEP_DAYS * 24 * HOUR);
        q.pruneDays.run(dayKey(t - KEEP_DAYS * 24 * HOUR));
        q.pruneActive.run(lastDays(dayKey(t), ACTIVE_KEEP_DAYS)[0]);
      }
      db.exec('RELEASE growth_flush');
    } catch (error) {
      savedThrough = null;
      db.exec('ROLLBACK TO growth_flush; RELEASE growth_flush');
      throw error;
    }
    if (prune) lastPrune = t;
    if (prune || acc.ticks) generation++;
    acc = fresh();
  }

  let timer = null;
  if (tickMs > 0) {
    timer = setInterval(() => void tick().catch(error => console.error('Growth sample failed:', error.message)), tickMs);
    timer.unref?.();
  }

  const round = (n, places = 1) => Math.round(n * 10 ** places) / 10 ** places;

  /// Active people over these days: on an average day, and in the week and month up to the last of them.
  function fromDays(dayList, byDay) {
    const rows = (dayList ?? []).map(d => byDay.get(d)).filter(Boolean);
    if (!rows.length) return { active: null, voiceUsers: null, activeWeek: null, activeMonth: null };
    const last = byDay.get(dayList.at(-1)) ?? rows.at(-1);
    return {
      active: round(rows.reduce((a, r) => a + r.active, 0) / rows.length),
      voiceUsers: round(rows.reduce((a, r) => a + r.voice_users, 0) / rows.length),
      activeWeek: last.active_week,
      activeMonth: last.active_month,
    };
  }

  // The recorder appends samples, occasionally replacing one at the same
  // timestamp. Its generation covers replacements and pruning. Indexed bounds
  // also catch moving comparison windows, without rescanning a year of rows.
  const cache = new Map();
  function sampleStats(key, start, end, intervals, summary) {
    const first = q.earliest.get(start, end).at, last = q.latest.get(start, end).at;
    const entry = cache.get(key);
    if (entry && entry.generation === generation && entry.first === first && entry.last === last &&
        (!summary || entry.start === start)) return entry.values;
    const values = growthSamples(q.samples.all(start, end), intervals, summary);
    cache.set(key, { generation, start, first, last, values });
    return values;
  }

  /// The charts' numbers for [range] and the same stretch before it.
  function history(range, t = now(), revision = generation) {
    if (!Object.hasOwn(RANGES, range)) range = '7d';
    if (!readOnly) saveDays();
    if (readOnly) generation = revision;
    const buckets = bucketsFor(range, t);
    const from = buckets[0].from;
    const n = RANGES[range].days;
    const days = lastDays(dayKey(t), n);
    const daysBefore = lastDays(dayBefore(days[0]), n);
    const byDay = new Map(q.days.all(daysBefore[0], days.at(-1)).map(r => [r.day, r]));
    const samples = sampleStats(range, from, t, buckets, true);
    const current = samples.at(-1);
    let accounts = count(q.accountsBefore, from);
    const points = buckets.map((b, i) => {
      const signups = count(q.signups, b.from, b.to);
      accounts += signups;
      return {
        from: b.from,
        to: b.to,
        ...samples[i],
        ...fromDays(b.days, byDay),
        signups,
        accounts,
        messages: count(q.messages, b.from, b.to),
      };
    });
    // The whole stretch and the one before it. Active people go by whole Belgian days (today is one).
    const length = t - from;
    const totals = (start, end, dayList, sampleTotals) => ({
      ...sampleTotals,
      ...fromDays(dayList, byDay),
      signups: count(q.signups, start, end),
      messages: count(q.messages, start, end),
      accounts: count(q.accountsBefore, end),
    });
    const previous = sampleStats(range + '-before', from - length, from, [{ from: from - length, to: from }], false)[0];
    return {
      range,
      label: RANGES[range].label,
      recordedSince: q.firstSample.get().at ?? null,
      activeSince: q.firstDay.get().day ?? null,
      points,
      summary: { now: totals(from, t, days, current), before: totals(from - length, from, daysBefore, previous) },
    };
  }

  // A file-backed server has WAL enabled, so a separate read-only connection
  // can compute a consistent chart without stopping the request thread.
  const file = !readOnly && db.prepare('PRAGMA database_list').all().find(row => row.name === 'main')?.file;
  let reader;
  function historyAsync(range) {
    if (!file) return history(range);
    saveDays();
    reader ??= chartReader(file);
    return reader.request(range, now(), generation);
  }

  return {
    /// [userId] used Destinova just now.
    seen(userId) {
      const d = day();
      if (marked.has(userId)) return;
      try {
        if (q.markActive.run(d, userId).changes) savedThrough = null;
        marked.add(userId);
      } catch { /* not an account (any more) */ }
    },
    /// [userId] joined voice just now.
    joinedVoice(userId) {
      const d = day();
      if (voiced.has(userId)) return;
      try {
        if (q.markVoice.run(d, userId).changes) savedThrough = null;
        voiced.add(userId);
        marked.add(userId);
      } catch { /* not an account (any more) */ }
    },
    // Account deletion cascades into stats_active.
    removed(userId) {
      marked.delete(userId);
      voiced.delete(userId);
      savedThrough = null;
    },
    tick,
    flush,
    history,
    historyAsync,
    stop() { clearInterval(timer); return reader?.stop(); },
  };
}

// One lazy reader per active server, no pool of concurrent year-long scans.
function chartReader(file) {
  let worker, idleTimer, sequence = 0;
  const pending = new Map();
  function start() {
    const thread = new Worker(new URL('./growth-worker.mjs', import.meta.url), { workerData: file });
    thread.on('message', ({ id, result, error }) => {
      const job = pending.get(id);
      if (!job) return;
      pending.delete(id);
      if (error) job.reject(new Error(error));
      else job.resolve(result);
      if (!pending.size) {
        thread.unref();
        // Release the worker heap, WASM scratch buffer and SQLite connection
        // when no administrator is looking at charts any more.
        idleTimer = setTimeout(() => {
          if (worker !== thread || pending.size) return;
          worker = null;
          void thread.terminate();
        }, 60000);
        idleTimer.unref();
      }
    });
    function closed(error) {
      if (worker !== thread) return;
      worker = null;
      for (const job of pending.values()) job.reject(error);
      pending.clear();
    }
    thread.on('error', closed);
    thread.on('exit', () => closed(new Error('Statistics reader stopped')));
    return thread;
  }
  return {
    request(range, at, revision) {
      clearTimeout(idleTimer);
      worker ??= start();
      worker.ref();
      const id = ++sequence;
      return new Promise((resolve, reject) => {
        worker.postMessage({ id, range, at, revision });
        pending.set(id, { resolve, reject });
      });
    },
    stop() { clearTimeout(idleTimer); return worker?.terminate(); },
  };
}
