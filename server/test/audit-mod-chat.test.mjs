// Audit fixes in chat.mjs and moderation.mjs: someone who blocked you isn't pinged by you, join/leave lines can't be
// edited into something else, and a report's "message picture" can't be made up for a message the server can read.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';
import { isCipher } from '../chat.mjs';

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
  return { status: response.status, body: await response.json().catch(() => null) };
}
async function person(username) {
  const { body } = await api('POST', '/api/signup', { body: { email: `${username}@example.com`, username, password: 'password123' } });
  return { token: body.token, id: body.user.id, username: body.user.username };
}
const PNG = Buffer.from('89504e470d0a1a0a0000000d4948445200000001000000010806000000' + '1f15c4890000000d49444154789c6360000002000154a24f5d0000000049454e44ae426082', 'hex');

test('someone who blocked you isn’t pinged by your @mentions or replies', async () => {
  const [ana, ben] = [await person('bana'), await person('bben')];
  const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Pings' } })).body.group;
  await api('POST', '/api/groups/join', { token: ben.token, body: { code: group.inviteCode } });
  const channel = (await api('GET', `/api/groups/${group.id}`, { token: ana.token })).body.group.channels[0].id;
  const mine = (await api('POST', `/api/channels/${channel}/messages`, { token: ana.token, body: { text: 'hi' } })).body.message;
  await api('POST', `/api/blocks/${ben.id}`, { token: ana.token });
  const pings = async () => (await api('GET', '/api/calls', { token: ana.token })).body.pings;
  const before = await pings();
  await api('POST', `/api/channels/${channel}/messages`, { token: ben.token, body: { text: 'hey @bana' } });
  await api('POST', `/api/channels/${channel}/messages`, { token: ben.token, body: { text: 'answer', replyTo: mine.id } });
  assert.equal(await pings(), before);
  // Unblocked, the pings come through again.
  await api('DELETE', `/api/blocks/${ben.id}`, { token: ana.token });
  await api('POST', `/api/channels/${channel}/messages`, { token: ben.token, body: { text: 'hey @bana' } });
  assert.notEqual(await pings(), before);
});

test('a join line can’t be edited by the person who joined', async () => {
  const [owner, joiner] = [await person('nowner'), await person('njoiner')];
  const group = (await api('POST', '/api/groups', { token: owner.token, body: { name: 'Notices' } })).body.group;
  const general = (await api('GET', `/api/groups/${group.id}`, { token: owner.token })).body.group.channels[0].id;
  await api('PATCH', `/api/groups/${group.id}/settings`, { token: owner.token, body: { welcomeChannelId: general, welcomeText: 'Hi {user}' } });
  await api('POST', '/api/groups/join', { token: joiner.token, body: { code: group.inviteCode } });
  const notice = (await api('GET', `/api/channels/${general}/messages`, { token: joiner.token })).body.messages.find(m => m.kind === 'join');
  assert.equal(notice.mine, true);
  assert.equal((await api('PATCH', `/api/messages/${notice.id}`, { token: joiner.token, body: { text: 'The owner says: go to evil.example' } })).status, 400);
  const after = (await api('GET', `/api/channels/${general}/messages`, { token: owner.token })).body.messages.find(m => m.id === notice.id);
  assert.equal(after.text, 'Hi njoiner');
});

test('a report’s message picture can only be added for an encrypted message', async () => {
  const [ana, ben] = [await person('rana'), await person('rben')];
  const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Reports' } })).body.group;
  await api('POST', '/api/groups/join', { token: ben.token, body: { code: group.inviteCode } });
  const channel = (await api('GET', `/api/groups/${group.id}`, { token: ana.token })).body.group.channels[0].id;
  const msg = (await api('POST', `/api/channels/${channel}/messages`, { token: ben.token, body: { text: 'plain words' } })).body.message;
  const upload = (path, token) => fetch(base + path, { method: 'POST', headers: { authorization: 'Bearer ' + token, 'content-type': 'application/octet-stream' }, body: PNG });
  const onMessage = (await api('POST', '/api/reports', { token: ana.token, body: { messageId: msg.id, category: 'spam' } })).body.report;
  assert.equal(onMessage.picture, false);
  assert.equal((await upload(`/api/reports/${onMessage.id}/picture`, ana.token)).status, 400);
  const onPerson = (await api('POST', '/api/reports', { token: ana.token, body: { userId: ben.id, category: 'spam' } })).body.report;
  assert.equal((await upload(`/api/reports/${onPerson.id}/picture`, ana.token)).status, 400);
  // Screenshots are still the reporter's to add.
  assert.equal((await upload(`/api/reports/${onPerson.id}/screenshots`, ana.token)).status, 200);
});

test('encrypted words must be whole base64 (groups of 4, padding only at the end)', () => {
  assert.equal(isCipher('A'.repeat(41)), false); // the apps' decoder throws on this
  assert.equal(isCipher('A'.repeat(42) + '='), false);
  assert.equal(isCipher('A'.repeat(40) + '=AAA'), false);
  assert.equal(isCipher('A'.repeat(43) + '='), true);
  assert.equal(isCipher('A'.repeat(42) + '=='), true);
  assert.equal(isCipher('A'.repeat(44)), true);
});
