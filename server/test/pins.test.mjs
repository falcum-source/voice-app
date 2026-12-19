// Pinned messages: moderators pin in a server, anyone in a DM; the pin list; deleted ones drop off.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

let server, base;
before(async () => {
  server = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), attemptsPerMinute: 1000, messagesPer10s: 1000 }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  base = `http://127.0.0.1:${server.address().port}`;
});
after(() => { server.closeAllConnections(); server.close(); });

async function api(method, path, { token, body } = {}) {
  const response = await fetch(base + path, {
    method, headers: { 'content-type': 'application/json', ...(token && { authorization: 'Bearer ' + token }) },
    ...(body && { body: JSON.stringify(body) }),
  });
  return { status: response.status, body: await response.json() };
}
async function person(username) {
  const { body } = await api('POST', '/api/signup', { body: { email: `${username}@example.com`, username, password: 'password123' } });
  return { token: body.token, id: body.user.id, username: body.user.username };
}

test('pinning in a server: moderators only, listed newest first, gone when deleted', async () => {
  const [ana, ben, cy] = [await person('pana'), await person('pben'), await person('pcy')];
  const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Pins' } })).body.group;
  await api('POST', '/api/groups/join', { token: ben.token, body: { code: group.inviteCode } });
  const general = group.channels[0].id;
  const say = async (who, text) => (await api('POST', `/api/channels/${general}/messages`, { token: who.token, body: { text } })).body.message;
  const one = await say(ben, 'first'), two = await say(ana, 'second');

  assert.equal((await api('POST', `/api/messages/${one.id}/pin`, { token: ben.token, body: {} })).status, 403);
  const pinned = await api('POST', `/api/messages/${one.id}/pin`, { token: ana.token, body: {} });
  assert.equal(pinned.status, 200);
  assert.equal(pinned.body.message.pinned, true);
  await api('POST', `/api/messages/${two.id}/pin`, { token: ana.token, body: { pinned: true } });

  const list = (await api('GET', `/api/channels/${general}/pins`, { token: ben.token })).body.messages;
  assert.deepEqual(list.map(m => m.text), ['second', 'first']);
  assert.equal((await api('GET', `/api/channels/${general}/pins`, { token: cy.token })).status, 404);
  const page = (await api('GET', `/api/channels/${general}/messages`, { token: ben.token })).body.messages;
  assert.equal(page.find(m => m.id === one.id).pinned, true);
  const notices = page.filter(m => m.kind === 'pin');
  assert.equal(notices.length, 2);
  assert.equal(notices[0].text, 'pana pinned a message.');
  assert.deepEqual(notices.map(m => m.aboutId), [one.id, two.id], 'a pin line says which message, to go to it');
  assert.ok(notices.every(m => !m.replyTo), 'and isn\'t shown as a reply');

  await api('POST', `/api/messages/${two.id}/pin`, { token: ana.token, body: { pinned: false } });
  const after = (await api('GET', `/api/channels/${general}/messages`, { token: ben.token })).body.messages;
  const lines = after.filter(m => m.kind === 'pin');
  assert.equal(lines.length, 3, 'unpinning posts a line too');
  assert.ok(lines.some(m => m.text === 'pana unpinned a message.'));
  await api('DELETE', `/api/messages/${one.id}`, { token: ben.token });
  assert.deepEqual((await api('GET', `/api/channels/${general}/pins`, { token: ana.token })).body.messages, []);
});

test('opening an existing database indexes active pins without changing messages', () => {
  const dir = mkdtempSync(join(tmpdir(), 'pins-'));
  let db;
  try {
    db = openDatabase(dir);
    db.exec(`
      DROP INDEX messages_by_pin;
      INSERT INTO users (id, username, email, password, created_at) VALUES ('a','user','user@example.com','x',1);
      INSERT INTO groups (id, name, owner_id, invite_code, created_at) VALUES ('g','group','a','code',1);
      INSERT INTO channels (id, group_id, name, created_at) VALUES ('c','g','room',1);
      INSERT INTO messages (id, channel_id, user_id, text, created_at, pinned_at, deleted) VALUES
        ('a','c','a','ordinary',1,NULL,0), ('b','c','a','pinned',2,5,0),
        ('c','c','a','',3,6,1), ('d','c','a','also pinned',4,8,0);
    `);
    const all = () => db.prepare('SELECT * FROM messages ORDER BY seq').all();
    const original = all();
    db.close();
    db = openDatabase(dir);
    assert.deepEqual(all(), original);
    const pins = 'SELECT id FROM messages WHERE channel_id = ? AND pinned_at IS NOT NULL AND deleted = 0 ORDER BY pinned_at DESC';
    const plan = db.prepare('EXPLAIN QUERY PLAN ' + pins).all('c');
    assert.ok(plan.some(row => row.detail.includes('messages_by_pin')));
    assert.deepEqual(db.prepare(pins).all('c').map(row => row.id), ['d', 'b']);
  } finally {
    db?.close();
    rmSync(dir, { recursive: true, force: true });
  }
});

test('anyone in a DM can pin', async () => {
  const [dan, eve] = [await person('pdan'), await person('peve')];
  await api('POST', '/api/friends', { token: dan.token, body: { username: eve.username } });
  await api('POST', `/api/friends/${dan.id}/accept`, { token: eve.token });
  const dm = (await api('POST', '/api/dms', { token: dan.token, body: { userIds: [eve.id] } })).body.dm;
  const sent = (await api('POST', `/api/channels/${dm.channelId}/messages`, { token: dan.token, body: { text: 'remember this' } })).body.message;
  assert.equal((await api('POST', `/api/messages/${sent.id}/pin`, { token: eve.token, body: {} })).status, 200);
  assert.equal((await api('GET', `/api/channels/${dm.channelId}/pins`, { token: dan.token })).body.messages[0].text, 'remember this');
  const page = (await api('GET', `/api/channels/${dm.channelId}/messages`, { token: dan.token })).body.messages;
  assert.equal(page.find(m => m.kind === 'pin')?.text, 'peve pinned a message.');
});
