// Roles that limit links: "Can’t send links" and "No link previews".
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';
import { hasLink } from '../links.mjs';

let server, base, db;
before(async () => {
  db = openDatabase(':memory:');
  server = createApp({ db, liveKit: liveKit({}), attemptsPerMinute: 1000, messagesPer10s: 1000 }).listen(0);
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
async function server3(name) {
  const [owner, member, mod] = [await person(`${name}o`), await person(`${name}m`), await person(`${name}d`)];
  let group = (await api('POST', '/api/groups', { token: owner.token, body: { name } })).body.group;
  for (const who of [member, mod]) await api('POST', '/api/groups/join', { token: who.token, body: { code: group.inviteCode } });
  group = (await api('POST', `/api/groups/${group.id}/roles`, { token: owner.token, body: { name: 'Mods', permissions: ['manage_messages'] } })).body.group;
  await api('PUT', `/api/groups/${group.id}/members/${mod.id}/roles`, { token: owner.token, body: { roleIds: [group.roles.find(r => r.name === 'Mods').id] } });
  return { owner, member, mod, group, general: group.channels[0].id };
}
const detail = async (group, who) => (await api('GET', `/api/groups/${group.id}`, { token: who.token })).body.group;
const say = (who, channel, text) => api('POST', `/api/channels/${channel}/messages`, { token: who.token, body: { text } });

test('hasLink: addresses count, ordinary words and lone GIF links do not', () => {
  for (const t of ['https://example.com', 'see example.com/x', 'discord.gg/abc', 'www.foo.org', 'Join my.site.io now']) assert.equal(hasLink(t), true, t);
  for (const t of ['hello', 'e.g. this', 'v1.2', 'notes.txt', 'https://media.giphy.com/media/abc123/giphy.gif', 'end.']) assert.equal(hasLink(t), false, t);
});

test('a role can stop its members sending links, and turn off their link previews', async () => {
  const { owner, member, mod, group, general } = await server3('lnk');
  let g = (await api('POST', `/api/groups/${group.id}/roles`, { token: owner.token, body: { name: 'Muted links', noLinks: true } })).body.group;
  const role = g.roles.find(r => r.name === 'Muted links');
  assert.equal(role.noLinks, true);
  assert.equal(role.noEmbeds, undefined);
  for (const who of [member, mod, owner]) {
    await api('PUT', `/api/groups/${group.id}/members/${who.id}/roles`, { token: owner.token,
      body: { roleIds: [role.id, ...(who === mod ? [g.roles.find(r => r.name === 'Mods').id] : [])] } });
  }
  const refused = await say(member, general, 'look at example.com');
  assert.equal(refused.status, 403);
  assert.match(refused.body.error, /links/);
  assert.equal((await say(member, general, 'no link here')).status, 200);
  assert.equal((await say(member, general, 'https://media.giphy.com/media/abc123/giphy.gif')).status, 200);
  // Moderators and the owner aren't held back.
  assert.equal((await say(mod, general, 'https://example.com')).status, 200);
  assert.equal((await say(owner, general, 'https://example.com')).status, 200);
  // Editing a link in is refused too.
  const sent = (await say(member, general, 'plain')).body.message;
  assert.equal((await api('PATCH', `/api/messages/${sent.id}`, { token: member.token, body: { text: 'https://x.com' } })).status, 403);

  // No link previews: links go through, marked so apps show no card.
  g = (await api('PATCH', `/api/roles/${role.id}`, { token: owner.token, body: { noLinks: false, noEmbeds: true } })).body.group;
  assert.deepEqual([g.roles.find(r => r.id === role.id).noLinks, g.roles.find(r => r.id === role.id).noEmbeds], [undefined, true]);
  const card = await say(member, general, 'https://example.com');
  assert.equal(card.status, 200);
  assert.equal(card.body.message.noEmbeds, true);
  assert.equal((await say(mod, general, 'https://example.com')).body.message.noEmbeds, undefined);
  // Left out (older apps): kept.
  g = (await api('PATCH', `/api/roles/${role.id}`, { token: owner.token, body: { name: 'Quiet' } })).body.group;
  assert.equal(g.roles.find(r => r.id === role.id).noEmbeds, true);
  // A member can't set them without manage_roles.
  assert.equal((await api('PATCH', `/api/roles/${role.id}`, { token: member.token, body: { noEmbeds: false } })).status, 403);
});
