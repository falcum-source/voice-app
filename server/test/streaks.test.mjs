// DM streaks: days in a row both people in a DM talked there (a message or its call), shown on that DM only from 3
// days on, gone after a whole day when one of them didn't.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';
import { dayKey, dayBefore, talked, dmTalked, current, shown } from '../streaks.mjs';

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

test('a DM day counts once both people talked', () => {
  let s = { days: 0, last: null };
  s = dmTalked(s, 'ana', '2026-12-10');
  assert.equal(s.days, 0); // only Ana so far
  s = dmTalked(s, 'ana', '2026-12-10');
  assert.equal(s.days, 0);
  s = dmTalked(s, 'ben', '2026-12-10');
  assert.deepEqual([s.days, s.last], [1, '2026-12-10']);
  s = dmTalked(s, 'ben', '2026-12-10'); // already counted
  assert.equal(s.days, 1);
  s = dmTalked(dmTalked(s, 'ben', '2026-12-11'), 'ana', '2026-12-11');
  assert.equal(s.days, 2);
  // Ana on the 12th, Ben only on the 13th: neither day counts, and the streak is gone.
  s = dmTalked(dmTalked(s, 'ana', '2026-12-12'), 'ben', '2026-12-13');
  assert.equal(s.days, 2);
  assert.equal(current(s, '2026-12-13'), 0);
  s = dmTalked(s, 'ana', '2026-12-13');
  assert.deepEqual([s.days, s.last], [1, '2026-12-13']);
});

test('the streak shows on the DM of the two people only, not by names', async () => {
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
  const ana = await sign('ana'), ben = await sign('ben'), cat = await sign('cat');
  const group = (await call(base, 'POST', '/api/groups', ana.token, { name: 'Squad' })).group;
  await call(base, 'POST', '/api/groups/join', ben.token, { code: group.inviteCode });
  await call(base, 'POST', '/api/groups/join', cat.token, { code: group.inviteCode });
  const dm = (await call(base, 'POST', '/api/dms', ana.token, { userIds: [ben.user.id] })).dm;
  const say = (who, text) => call(base, 'POST', `/api/channels/${dm.channelId}/messages`, who.token, { text });
  const streakFor = async who => (await call(base, 'GET', '/api/dms', who.token)).dms.find(d => d.id === dm.id)?.streak;
  await say(ana, 'hi'); await say(ben, 'hey');
  assert.equal(await streakFor(ana), undefined); // one day: not shown yet
  server.closeAllConnections(); server.close();

  // Two days in a row up to yesterday; both talking today makes three.
  const today = dayKey(Date.now());
  db.prepare('UPDATE dm_streaks SET days = 2, last = ?, waiting = NULL, waiting_day = NULL WHERE group_id = ?').run(dayBefore(today), dm.id);
  ({ server, base } = await start());
  await say(ana, 'again');
  assert.equal(await streakFor(ana), undefined); // Ben hasn't yet today
  await say(ben, 'again');
  assert.equal(await streakFor(ana), 3);
  assert.equal(await streakFor(ben), 3);
  // Nobody else sees it: not in the server's member list, not on cards.
  const members = (await call(base, 'GET', `/api/groups/${group.id}`, cat.token)).group.members;
  assert.ok(members.every(m => m.streak === undefined));
  assert.equal((await call(base, 'GET', `/api/users/${ben.user.id}`, ana.token)).user.streak, undefined);
  server.closeAllConnections(); server.close();

  // A whole day missed: gone.
  db.prepare('UPDATE dm_streaks SET days = 5, last = ? WHERE group_id = ?').run(dayBefore(dayBefore(today)), dm.id);
  ({ server, base } = await start());
  assert.equal(await streakFor(ana), undefined);
  server.closeAllConnections(); server.close();
});
