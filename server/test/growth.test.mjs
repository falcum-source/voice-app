// The growth charts in Statistics: online and voice recorded over time, active people per day, sign-ups and messages.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';
import { createGrowth, bucketsFor, startOf } from '../growth.mjs';

test('chart stretches follow Belgian days, also over a clock change', () => {
  // 2026-10-25 is the day Belgium goes back from summer time: 25 hours long.
  assert.equal(new Date(startOf('2026-10-25')).toISOString(), '2026-10-24T22:00:00.000Z');
  assert.equal(new Date(startOf('2026-10-26')).toISOString(), '2026-10-25T23:00:00.000Z');
  const at = Date.parse('2026-12-12T15:30:00Z');
  const hours = bucketsFor('24h', at);
  assert.equal(hours.length, 24);
  assert.equal(hours.at(-1).to, Date.parse('2026-12-12T16:00:00Z'));
  const week = bucketsFor('7d', at);
  assert.equal(week.length, 27); // 16:30 in Belgium: today's 18:00 slot hasn't started
  assert.equal(week.at(-1).from, Date.parse('2026-12-12T11:00:00Z'));
  assert.equal(week[0].from, Date.parse('2026-12-05T23:00:00Z'));
  const month = bucketsFor('30d', at);
  assert.equal(month.length, 30);
  assert.deepEqual(month.at(-1).days, ['2026-12-12']);
  const year = bucketsFor('365d', at);
  assert.equal(year.length, 52);
  assert.equal(year.at(-1).days.length, 7);
});

test('online and voice are recorded, and active people counted per day', async () => {
  const db = openDatabase(':memory:');
  let t = Date.parse('2026-12-12T10:00:00Z');
  let online = 3;
  const growth = createGrowth({ db, now: () => t, online: () => online, inVoice: async () => ({ people: 2, rooms: 1 }), tickMs: 0, ticksPerRow: 2 });
  for (const id of ['a', 'b', 'c']) {
    db.prepare("INSERT INTO users (id, email, username, password, created_at) VALUES (?, ?, ?, 'x', ?)").run(id, `${id}@x`, `${id}#0001`, t - 3600e3);
  }
  // Someone who isn't an account (any more) is skipped without an error.
  growth.seen('nobody');
  growth.seen('a');
  growth.seen('a');
  growth.joinedVoice('b');
  t += 60e3; await growth.tick();
  online = 7;
  t += 60e3; await growth.tick(); // second look: a row is written
  const h = growth.history('24h');
  const last = h.points.at(-1);
  assert.equal(last.onlinePeak, 7);
  assert.equal(last.onlineAvg, 5);
  assert.equal(last.voicePeak, 2);
  assert.equal(last.roomsPeak, 1);
  assert.equal(last.voiceHours, 0.1); // 2 people for 2 minutes
  assert.equal(h.summary.now.onlinePeak, 7);
  assert.equal(h.summary.now.active, 2);
  assert.equal(h.summary.now.voiceUsers, 1);
  assert.equal(h.summary.now.accounts, 3);
  assert.equal(h.summary.now.signups, 3);
  assert.equal(h.summary.before.onlinePeak, null);

  // The next day: a new person, and yesterday is still counted in the week.
  t += 24 * 3600e3;
  growth.seen('c');
  const m = growth.history('30d');
  const [yesterday, today] = m.points.slice(-2);
  assert.equal(yesterday.active, 2);
  assert.equal(today.active, 1);
  assert.equal(today.activeWeek, 3);
  assert.equal(m.activeSince, '2026-12-12');
  // Deleting an account takes its day marks with it (the totals stay).
  db.prepare("DELETE FROM users WHERE id = 'a'").run();
  assert.equal(db.prepare("SELECT COUNT(*) AS n FROM stats_active WHERE user_id = 'a'").get().n, 0);
  assert.equal(db.prepare("SELECT active FROM stats_days WHERE day = '2026-12-12'").get().active, 2);
});

test('only admins see the history', async () => {
  const server = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), attemptsPerMinute: 1000, mail: { ready: false, trustTestOwners: true }, adminEmails: ['boss@example.com'], growthTickMs: 0 }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  const base = `http://127.0.0.1:${server.address().port}`;
  try {
    const signUp = async (email, username) => (await (await fetch(`${base}/api/signup`, {
      method: 'POST', headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ email, username, password: 'hunter2hunter2', acceptedTerms: true }),
    })).json()).token;
    const boss = await signUp('boss@example.com', 'boss');
    const other = await signUp('o@example.com', 'other');
    const get = (token, range) => fetch(`${base}/api/admin/stats/history?range=${range}`, { headers: { authorization: `Bearer ${token}` } });
    assert.equal((await get(other, '7d')).status, 403);
    for (const [range, points] of [['24h', 24], ['7d', 28], ['30d', 30], ['90d', 90], ['365d', 52]]) {
      const h = await (await get(boss, range)).json();
      if (range === '7d') assert.ok(h.points.length >= 25 && h.points.length <= 28, range); // today's slots so far
      else assert.equal(h.points.length, points, range);
      assert.equal(h.summary.now.signups, 2, range);
    }
    const h = await (await get(boss, '30d')).json();
    assert.equal(h.points.at(-1).active, 2); // both have used it today
  } finally {
    server.closeAllConnections();
    server.close();
  }
});

test('repeat reads leave unchanged totals alone, refresh live data and handle same-timestamp replacements', async t => {
  const db = openDatabase(':memory:');
  t.after(() => db.close());
  const time = Date.parse('2026-12-10T11:00:00Z');
  let online = 3;
  const g = createGrowth({ db, now: () => time, online: () => online, tickMs: 0, ticksPerRow: 1 });
  const addUser = db.prepare("INSERT INTO users (id, username, email, password, created_at) VALUES (?, ?, ?, '', ?)");
  addUser.run('a', 'alice', 'a', time - 1000);
  g.seen('a');
  await g.tick();
  const changes = () => db.prepare('SELECT total_changes() AS n').get().n;
  const before = changes();
  const initial = g.history('365d');
  assert.equal(g.history('365d').summary.now.onlinePeak, 3);
  assert.equal(changes(), before);
  addUser.run('b', 'bob', 'b', time - 100);
  g.seen('b');
  const current = g.history('365d');
  assert.equal(current.summary.now.active, 2);
  assert.equal(current.summary.now.signups, initial.summary.now.signups + 1);
  online = 5;
  await g.tick();
  assert.equal(g.history('365d').summary.now.onlinePeak, 5);
  assert.equal(g.history('constructor').range, '7d');
});
