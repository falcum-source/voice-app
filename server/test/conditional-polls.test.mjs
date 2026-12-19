import { test } from 'node:test';
import assert from 'node:assert/strict';
import { once } from 'node:events';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

test('poll validators cover the authorized response and expire on changes or sign-out', async t => {
  const db = openDatabase(':memory:');
  const server = createApp({ db, liveKit: liveKit({}) }).listen(0, '127.0.0.1');
  t.after(() => { server.closeAllConnections(); server.close(); db.close(); });
  await once(server, 'listening');
  const base = `http://127.0.0.1:${server.address().port}/api/`;
  async function post(path, body, token) {
    const response = await fetch(base + path, {
      method: 'POST', headers: { 'content-type': 'application/json', ...(token && { authorization: 'Bearer ' + token }) },
      body: JSON.stringify(body),
    });
    assert.ok(response.ok, path);
    return response.status === 204 ? null : response.json();
  }
  const signup = username => post('signup', { username, email: username + '@example.com', password: 'password123' });
  const a = await signup('pollone'), b = await signup('polltwo');
  const { group } = await post('groups', { name: 'Group' }, a.token);
  const poll = (path, tag) => fetch(base + path, { headers: {
    authorization: 'Bearer ' + a.token,
    ...(tag && { 'if-none-match': tag, 'cache-control': 'max-age=0' }),
  } });
  const tags = new Map();
  for (const path of ['groups', 'groups/' + group.id + '?mark=', 'friends', 'dms']) {
    const first = await poll(path);
    assert.equal(first.status, 200);
    assert.match(first.headers.get('cache-control'), /no-store/);
    const tag = first.headers.get('etag');
    assert.ok(tag);
    await first.json();
    tags.set(path, tag);
    const unchanged = await poll(path, tag);
    assert.equal(unchanged.status, 304, path);
    assert.equal(await unchanged.text(), '');
  }
  await post('friends', { username: b.user.username }, a.token);
  const friends = await poll('friends', tags.get('friends'));
  assert.equal(friends.status, 200);
  assert.notEqual(friends.headers.get('etag'), tags.get('friends'));
  assert.equal((await friends.json()).outgoing.length, 1);
  await post('friends/' + a.user.id + '/accept', {}, b.token);
  await post('dms', { userIds: [b.user.id] }, a.token);
  const inbox = await poll('dms', tags.get('dms'));
  assert.equal(inbox.status, 200);
  assert.notEqual(inbox.headers.get('etag'), tags.get('dms'));
  assert.equal((await inbox.json()).dms.length, 1);
  await post('logout', {}, a.token);
  for (const [path, tag] of tags) assert.equal((await poll(path, tag)).status, 401, path);
});
