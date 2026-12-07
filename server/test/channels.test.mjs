// A server's channels and voice rooms in any order, and channels only some roles can see or write in.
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
  return { status: response.status, body: await response.json() };
}
async function person(username) {
  const { body } = await api('POST', '/api/signup', { body: { email: `${username}@example.com`, username, password: 'password123' } });
  return { token: body.token, id: body.user.id, username: body.user.username };
}
const detail = async (group, who) => (await api('GET', `/api/groups/${group.id}`, { token: who.token })).body.group;

test('channels and rooms can be put in any order', async () => {
  const [ana, ben] = [await person('ana'), await person('ben')];
  const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Order' } })).body.group;
  await api('POST', '/api/groups/join', { token: ben.token, body: { code: group.inviteCode } });
  for (const name of ['two', 'three']) await api('POST', `/api/groups/${group.id}/channels`, { token: ana.token, body: { name } });
  await api('POST', `/api/groups/${group.id}/rooms`, { token: ana.token, body: { name: 'Second' } });
  let g = await detail(group, ana);
  assert.deepEqual(g.channels.map(c => c.name), ['general', 'two', 'three']);
  const [general, two, three] = g.channels.map(c => c.id);
  assert.equal((await api('PUT', `/api/groups/${group.id}/channels/order`, { token: ben.token, body: { ids: [three, two, general] } })).status, 403);
  await api('PUT', `/api/groups/${group.id}/channels/order`, { token: ana.token, body: { ids: [three, general] } });
  assert.deepEqual((await detail(group, ben)).channels.map(c => c.name), ['three', 'general', 'two']);
  await api('POST', `/api/groups/${group.id}/channels`, { token: ana.token, body: { name: 'four' } });
  assert.deepEqual((await detail(group, ben)).channels.map(c => c.name), ['three', 'general', 'two', 'four']);
  const rooms = g.rooms.map(r => r.id);
  g = (await api('PUT', `/api/groups/${group.id}/rooms/order`, { token: ana.token, body: { ids: rooms.toReversed() } })).body.group;
  assert.deepEqual(g.rooms.map(r => r.name), ['Second', 'Lobby']);
});

test('channels only some roles can see, or write in', async () => {
  const [ana, ben, cy, mod] = [await person('ana2'), await person('ben2'), await person('cy2'), await person('mod2')];
  let group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Roles' } })).body.group;
  for (const who of [ben, cy, mod]) await api('POST', '/api/groups/join', { token: who.token, body: { code: group.inviteCode } });
  group = (await api('POST', `/api/groups/${group.id}/roles`, { token: ana.token, body: { name: 'Crew' } })).body.group;
  group = (await api('POST', `/api/groups/${group.id}/roles`, { token: ana.token, body: { name: 'Mods', permissions: ['manage_channels'] } })).body.group;
  const crew = group.roles.find(r => r.name === 'Crew').id;
  const mods = group.roles.find(r => r.name === 'Mods').id;
  await api('PUT', `/api/groups/${group.id}/members/${ben.id}/roles`, { token: ana.token, body: { roleIds: [crew] } });
  await api('PUT', `/api/groups/${group.id}/members/${mod.id}/roles`, { token: ana.token, body: { roleIds: [mods] } });
  const secret = (await api('POST', `/api/groups/${group.id}/channels`, { token: ana.token, body: { name: 'crew-only' } })).body.channel.id;
  const news = (await api('POST', `/api/groups/${group.id}/channels`, { token: ana.token, body: { name: 'news' } })).body.channel.id;
  assert.equal((await api('PATCH', `/api/channels/${secret}`, { token: ben.token, body: { viewRoles: [] } })).status, 403);
  await api('PATCH', `/api/channels/${secret}`, { token: ana.token, body: { viewRoles: [crew, 'nonsense'] } });
  await api('PATCH', `/api/channels/${news}`, { token: ana.token, body: { sendRoles: [crew] } });
  await api('POST', `/api/channels/${secret}/messages`, { token: ben.token, body: { text: 'crew stuff' } });

  // Cy (no role) doesn't see the crew channel at all, nor its unread messages, and can read but not write in news.
  const forCy = await detail(group, cy);
  assert.deepEqual(forCy.channels.map(c => c.name), ['general', 'news']);
  assert.equal(forCy.channels.find(c => c.name === 'news').canSend, false);
  assert.equal(forCy.channels[0].viewRoles, undefined);
  assert.equal((await api('GET', `/api/channels/${secret}/messages`, { token: cy.token })).status, 404);
  assert.equal((await api('POST', `/api/channels/${secret}/messages`, { token: cy.token, body: { text: 'hi' } })).status, 404);
  assert.equal((await api('GET', `/api/channels/${news}/messages`, { token: cy.token })).status, 200);
  const refused = await api('POST', `/api/channels/${news}/messages`, { token: cy.token, body: { text: 'hi' } });
  assert.equal(refused.status, 403);
  assert.match(refused.body.error, /can’t send messages in #news/);
  const servers = (await api('GET', '/api/groups', { token: cy.token })).body.groups;
  assert.equal(servers.find(g => g.id === group.id).unread, false);

  // Ben (Crew) sees and writes in both; Mods and the owner can always, and see the limits.
  const forBen = await detail(group, ben);
  assert.deepEqual(forBen.channels.map(c => [c.name, c.canSend]), [['general', true], ['crew-only', true], ['news', true]]);
  for (const who of [mod, ana]) {
    const channels = (await detail(group, who)).channels;
    assert.equal(channels.length, 3);
    assert.deepEqual(channels.find(c => c.id === secret).viewRoles, [crew]);
    assert.deepEqual(channels.find(c => c.id === news).sendRoles, [crew]);
    assert.equal(channels.find(c => c.id === news).viewRoles, null);
  }
  assert.equal((await api('POST', `/api/channels/${news}/messages`, { token: mod.token, body: { text: 'update' } })).status, 200);

  // Back to everyone.
  await api('PATCH', `/api/channels/${secret}`, { token: ana.token, body: { viewRoles: null } });
  assert.equal((await detail(group, cy)).channels.length, 3);
});
