// End-to-end encrypted DMs and group chats: the server keeps keys and scrambled messages it can't read, older apps get
// a note to update instead, and a conversation's key needs a new version when its people change.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { randomBytes } from 'node:crypto';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';
import { LOCKED_TEXT } from '../chat.mjs';

let server, base;
before(async () => {
  server = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), attemptsPerMinute: 1000, messagesPer10s: 1000 }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  base = `http://127.0.0.1:${server.address().port}`;
});
after(() => { server.closeAllConnections(); server.close(); });

async function api(method, path, { token, body, old = false } = {}) {
  const response = await fetch(base + path, {
    method,
    headers: { 'content-type': 'application/json', ...(token && { authorization: 'Bearer ' + token }), ...(!old && { 'x-e2ee': '1' }) },
    ...(body && { body: JSON.stringify(body) }),
  });
  return { status: response.status, body: await response.json() };
}
async function person(username) {
  const { body } = await api('POST', '/api/signup', { body: { email: `${username}@example.com`, username, password: 'password123' } });
  return { token: body.token, id: body.user.id, username: body.user.username };
}
async function befriend(a, b) {
  await api('POST', '/api/friends', { token: a.token, body: { username: b.username } });
  await api('POST', `/api/friends/${a.id}/accept`, { token: b.token });
}
const bytes = n => randomBytes(n).toString('base64');
const keyPair = () => ({ publicKey: bytes(32), privateKey: bytes(60), salt: bytes(16), iterations: 310000 });
async function giveKey(who) {
  who.key = keyPair();
  assert.equal((await api('PUT', '/api/me/keys', { token: who.token, body: who.key })).status, 200);
}
const lockFor = members => members.map(m => ({ userId: m.id, publicKey: m.publicKey, key: bytes(92) }));

test('encrypted DMs and group chats', async () => {
  const [ana, ben, cy] = [await person('ana'), await person('ben'), await person('cy')];
  await befriend(ana, ben);
  await befriend(ana, cy);

  // A key pair is stored once, and only the right sizes are taken.
  assert.deepEqual((await api('GET', '/api/me/keys', { token: ana.token })).body, { key: null });
  assert.equal((await api('PUT', '/api/me/keys', { token: ana.token, body: { ...keyPair(), publicKey: bytes(31) } })).status, 400);
  await giveKey(ana);
  assert.deepEqual((await api('GET', '/api/me/keys', { token: ana.token })).body.key, ana.key);
  assert.equal((await api('PUT', '/api/me/keys', { token: ana.token, body: keyPair() })).status, 409);

  // Ben has no key yet, so the DM can't be encrypted.
  const dm = (await api('POST', '/api/dms', { token: ana.token, body: { userIds: [ben.id] } })).body.dm;
  let state = (await api('GET', `/api/dms/${dm.id}/keys`, { token: ana.token })).body;
  assert.equal(state.version, 0);
  assert.equal(state.members.find(m => m.id === ben.id).publicKey, null);
  assert.equal((await api('POST', `/api/dms/${dm.id}/keys`, { token: ana.token, body: { version: 1, keys: lockFor(state.members) } })).status, 400);

  // Once he has one, a key version locked for both of them.
  await giveKey(ben);
  state = (await api('GET', `/api/dms/${dm.id}/keys`, { token: ana.token })).body;
  assert.equal(state.stale, true);
  assert.equal((await api('POST', `/api/dms/${dm.id}/keys`, { token: ana.token, body: { version: 1, keys: lockFor(state.members).slice(0, 1) } })).status, 409);
  const made = await api('POST', `/api/dms/${dm.id}/keys`, { token: ana.token, body: { version: 1, keys: lockFor(state.members) } });
  assert.equal(made.status, 200);
  assert.equal(made.body.version, 1);
  assert.equal(made.body.stale, false);
  assert.equal(made.body.keys.length, 1);
  // Someone else making version 1 at the same moment is told to use the first.
  assert.equal((await api('POST', `/api/dms/${dm.id}/keys`, { token: ben.token, body: { version: 1, keys: lockFor(state.members) } })).status, 409);
  assert.deepEqual((await api('GET', '/api/me/chat-keys', { token: ben.token })).body.keys.map(k => [k.chatId, k.version]), [[dm.id, 1]]);

  // An encrypted message is kept as it came; only apps that can open it get it.
  const cipher = bytes(60);
  assert.equal((await api('POST', `/api/channels/${dm.channelId}/messages`, { token: ana.token, body: { cipher, enc: 2 } })).status, 400);
  assert.equal((await api('POST', `/api/channels/${dm.channelId}/messages`, { token: ana.token, body: { cipher: 'not base64!', enc: 1 } })).status, 400);
  const sent = (await api('POST', `/api/channels/${dm.channelId}/messages`, { token: ana.token, body: { cipher, enc: 1 } })).body.message;
  assert.deepEqual([sent.text, sent.cipher, sent.enc], ['', cipher, 1]);
  const reply = (await api('POST', `/api/channels/${dm.channelId}/messages`, { token: ben.token, body: { cipher: bytes(50), enc: 1, replyTo: sent.id } })).body.message;
  assert.deepEqual([reply.replyTo.cipher, reply.replyTo.enc], [cipher, 1]);
  let page = (await api('GET', `/api/channels/${dm.channelId}/messages`, { token: ben.token })).body;
  assert.equal(page.messages[0].cipher, cipher);
  const benDm = (await api('GET', '/api/dms', { token: ben.token })).body.dms[0];
  assert.equal(benDm.last.enc, 1);
  assert.equal(benDm.last.text, '');

  // Older apps get a note to update, and can't edit it.
  page = (await api('GET', `/api/channels/${dm.channelId}/messages`, { token: ben.token, old: true })).body;
  assert.equal(page.messages[0].text, LOCKED_TEXT);
  assert.equal(page.messages[0].cipher, undefined);
  assert.equal(page.messages[1].replyTo.text, LOCKED_TEXT);
  assert.equal((await api('GET', '/api/dms', { token: ben.token, old: true })).body.dms[0].last.text, LOCKED_TEXT);
  assert.equal((await api('PATCH', `/api/messages/${sent.id}`, { token: ana.token, old: true, body: { text: 'plain' } })).status, 400);
  const edited = (await api('PATCH', `/api/messages/${sent.id}`, { token: ana.token, body: { cipher: bytes(70), enc: 1 } })).body.message;
  assert.ok(edited.editedAt);

  // Pictures: scrambled bytes, kept as they are.
  const scrambled = randomBytes(500);
  const upload = await fetch(`${base}/api/channels/${dm.channelId}/pictures?width=10&height=20&enc=1`, {
    method: 'POST', headers: { authorization: 'Bearer ' + ana.token, 'content-type': 'application/octet-stream', 'x-e2ee': '1' }, body: scrambled,
  });
  const picture = (await upload.json()).picture;
  assert.equal(picture.enc, 1);
  assert.equal((await api('POST', `/api/channels/${dm.channelId}/messages`, { token: ana.token, body: { text: '', pictureId: picture.id } })).status, 400);
  const withPicture = (await api('POST', `/api/channels/${dm.channelId}/messages`, { token: ana.token, body: { cipher: bytes(28), enc: 1, pictureId: picture.id } })).body.message;
  assert.equal(withPicture.picture.enc, 1);
  const got = await fetch(`${base}/api/pictures/${picture.id}`, { headers: { authorization: 'Bearer ' + ben.token } });
  assert.ok(Buffer.from(await got.arrayBuffer()).equals(scrambled));
  page = (await api('GET', `/api/channels/${dm.channelId}/messages`, { token: ben.token, old: true })).body;
  assert.equal(page.messages.at(-1).picture, undefined);

  // Servers stay unencrypted.
  const server = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Squad' } })).body.group;
  const channel = (await api('GET', `/api/groups/${server.id}`, { token: ana.token })).body.group.channels[0].id;
  assert.equal((await api('POST', `/api/channels/${channel}/messages`, { token: ana.token, body: { cipher, enc: 1 } })).status, 400);

  // A group chat needs a new key version when someone joins or leaves.
  await giveKey(cy);
  const group = (await api('POST', '/api/dms', { token: ana.token, body: { userIds: [ben.id] , group: true } })).body.dm;
  state = (await api('GET', `/api/dms/${group.id}/keys`, { token: ana.token })).body;
  await api('POST', `/api/dms/${group.id}/keys`, { token: ana.token, body: { version: 1, keys: lockFor(state.members) } });
  await api('POST', `/api/dms/${group.id}/members`, { token: ana.token, body: { userId: cy.id } });
  state = (await api('GET', `/api/dms/${group.id}/keys`, { token: ana.token })).body;
  assert.equal(state.stale, true);
  assert.equal((await api('POST', `/api/dms/${group.id}/keys`, { token: ana.token, body: { version: 2, keys: lockFor(state.members) } })).status, 200);
  // Cy only gets the key from when they joined.
  assert.deepEqual((await api('GET', `/api/dms/${group.id}/keys`, { token: cy.token })).body.keys.map(k => k.version), [2]);
  await api('DELETE', `/api/dms/${group.id}/members/${cy.id}`, { token: ana.token });
  assert.equal((await api('GET', `/api/dms/${group.id}/keys`, { token: ana.token })).body.stale, true);
  // Cy's copies of a chat they left aren't handed out anymore.
  assert.deepEqual((await api('GET', '/api/me/chat-keys', { token: cy.token })).body.keys, []);
});

test('sign out everywhere revokes copied and other sessions, preserving keys and unrelated accounts', async () => {
  const owner = await person('revokeowner');
  const other = await person('revokebystander');
  await giveKey(owner);
  const credentials = { login: 'revokeowner@example.com', password: 'password123' };
  const login = async () => (await api('POST', '/api/login', { body: credentials })).body.token;
  const second = await login();
  const keys = token => api('GET', '/api/me/keys', { token });
  assert.equal((await keys(other.token)).body.key, null);
  assert.equal((await api('POST', '/api/logout-all', { body: credentials })).status, 401);
  assert.equal((await api('POST', '/api/logout-all', { token: owner.token, body: { password: 'wrong' } })).status, 403);
  assert.deepEqual((await keys(second)).body.key, owner.key);
  assert.equal((await api('POST', '/api/logout-all', { token: owner.token, body: credentials })).status, 200);
  for (const token of [owner.token, second]) {
    assert.equal((await keys(token)).status, 401);
    assert.equal((await api('GET', '/api/me/chat-keys', { token })).status, 401);
  }
  assert.equal((await keys(other.token)).status, 200);
  assert.deepEqual((await keys(await login())).body.key, owner.key);
});
