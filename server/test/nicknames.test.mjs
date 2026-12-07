// Server nicknames: a name someone goes by in one server, sent with them in that server's member list. Anyone sets
// their own; Manage nicknames lets moderators change or clear those of people below them, which the audit log notes.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase, shownName } from '../db.mjs';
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
  return { token: body.token, id: body.user.id, username: body.user.username };
}

test('nicknames: your own, a moderator’s change, and only in that server', async () => {
  const [ana, ben, cy, dee] = [await person('nkana'), await person('nkben'), await person('nkcy'), await person('nkdee')];
  const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Nicks' } })).body.group;
  for (const who of [ben, cy, dee]) await api('POST', '/api/groups/join', { token: who.token, body: { code: group.inviteCode } });
  const other = (await api('POST', '/api/groups', { token: cy.token, body: { name: 'Elsewhere' } })).body.group;
  const log = (await api('POST', `/api/groups/${group.id}/channels`, { token: ana.token, body: { name: 'log', kind: 'audit' } })).body.channel.id;
  const nick = (who, target, nickname, groupId = group.id) =>
    api('PUT', `/api/groups/${groupId}/members/${target.id}/nickname`, { token: who.token, body: { nickname } });
  const nickOf = (detail, who) => detail.members.find(m => m.id === who.id).nickname;

  // Anyone sets their own (tidied like a display name); it comes with them in this server only.
  const set = await nick(cy, cy, '  Captain   Cy ');
  assert.equal(set.status, 200);
  assert.equal(nickOf(set.body.group, cy), 'Captain Cy');
  assert.equal(nickOf((await api('GET', `/api/groups/${group.id}`, { token: dee.token })).body.group, cy), 'Captain Cy');
  assert.equal(nickOf((await api('GET', `/api/groups/${other.id}`, { token: cy.token })).body.group, cy), undefined);
  assert.equal(nickOf(set.body.group, dee), undefined); // nobody else gets one
  assert.equal((await nick(cy, cy, 'x'.repeat(33))).status, 400);
  assert.match((await nick(cy, cy, 'x'.repeat(33))).body.error, /Nicknames can be up to 32/);

  // Changing someone else's takes Manage nicknames, and only for people below you.
  assert.equal((await nick(dee, cy, 'Nope')).status, 403);
  const role = (await api('POST', `/api/groups/${group.id}/roles`, { token: ana.token,
    body: { name: 'Namer', color: 1, permissions: ['manage_nicknames'] } })).body.group.roles.at(-1);
  assert.deepEqual(role.permissions, ['manage_nicknames']);
  await api('PUT', `/api/groups/${group.id}/members/${ben.id}/roles`, { token: ana.token, body: { roleIds: [role.id] } });
  assert.equal((await nick(ben, ana, 'Boss')).status, 403); // the owner is above everyone
  assert.equal((await nick(ben, { id: 'nobody' }, 'Ghost')).status, 404);
  assert.equal((await nick(ben, cy, 'Cyclone')).status, 200);
  const cleared = await nick(ana, cy, '');
  assert.equal(nickOf(cleared.body.group, cy), undefined);
  assert.equal((await nick(ana, cy, '')).status, 200); // already none: nothing new in the log
  assert.equal((await nick(dee, dee, 'Dee Dee')).status, 200); // your own: not in the log

  // Not a member of that server: not found.
  assert.equal((await nick(ana, ana, 'Visitor', other.id)).status, 404);

  const lines = (await api('GET', `/api/channels/${log}/messages`, { token: ana.token })).body.messages
    .map(m => `${shownName(m.username)} ${m.text}`).filter(l => l.includes('nickname'));
  assert.deepEqual(lines, ['nkben changed nkcy’s nickname to Cyclone', 'nkana cleared nkcy’s nickname']);

  // Leaving drops it: back with no nickname.
  await api('POST', `/api/groups/${group.id}/leave`, { token: dee.token });
  await api('POST', '/api/groups/join', { token: dee.token, body: { code: group.inviteCode } });
  assert.equal(nickOf((await api('GET', `/api/groups/${group.id}`, { token: dee.token })).body.group, dee), undefined);
});
