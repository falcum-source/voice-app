// On someone's profile card: how long you've been in calls together and how many messages are in your DM.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';
import { togetherWatch } from '../together.mjs';

test('time together: each pair in the same room or call gets the time since the last look', async () => {
  let t = 0;
  const rooms = { room_r: ['b', 'a', 'c'], call_x: ['a', 'b'], room_solo: ['d'], other: ['a', 'c'] };
  const added = [];
  const watch = togetherWatch({ now: () => t, add: (a, b, ms) => added.push([a, b, ms]),
    liveKit: { ready: true, rooms: async () => Object.keys(rooms), participants: async name => rooms[name] } });
  await watch.check(); // the first look only starts the clock
  assert.deepEqual(added, []);
  t = 60e3;
  await watch.check();
  assert.deepEqual(added.sort(), [['a', 'b', 60e3], ['a', 'c', 60e3], ['b', 'c', 60e3]]); // a and b once, not twice
  added.length = 0;
  t += 3600e3; // the server was away: at most two minutes count
  await watch.check();
  assert.ok(added.every(([, , ms]) => ms === 2 * 60e3));
});

test('the profile card says your messages in the DM and time in calls together', async () => {
  const db = openDatabase(':memory:');
  const server = createApp({ db, liveKit: liveKit({}), attemptsPerMinute: 1000 }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  const base = `http://127.0.0.1:${server.address().port}`;
  const call = async (method, path, token, body) => (await fetch(base + path, { method,
    headers: { 'content-type': 'application/json', ...(token && { authorization: 'Bearer ' + token }) },
    ...(body && { body: JSON.stringify(body) }) })).json();
  const sign = async name => call('POST', '/api/signup', null, { email: `${name}@example.com`, username: name, password: 'password123' });
  const ana = await sign('ana'), ben = await sign('ben');
  await call('POST', '/api/friends', ana.token, { username: ben.user.username });
  await call('POST', `/api/friends/${ana.user.id}/accept`, ben.token);
  const card = async () => call('GET', `/api/users/${ben.user.id}`, ana.token);
  assert.deepEqual((await card()).dmMessages, { mine: 0, theirs: 0 });
  assert.equal((await card()).callTimeTogether, 0);

  const dm = (await call('POST', '/api/dms', ana.token, { userIds: [ben.user.id] })).dm;
  for (const [who, text] of [[ana, 'hey'], [ben, 'hi'], [ben, 'what’s up']]) {
    await call('POST', `/api/channels/${dm.channelId}/messages`, who.token, { text });
  }
  assert.deepEqual((await card()).dmMessages, { mine: 1, theirs: 2 });
  db.prepare('UPDATE messages SET deleted = 1 WHERE channel_id = ? AND user_id = ?').run(dm.channelId, ben.user.id);
  assert.deepEqual((await card()).dmMessages, { mine: 1, theirs: 0 });
  assert.deepEqual((await call('GET', `/api/users/${ana.user.id}`, ben.token)).dmMessages, { mine: 0, theirs: 1 });
  const [a, b] = [ana.user.id, ben.user.id].sort();
  db.prepare('INSERT INTO call_time (user_a, user_b, ms) VALUES (?, ?, ?)').run(a, b, 2.5 * 3600e3);
  assert.equal((await card()).callTimeTogether, 2.5 * 3600e3);
  assert.equal((await call('GET', `/api/users/${ana.user.id}`, ana.token)).callTimeTogether, undefined); // your own card
  server.closeAllConnections(); server.close();
});

test('call time ignores rooms and calls belonging to the other site', async () => {
  let t = 0;
  const queried = [];
  const added = [];
  const watch = togetherWatch({
    now: () => t, ownsRoom: name => name.endsWith('_ours'),
    liveKit: { ready: true, rooms: async () => ['room_other', 'call_other', 'call_ours'],
      participants: async name => { queried.push(name); return ['a', 'b']; } },
    add: (...args) => added.push(args),
  });
  await watch.check();
  t = 60000;
  await watch.check();
  assert.deepEqual(queried, ['call_ours']);
  assert.deepEqual(added, [['a', 'b', 60000]]);
});
