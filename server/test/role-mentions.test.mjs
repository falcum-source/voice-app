// Role mentions: @Role pings everyone in it if the role lets anyone mention it. @everyone and @here, and roles that
// don't, take the "Mention @everyone, @here and all roles" permission, or the server letting everyone do it.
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
const mentionsIn = async (group, who) => (await api('GET', '/api/groups', { token: who.token })).body.groups.find(g => g.id === group.id).mentions;
const read = async (channel, who) => {
  const { messages } = (await api('GET', `/api/channels/${channel}/messages`, { token: who.token })).body;
  await api('POST', `/api/channels/${channel}/read`, { token: who.token, body: {} });
  return messages;
};

test('roles, @everyone and @here ping only as the server allows', async () => {
  const [owner, ana, ben, cat] = [await person('rmowner'), await person('rmana'), await person('rmben'), await person('rmcat')];
  const group = (await api('POST', '/api/groups', { token: owner.token, body: { name: 'Pings' } })).body.group;
  for (const who of [ana, ben, cat]) await api('POST', '/api/groups/join', { token: who.token, body: { code: group.inviteCode } });
  let g = (await api('POST', `/api/groups/${group.id}/roles`, { token: owner.token, body: { name: 'Night Crew' } })).body.group;
  const crew = g.roles.find(r => r.name === 'Night Crew');
  assert.equal(crew.mentionable, undefined); // anyone can mention it
  g = (await api('POST', `/api/groups/${group.id}/roles`, { token: owner.token, body: { name: 'Mods', permissions: ['mention_everyone'] } })).body.group;
  const mods = g.roles.find(r => r.name === 'Mods');
  await api('PUT', `/api/groups/${group.id}/members/${ana.id}/roles`, { token: owner.token, body: { roleIds: [crew.id] } });
  await api('PUT', `/api/groups/${group.id}/members/${cat.id}/roles`, { token: owner.token, body: { roleIds: [mods.id] } });
  const channel = g.channels[0].id;
  const say = (who, text) => api('POST', `/api/channels/${channel}/messages`, { token: who.token, body: { text } });

  // Ben (no roles) pings the role: Ana is pinged, and sees it marked.
  await say(ben, 'hi @night crew, ready?');
  assert.equal(await mentionsIn(group, ana), 1);
  assert.equal(await mentionsIn(group, cat), 0);
  assert.equal((await read(channel, ana)).at(-1).pingedMe, true);
  assert.equal((await read(channel, cat)).at(-1).pingedMe, undefined);

  // Ben can't use @everyone or @here: nobody is pinged.
  await say(ben, '@everyone look');
  await say(ben, '@here look');
  assert.equal(await mentionsIn(group, cat), 0);
  assert.equal((await api('GET', `/api/groups/${group.id}`, { token: ben.token })).body.group.canMentionEveryone, undefined);

  // The role made unmentionable: Ben's @Night Crew no longer pings; Cat (Mods: mention_everyone) still can.
  const patched = await api('PATCH', `/api/roles/${crew.id}`, { token: owner.token, body: { mentionable: false } });
  assert.equal(patched.body.group.roles.find(r => r.id === crew.id).mentionable, false);
  await read(channel, ana);
  await say(ben, '@Night Crew again');
  assert.equal(await mentionsIn(group, ana), 0);
  await say(cat, '@Night Crew from a mod');
  assert.equal(await mentionsIn(group, ana), 1);

  // Cat's @everyone pings everyone else (who can see the channel).
  await read(channel, ana);
  await say(cat, '@everyone meeting now');
  for (const who of [owner, ana, ben]) assert.ok(await mentionsIn(group, who) >= 1);
  assert.equal(await mentionsIn(group, cat), 0);

  // The owner lets everyone do it: Ben's @here pings those online, and he sees he can.
  for (const who of [owner, ana, cat]) await read(channel, who);
  const on = await api('PATCH', `/api/groups/${group.id}/settings`, { token: owner.token, body: { everyoneMentions: true } });
  assert.equal(on.body.group.settings.everyoneMentions, true);
  assert.equal((await api('GET', `/api/groups/${group.id}`, { token: ben.token })).body.group.canMentionEveryone, true);
  await say(ben, '@here anyone?');
  assert.equal(await mentionsIn(group, cat), 1);
  // Changing it takes managing the server.
  assert.equal((await api('PATCH', `/api/groups/${group.id}/settings`, { token: ben.token, body: { everyoneMentions: false } })).status, 403);
  // Only the owner and those with the permission can give it to a role.
  assert.equal((await api('POST', `/api/groups/${group.id}/roles`, { token: ben.token, body: { name: 'X', permissions: ['mention_everyone'] } })).status, 403);
});
