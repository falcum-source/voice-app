// Giving a role from its own settings: to chosen members, taking it back, and to everyone in the server at once
// (skipping those above you). Same rules as setting someone's roles.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

let server, base;
before(async () => {
  server = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), attemptsPerMinute: 1000 }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  base = `http://127.0.0.1:${server.address().port}`;
});
after(() => { server.closeAllConnections(); server.close(); });

async function api(method, path, { token, body } = {}) {
  const response = await fetch(base + path, {
    method, headers: { 'content-type': 'application/json', ...(token && { authorization: 'Bearer ' + token }) },
    ...(body && { body: JSON.stringify(body) }),
  });
  return { status: response.status, body: await response.json().catch(() => ({})) };
}
async function person(username) {
  const { body } = await api('POST', '/api/signup', { body: { email: `${username}@example.com`, username, password: 'password123' } });
  return { token: body.token, id: body.user.id };
}

test('role members: add, remove, everyone, and who may', async () => {
  const [ana, ben, cy, dee] = [await person('rmana'), await person('rmben'), await person('rmcy'), await person('rmdee')];
  const { group } = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Role members' } })).body;
  for (const u of [ben, cy, dee]) await api('POST', '/api/groups/join', { token: u.token, body: { code: group.inviteCode } });
  const make = body => api('POST', `/api/groups/${group.id}/roles`, { token: ana.token, body }).then(r => r.body.group.roles.at(-1));
  const mods = await make({ name: 'Mods', color: 1, permissions: ['manage_roles'] });
  const fans = await make({ name: 'Fans', color: 2 });
  const set = (roleId, body, token = ana.token) => api('PUT', `/api/roles/${roleId}/members`, { token, body });
  const holders = (g, roleId) => g.members.filter(m => m.roleIds.includes(roleId)).map(m => m.id).sort();

  // Chosen members, then taking one back.
  let r = await set(fans.id, { add: [ben.id, cy.id] });
  assert.equal(r.status, 200);
  assert.equal(r.body.given, 2);
  assert.deepEqual(holders(r.body.group, fans.id), [ben.id, cy.id].sort());
  r = await set(fans.id, { remove: [ben.id] });
  assert.deepEqual(holders(r.body.group, fans.id), [cy.id]);

  // Not in the server.
  const out = await person('rmout');
  assert.equal((await set(fans.id, { add: [out.id] })).status, 404);

  // Nobody without Manage roles.
  assert.equal((await set(fans.id, { everyone: true }, dee.token)).status, 403);

  // Everyone, given by a mod: the owner and the mod's equals stay as they were; the mod themselves gets it.
  await set(mods.id, { add: [ben.id, cy.id] });
  r = await set(fans.id, { everyone: true }, ben.token);
  assert.equal(r.status, 200);
  assert.deepEqual(holders(r.body.group, fans.id), [ben.id, cy.id, dee.id].sort());
  // Owner gives it to everyone: only the owner is left to get it.
  r = await set(fans.id, { everyone: true });
  assert.equal(r.body.given, 1);
  assert.deepEqual(holders(r.body.group, fans.id), [ana.id, ben.id, cy.id, dee.id].sort());

  // A mod can't take it from an equal, nor touch their own role.
  assert.equal((await set(fans.id, { remove: [cy.id] }, ben.token)).status, 403);
  assert.equal((await set(mods.id, { add: [dee.id] }, ben.token)).status, 403);
});
