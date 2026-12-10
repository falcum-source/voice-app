// Mark everything read: every server channel, DM and group chat at once.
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

test('mark everything read clears servers, DMs and group chats', async () => {
  const [ana, ben, cy] = [await person('ana'), await person('ben'), await person('cy')];
  await befriend(ana, ben);
  await befriend(ana, cy);
  await befriend(ben, cy);

  // Two servers with new messages (one in a second channel), a DM and a group chat.
  const one = (await api('POST', '/api/groups', { token: ben.token, body: { name: 'One' } })).body.group;
  const two = (await api('POST', '/api/groups', { token: cy.token, body: { name: 'Two' } })).body.group;
  await api('POST', '/api/groups/join', { token: ana.token, body: { code: one.inviteCode } });
  await api('POST', '/api/groups/join', { token: ana.token, body: { code: two.inviteCode } });
  const extra = (await api('POST', `/api/groups/${one.id}/channels`, { token: ben.token, body: { name: 'extra' } })).body.channel;
  await api('POST', `/api/channels/${one.channels[0].id}/messages`, { token: ben.token, body: { text: 'a' } });
  await api('POST', `/api/channels/${extra.id}/messages`, { token: ben.token, body: { text: 'b' } });
  await api('POST', `/api/channels/${two.channels[0].id}/messages`, { token: cy.token, body: { text: 'c' } });
  const dm = (await api('POST', '/api/dms', { token: ben.token, body: { userIds: [ana.id] } })).body.dm;
  await api('POST', `/api/channels/${dm.channelId}/messages`, { token: ben.token, body: { text: 'hey' } });
  const chat = (await api('POST', '/api/dms', { token: cy.token, body: { userIds: [ana.id, ben.id] } })).body.dm;
  await api('POST', `/api/channels/${chat.channelId}/messages`, { token: cy.token, body: { text: 'all' } });

  assert.deepEqual((await api('GET', '/api/groups', { token: ana.token })).body.groups.map(g => g.unread), [true, true]);
  assert.ok((await api('GET', '/api/dms', { token: ana.token })).body.dms.every(d => d.unread > 0));

  // Someone outside can't, and it needs signing in.
  assert.equal((await api('POST', '/api/read-all')).status, 401);
  assert.equal((await api('POST', '/api/read-all', { token: ana.token, body: { only: 'nope' } })).status, 400);

  // Only DMs: the servers stay unread.
  assert.deepEqual((await api('POST', '/api/read-all', { token: ana.token, body: { only: 'dms' } })).body, { channels: 0, chats: 2 });
  assert.ok((await api('GET', '/api/dms', { token: ana.token })).body.dms.every(d => d.unread === 0));
  assert.deepEqual((await api('GET', '/api/groups', { token: ana.token })).body.groups.map(g => g.unread), [true, true]);
  // New DM messages, then only servers: the DMs stay unread.
  await api('POST', `/api/channels/${dm.channelId}/messages`, { token: ben.token, body: { text: 'again' } });
  await api('POST', `/api/channels/${chat.channelId}/messages`, { token: cy.token, body: { text: 'again' } });
  assert.deepEqual((await api('POST', '/api/read-all', { token: ana.token, body: { only: 'servers' } })).body, { channels: 3, chats: 0 });
  assert.deepEqual((await api('GET', '/api/groups', { token: ana.token })).body.groups.map(g => g.unread), [false, false]);
  assert.ok((await api('GET', '/api/dms', { token: ana.token })).body.dms.every(d => d.unread > 0));
  // New server messages again, then everything.
  await api('POST', `/api/channels/${one.channels[0].id}/messages`, { token: ben.token, body: { text: 'a2' } });
  await api('POST', `/api/channels/${extra.id}/messages`, { token: ben.token, body: { text: 'b2' } });
  await api('POST', `/api/channels/${two.channels[0].id}/messages`, { token: cy.token, body: { text: 'c2' } });

  const read = await api('POST', '/api/read-all', { token: ana.token });
  assert.equal(read.status, 200);
  assert.deepEqual(read.body, { channels: 3, chats: 2 });

  assert.deepEqual((await api('GET', '/api/groups', { token: ana.token })).body.groups.map(g => g.unread), [false, false]);
  assert.ok((await api('GET', '/api/dms', { token: ana.token })).body.dms.every(d => d.unread === 0));
  const group = (await api('GET', `/api/groups/${one.id}`, { token: ana.token })).body.group;
  assert.ok(group.channels.every(c => c.unread === 0));
  // Others' unread stay as they were.
  assert.equal((await api('GET', '/api/groups', { token: ben.token })).body.groups.find(g => g.id === two.id), undefined);
  assert.equal((await api('GET', '/api/dms', { token: ben.token })).body.dms.find(d => d.id === chat.id).unread, 2);

  // Nothing new: nothing changes.
  assert.deepEqual((await api('POST', '/api/read-all', { token: ana.token })).body, { channels: 0, chats: 0 });
});
