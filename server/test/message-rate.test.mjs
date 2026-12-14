import { test } from 'node:test';
import assert from 'node:assert/strict';
import { randomBytes, randomUUID } from 'node:crypto';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

test('rolling message limits apply across sessions, per sender and channel, without reading message content', async t => {
  const db = openDatabase(':memory:');
  const server = createApp({ db, liveKit: liveKit({}) }).listen(0, '127.0.0.1');
  await new Promise(resolve => server.once('listening', resolve));
  t.after(() => { server.closeAllConnections(); server.close(); });
  async function post(path, token, body, expected = 200) {
    const response = await fetch(`http://127.0.0.1:${server.address().port}/api/${path}`, {
      method: 'POST', headers: { 'x-e2ee': '1', 'content-type': 'application/json', ...(token && { authorization: 'Bearer ' + token }) },
      body: JSON.stringify(body),
    });
    const data = await response.json();
    assert.equal(response.status, expected, data.error ?? path);
    return data;
  }
  const signup = username => post('signup', null, { username, email: username + '@example.com', password: 'password123' });
  const a = await signup('ratefirst');
  const b = await signup('ratesecond');
  const second = await post('login', null, { login: 'ratefirst@example.com', password: 'password123' });
  await post('friends', a.token, { username: b.user.username });
  await post('friends/' + a.user.id + '/accept', b.token, {});
  const direct = (await post('dms', a.token, { userIds: [b.user.id] })).dm;
  const dm = direct.channelId;
  // A registered key version lets the server accept opaque ciphertext.
  db.prepare('INSERT INTO chat_keys(group_id,version,user_id,public_key,key,created_at) VALUES (?,1,?,?,?,?)')
    .run(direct.id, a.user.id, randomBytes(32).toString('base64'), randomBytes(92).toString('base64'), Date.now());
  const group = (await post('dms', a.token, { userIds: [b.user.id], group: true })).dm.channelId;
  const channel = (await post('groups', a.token, { name: 'Rate tests' })).group.channels[0].id;
  const seed = db.prepare('INSERT INTO messages(id,channel_id,user_id,text,created_at,deleted) VALUES(?,?,?,?,?,?)');
  const path = id => 'channels/' + id + '/messages';
  for (const id of [dm, group, channel]) {
    const content = id === dm ? { cipher: randomBytes(60).toString('base64'), enc: 1 } : { text: 'hello' };
    const packet = { ...content, sendTag: '1'.repeat(32) };
    const first = await post(path(id), a.token, packet);
    for (let i = 0; i < 5; i++) seed.run(randomUUID(), id, a.user.id, '', Date.now(), 1);
    const retry = await post(path(id), second.token, packet);
    assert.equal(retry.message.id, first.message.id);
    const blocked = await post(path(id), second.token, content, 429);
    assert.ok(blocked.retryAfter > 0 && blocked.retryAfter <= 10);
    // Out of the way of the account's own budget over every conversation (the test below), which the next one would hit.
    db.prepare('UPDATE messages SET created_at = created_at - 61000 WHERE channel_id = ?').run(id);
  }
  await post(path(dm), b.token, { text: 'reply' });
  db.prepare('UPDATE messages SET created_at = ? WHERE channel_id = ?').run(Date.now() - 30000, dm);
  for (let i = 0; i < 14; i++) seed.run(randomUUID(), dm, a.user.id, '', Date.now() - 30000, 0);
  const wait = await post(path(dm), a.token, { text: 'later' }, 429);
  assert.ok(wait.retryAfter > 10 && wait.retryAfter <= 30);
  db.prepare('UPDATE messages SET created_at = ? WHERE channel_id = ?').run(Date.now() - 61000, dm);
  await post(path(dm), a.token, { text: 'ready' });
  await post('blocks/' + a.user.id, b.token, {});
  await post(path(dm), second.token, { text: 'after block' }, 403);
});

test('one account cannot get around the limit by spreading messages over many channels', async t => {
  const db = openDatabase(':memory:');
  const server = createApp({ db, liveKit: liveKit({}) }).listen(0, '127.0.0.1');
  await new Promise(resolve => server.once('listening', resolve));
  t.after(() => { server.closeAllConnections(); server.close(); });
  async function post(path, token, body) {
    const response = await fetch(`http://127.0.0.1:${server.address().port}/api/${path}`, {
      method: 'POST', headers: { 'content-type': 'application/json', ...(token && { authorization: 'Bearer ' + token }) },
      body: JSON.stringify(body),
    });
    return { status: response.status, body: await response.json() };
  }
  const a = (await post('signup', null, { username: 'spreader', email: 'spreader@example.com', password: 'password123' })).body;
  const group = (await post('groups', a.token, { name: 'Many channels' })).body.group;
  const channels = [group.channels[0].id];
  for (let i = 0; i < 5; i++) channels.push((await post(`groups/${group.id}/channels`, a.token, { name: 'c' + i })).body.channel.id);
  // Three in each of six channels: under every channel's own limit (6 in 10 seconds), over the account's (12).
  const statuses = [];
  for (let round = 0; round < 3; round++) {
    for (const id of channels) statuses.push((await post(`channels/${id}/messages`, a.token, { text: 'hi ' + round })).status);
  }
  assert.deepEqual(statuses.slice(0, 12), Array(12).fill(200));
  assert.deepEqual(statuses.slice(12), Array(6).fill(429));
  // Ten seconds on, the account can write again.
  db.prepare('UPDATE messages SET created_at = created_at - 11000').run();
  assert.equal((await post(`channels/${channels[0]}/messages`, a.token, { text: 'again' })).status, 200);
});
