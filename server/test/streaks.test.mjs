// Talking streaks: days in a row someone talked (a message or a call), shown by their name from 3 days on, gone after
// a whole day without talking.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';
import { dayKey, dayBefore, talked, current, shown } from '../streaks.mjs';

test('streak days: one more each day in a row, back to 1 after a missed day, shown from 3', () => {
  assert.equal(dayBefore('2026-03-01'), '2026-02-28');
  assert.equal(dayBefore('2026-03-30'), '2026-03-29'); // the day after the clocks go forward
  // Belgian time: 23:30 UTC on 12 December is already the 13th in Brussels.
  assert.equal(dayKey(Date.parse('2026-12-12T23:30:00Z')), '2026-12-13');
  let s = { days: 0, last: null };
  s = talked(s, '2026-12-10');
  assert.deepEqual(s, { days: 1, last: '2026-12-10' });
  assert.deepEqual(talked(s, '2026-12-10'), s); // twice in a day counts once
  s = talked(talked(s, '2026-12-11'), '2026-12-12');
  assert.equal(s.days, 3);
  assert.equal(shown(s, '2026-12-12'), 3);
  assert.equal(shown(s, '2026-12-13'), 3); // the next day isn't over yet
  assert.equal(current(s, '2026-12-14'), 0); // a whole day missed: gone
  assert.equal(shown(s, '2026-12-14'), 0);
  assert.deepEqual(talked(s, '2026-12-14'), { days: 1, last: '2026-12-14' });
  assert.equal(shown({ days: 2, last: '2026-12-12' }, '2026-12-12'), 0);
});

test('a message makes the streak show by their name and on their card', async () => {
  const db = openDatabase(':memory:');
  const start = async () => {
    const server = createApp({ db, liveKit: liveKit({}), attemptsPerMinute: 1000 }).listen(0);
    await new Promise(resolve => server.once('listening', resolve));
    return { server, base: `http://127.0.0.1:${server.address().port}` };
  };
  const call = async (base, method, path, token, body) => {
    const r = await fetch(base + path, { method, headers: { 'content-type': 'application/json', ...(token && { authorization: 'Bearer ' + token }) },
      ...(body && { body: JSON.stringify(body) }) });
    return r.json();
  };
  let { server, base } = await start();
  const sign = async name => (await call(base, 'POST', '/api/signup', null, { email: `${name}@example.com`, username: name, password: 'password123' }));
  const ana = await sign('ana'), ben = await sign('ben');
  const group = (await call(base, 'POST', '/api/groups', ana.token, { name: 'Squad' })).group;
  await call(base, 'POST', '/api/groups/join', ben.token, { code: group.inviteCode });
  await call(base, 'POST', `/api/channels/${group.channels[0].id}/messages`, ben.token, { text: 'hi' });
  const benIn = async () => (await call(base, 'GET', `/api/groups/${group.id}`, ana.token)).group.members.find(m => m.id === ben.user.id);
  assert.equal((await benIn()).streak, undefined); // one day: not shown yet
  server.closeAllConnections(); server.close();

  // Two days in a row up to yesterday; talking today makes three.
  const today = dayKey(Date.now());
  db.prepare('UPDATE users SET streak_days = 2, streak_last = ? WHERE id = ?').run(dayBefore(today), ben.user.id);
  ({ server, base } = await start());
  assert.equal((await benIn()).streak, undefined);
  await call(base, 'POST', `/api/channels/${group.channels[0].id}/messages`, ben.token, { text: 'again' });
  assert.equal((await benIn()).streak, 3);
  assert.equal((await call(base, 'GET', `/api/users/${ben.user.id}`, ana.token)).user.streak, 3);
  await call(base, 'POST', `/api/channels/${group.channels[0].id}/messages`, ben.token, { text: 'and again' });
  assert.equal((await benIn()).streak, 3); // still one day
  server.closeAllConnections(); server.close();

  // Not talked for a whole day: gone.
  db.prepare('UPDATE users SET streak_days = 5, streak_last = ? WHERE id = ?').run(dayBefore(dayBefore(today)), ben.user.id);
  ({ server, base } = await start());
  assert.equal((await benIn()).streak, undefined);
  server.closeAllConnections(); server.close();
});
