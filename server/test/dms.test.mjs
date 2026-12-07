// DMs, group chats and profile cards, and that servers stay separate from them.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase, shownName } from '../db.mjs';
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
async function befriend(a, b) {
  await api('POST', '/api/friends', { token: a.token, body: { username: b.username } });
  await api('POST', `/api/friends/${a.id}/accept`, { token: b.token });
}

test('DMs, group chats, profile cards', async () => {
  const [ana, ben, cy, dee, eve] = [await person('ana'), await person('ben'), await person('cy'), await person('dee'), await person('eve')];
  await befriend(ana, ben);
  await befriend(ana, cy);

  // Strangers can't be messaged or looked up.
  assert.equal((await api('POST', '/api/dms', { token: ana.token, body: { userIds: [dee.id] } })).status, 403);
  assert.equal((await api('GET', `/api/users/${dee.id}`, { token: ana.token })).status, 404);

  // A DM with a friend; asking again opens the same one.
  const dm = (await api('POST', '/api/dms', { token: ana.token, body: { userIds: [ben.id] } })).body.dm;
  assert.equal(dm.kind, 'dm');
  assert.equal(dm.title, 'ben');
  assert.equal((await api('POST', '/api/dms', { token: ben.token, body: { userIds: [ana.id] } })).body.dm.id, dm.id);
  await api('POST', `/api/channels/${dm.channelId}/messages`, { token: ana.token, body: { text: 'hey' } });
  let benDms = (await api('GET', '/api/dms', { token: ben.token })).body.dms;
  assert.deepEqual(benDms.map(d => [d.title, d.unread, d.last.text]), [['ana', 1, 'hey']]);
  assert.equal((await api('GET', `/api/channels/${dm.channelId}/messages`, { token: ben.token })).body.channel.name, 'ana');

  // DMs and group chats never show up as servers, and server routes don't work on them.
  assert.deepEqual((await api('GET', '/api/groups', { token: ana.token })).body.groups, []);
  assert.equal((await api('GET', `/api/groups/${dm.id}`, { token: ana.token })).status, 404);
  assert.equal((await api('POST', `/api/groups/${dm.id}/channels`, { token: ana.token, body: { name: 'x' } })).status, 404);

  // Blocking stops the DM.
  await api('POST', `/api/blocks/${ana.id}`, { token: ben.token });
  assert.equal((await api('POST', `/api/channels/${dm.channelId}/messages`, { token: ana.token, body: { text: 'hello?' } })).status, 403);
  await api('DELETE', `/api/blocks/${ana.id}`, { token: ben.token });
  await befriend(ana, ben);

  // A group chat: only friends; anyone renames and adds friends; only the owner removes others.
  assert.equal((await api('POST', '/api/dms', { token: ana.token, body: { userIds: [ben.id, dee.id] } })).status, 403);
  const chat = (await api('POST', '/api/dms', { token: ana.token, body: { userIds: [ben.id, cy.id] } })).body.dm;
  assert.equal(chat.kind, 'group');
  assert.equal(chat.title, 'ben, cy');
  const renamed = await api('PATCH', `/api/dms/${chat.id}`, { token: ben.token, body: { name: 'Duo queue' } });
  assert.equal(renamed.body.dm.title, 'Duo queue');
  await befriend(ben, eve);
  assert.equal((await api('POST', `/api/dms/${chat.id}/members`, { token: ben.token, body: { userId: eve.id } })).status, 200);
  assert.equal((await api('DELETE', `/api/dms/${chat.id}/members/${cy.id}`, { token: ben.token })).status, 403);
  assert.equal((await api('DELETE', `/api/dms/${chat.id}/members/${cy.id}`, { token: ana.token })).status, 200);
  assert.equal((await api('GET', `/api/dms/${chat.id}`, { token: cy.token })).status, 404);
  assert.equal((await api('POST', `/api/dms/${dm.id}/members`, { token: ana.token, body: { userId: cy.id } })).status, 400);

  // In a group chat the owner can't delete other people's messages for everyone (only in a server).
  const benSays = (await api('POST', `/api/channels/${chat.channelId}/messages`, { token: ben.token, body: { text: 'gg' } })).body.message;
  assert.equal((await api('DELETE', `/api/messages/${benSays.id}`, { token: ana.token })).status, 403);

  // The owner leaves: the chat goes to whoever has been in it longest.
  await api('DELETE', `/api/dms/${chat.id}/members/${ana.id}`, { token: ana.token });
  assert.equal((await api('GET', `/api/dms/${chat.id}`, { token: ben.token })).body.dm.ownerId, ben.id);

  // Profile cards: mutual servers and friends, and how you're connected.
  const squad = (await api('POST', '/api/groups', { token: cy.token, body: { name: 'Squad' } })).body.group;
  await api('POST', '/api/groups/join', { token: ana.token, body: { code: squad.inviteCode } });
  await api('POST', '/api/groups/join', { token: dee.token, body: { code: squad.inviteCode } });
  await api('POST', '/api/groups/join', { token: ben.token, body: { code: squad.inviteCode } });
  const card = (await api('GET', `/api/users/${cy.id}`, { token: ana.token })).body;
  assert.equal(shownName(card.user.username), 'cy');
  assert.ok(card.user.joinedAt > 0);
  assert.deepEqual(card.mutualServers.map(s => s.name), ['Squad']);
  assert.equal(card.friend, 'friends');
  const deeCard = (await api('GET', `/api/users/${dee.id}`, { token: ana.token })).body;
  assert.equal(deeCard.friend, null);
  assert.deepEqual(deeCard.mutualFriends, []);
  assert.deepEqual((await api('GET', `/api/users/${ben.id}`, { token: cy.token })).body.mutualFriends.map(u => shownName(u.username)), ['ana']);
  // Sharing a server is enough to DM someone.
  assert.equal((await api('POST', '/api/dms', { token: ana.token, body: { userIds: [dee.id] } })).status, 200);
  // Only the server's owner manages it.
  assert.equal((await api('PATCH', `/api/groups/${squad.id}`, { token: ana.token, body: { name: 'Mine' } })).body.error, 'You aren’t allowed to change this server’s settings.');
});
