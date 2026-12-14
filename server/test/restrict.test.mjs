// Restricting someone: their DM goes to a hidden Restricted list, and they can't see your status, typing or reads.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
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
  return { status: response.status, body: await response.json().catch(() => null) };
}
async function person(username) {
  const { body } = await api('POST', '/api/signup', { body: { email: `${username}@example.com`, username, password: 'password123' } });
  return { token: body.token, id: body.user.id, username: body.user.username };
}
async function befriend(a, b) {
  await api('POST', '/api/friends', { token: a.token, body: { username: b.username } });
  await api('POST', `/api/friends/${a.id}/accept`, { token: b.token });
}

test('restricting someone', async () => {
  const [ana, ben] = [await person('ana'), await person('ben')];
  await befriend(ana, ben);
  const dm = (await api('POST', '/api/dms', { token: ana.token, body: { userIds: [ben.id] } })).body.dm;
  await api('POST', `/api/channels/${dm.channelId}/messages`, { token: ben.token, body: { text: 'hi' } });
  await api('POST', `/api/channels/${dm.channelId}/read`, { token: ana.token, body: {} });
  const benSees = async () => (await api('GET', '/api/friends', { token: ben.token })).body.friends.find(f => f.id === ana.id);
  assert.notEqual((await benSees()).status, 'offline');
  assert.equal((await api('GET', `/api/channels/${dm.channelId}/messages`, { token: ben.token })).body.reads.length, 1);

  assert.equal((await api('POST', `/api/restricts/${ana.id}`, { token: ana.token })).status, 400);
  assert.equal((await api('POST', `/api/restricts/${ben.id}`, { token: ana.token })).status, 200);
  assert.deepEqual((await api('GET', '/api/restricts', { token: ana.token })).body.restricted.map(u => u.id), [ben.id]);

  // Ben can still write, but Ana's DM goes to Restricted, with its unread count, and out of her DMs.
  assert.equal((await api('POST', `/api/channels/${dm.channelId}/messages`, { token: ben.token, body: { text: 'hello?' } })).status, 200);
  let anaDms = (await api('GET', '/api/dms', { token: ana.token })).body;
  assert.deepEqual(anaDms.dms, []);
  assert.deepEqual(anaDms.restricted.map(d => [d.id, d.restricted, d.unread]), [[dm.id, true, 1]]);
  // Ben's side doesn't change.
  assert.deepEqual((await api('GET', '/api/dms', { token: ben.token })).body.dms.map(d => d.id), [dm.id]);
  assert.deepEqual((await api('GET', '/api/dms', { token: ben.token })).body.restricted, []);

  // Ben sees Ana as offline everywhere, and not that she read or is typing.
  assert.equal((await benSees()).status, 'offline');
  assert.equal((await api('GET', `/api/users/${ana.id}`, { token: ben.token })).body.user.status, 'offline');
  assert.equal((await api('GET', '/api/dms', { token: ben.token })).body.dms[0].members.find(m => m.id === ana.id).status, 'offline');
  await api('POST', `/api/channels/${dm.channelId}/read`, { token: ana.token, body: {} });
  await api('POST', `/api/channels/${dm.channelId}/typing`, { token: ana.token, body: { typing: true } });
  const benView = (await api('GET', `/api/channels/${dm.channelId}/messages`, { token: ben.token })).body;
  assert.deepEqual(benView.reads, []);
  assert.deepEqual(benView.typing, []);
  // Ana still sees Ben as he is, and her card for him says restricted.
  const card = (await api('GET', `/api/users/${ben.id}`, { token: ana.token })).body;
  assert.equal(card.restricted, true);
  assert.notEqual(card.user.status, 'offline');
  // Ana can still answer, and they stay friends.
  assert.equal((await api('POST', `/api/channels/${dm.channelId}/messages`, { token: ana.token, body: { text: 'yo' } })).status, 200);
  assert.ok((await api('GET', '/api/friends', { token: ana.token })).body.friends.some(f => f.id === ben.id));

  // Unrestricting puts it all back.
  assert.equal((await api('DELETE', `/api/restricts/${ben.id}`, { token: ana.token })).status, 200);
  anaDms = (await api('GET', '/api/dms', { token: ana.token })).body;
  assert.deepEqual(anaDms.dms.map(d => d.id), [dm.id]);
  assert.deepEqual(anaDms.restricted, []);
  assert.notEqual((await benSees()).status, 'offline');
  assert.equal((await api('GET', `/api/channels/${dm.channelId}/messages`, { token: ben.token })).body.reads.length, 1);
});

test('people you block see you as offline', async () => {
  const [cy, dee] = [await person('cy'), await person('dee')];
  const group = (await api('POST', '/api/groups', { token: cy.token, body: { name: 'Hangout' } })).body.group;
  await api('POST', '/api/groups/join', { token: dee.token, body: { code: group.inviteCode } });
  const cyFor = async () => (await api('GET', `/api/groups/${group.id}`, { token: dee.token })).body.group.members.find(m => m.id === cy.id);
  const shown = await cyFor();
  assert.notEqual(shown.status, 'offline');
  await api('POST', `/api/blocks/${dee.id}`, { token: cy.token });
  assert.equal((await cyFor()).status, 'offline');
  await api('DELETE', `/api/blocks/${dee.id}`, { token: cy.token });
  assert.notEqual((await cyFor()).status, 'offline');
});
