// The channel an invite opens in: a server manager picks one everyone can see, and joining with the invite opens it.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

let server, base;
before(async () => {
  server = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), attemptsPerMinute: 1000, messagesPer10s: 1000,
    mail: { ready: false, trustTestOwners: true }, adminEmails: ['boss@example.com', 'boss2@example.com'] }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  base = `http://127.0.0.1:${server.address().port}`;
});
after(() => { server.closeAllConnections(); server.close(); });

async function api(method, path, { token, body, platform } = {}) {
  const response = await fetch(base + path, {
    method, headers: { 'content-type': 'application/json', 'user-agent': 'Dart/3.9 (dart:io)',
      ...(platform && { 'x-platform': platform }), ...(token && { authorization: 'Bearer ' + token }) },
    ...(body && { body: JSON.stringify(body) }),
  });
  return { status: response.status, body: await response.json().catch(() => null) };
}
async function person(username) {
  const { body } = await api('POST', '/api/signup', { body: { email: `${username}@example.com`, username, password: 'password123' } });
  return { token: body.token, id: body.user.id, username: body.user.username };
}
const rolesOf = (group, who) => api('GET', `/api/groups/${group.id}`, { token: who.token }).then(r => r.body.group);
const mentionsIn = async (group, who) => (await api('GET', '/api/groups', { token: who.token })).body.groups.find(g => g.id === group.id).mentions;

test('the invite opens a public channel picked by the server', async () => {
  const [ana, ben, cy] = [await person('icana'), await person('icben'), await person('iccy')];
  let group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Landing' } })).body.group;
  const welcome = (await api('POST', `/api/groups/${group.id}/channels`, { token: ana.token, body: { name: 'welcome' } })).body.channel.id;
  const secret = (await api('POST', `/api/groups/${group.id}/channels`, { token: ana.token, body: { name: 'secret' } })).body.channel.id;
  group = (await api('POST', `/api/groups/${group.id}/roles`, { token: ana.token, body: { name: 'Crew' } })).body.group;
  const crew = group.roles.find(r => r.name === 'Crew').id;
  await api('PATCH', `/api/channels/${secret}`, { token: ana.token, body: { viewRoles: [crew] } });

  // Not set: joining names no channel (the app opens its usual one).
  let joined = await api('POST', '/api/groups/join', { token: ben.token, body: { code: group.inviteCode } });
  assert.equal(joined.status, 200);
  assert.equal(joined.body.channelId, undefined);

  // A private channel can't be picked; a public one can, only by a server manager.
  const set = id => api('PATCH', `/api/groups/${group.id}/settings`, { token: ana.token, body: { inviteChannelId: id } });
  assert.equal((await set(secret)).status, 400);
  assert.equal((await api('PATCH', `/api/groups/${group.id}/settings`, { token: ben.token, body: { inviteChannelId: welcome } })).status, 403);
  const ok = await set(welcome);
  assert.equal(ok.status, 200);
  assert.equal(ok.body.group.settings.inviteChannelId, welcome);

  joined = await api('POST', '/api/groups/join', { token: cy.token, body: { code: group.inviteCode } });
  assert.equal(joined.body.channelId, welcome);
  assert.ok(joined.body.group.channels.some(c => c.id === welcome));

  // Made private later: the invite goes back to the usual channel, and the setting shows none.
  await api('PATCH', `/api/channels/${welcome}`, { token: ana.token, body: { viewRoles: [crew] } });
  joined = await api('POST', '/api/groups/join', { token: cy.token, body: { code: group.inviteCode } });
  assert.equal(joined.body.channelId, undefined);
  const settings = (await api('GET', `/api/groups/${group.id}`, { token: ana.token })).body.group.settings;
  assert.equal(settings.inviteChannelId, null);

  // Clearing it.
  await api('PATCH', `/api/channels/${welcome}`, { token: ana.token, body: { viewRoles: null } });
  assert.equal((await set(null)).body.group.settings.inviteChannelId, null);
});
