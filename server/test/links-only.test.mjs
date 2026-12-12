// Links-only channels: every message has to have a link in it (those who manage messages or channels are left out).
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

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
  return { status: response.status, body: await response.json().catch(() => null) };
}
async function person(username) {
  const { body } = await api('POST', '/api/signup', { body: { email: `${username}@example.com`, username, password: 'password123' } });
  return { token: body.token, id: body.user.id };
}

test('links only: set by channel managers, refuses messages without a link, moderators exempt', async () => {
  const [owner, member, mod] = [await person('linkso'), await person('linksm'), await person('linksd')];
  let group = (await api('POST', '/api/groups', { token: owner.token, body: { name: 'links' } })).body.group;
  for (const who of [member, mod]) await api('POST', '/api/groups/join', { token: who.token, body: { code: group.inviteCode } });
  group = (await api('POST', `/api/groups/${group.id}/roles`, { token: owner.token, body: { name: 'Mods', permissions: ['manage_messages'] } })).body.group;
  await api('PUT', `/api/groups/${group.id}/members/${mod.id}/roles`, { token: owner.token, body: { roleIds: [group.roles.find(r => r.name === 'Mods').id] } });
  const general = group.channels[0].id;
  const say = (who, text) => api('POST', `/api/channels/${general}/messages`, { token: who.token, body: { text } });
  const channelFor = async who => (await api('GET', `/api/groups/${group.id}`, { token: who.token })).body.group.channels.find(c => c.id === general);

  assert.equal((await api('PATCH', `/api/channels/${general}`, { token: member.token, body: { linksOnly: true } })).status, 403);
  assert.equal((await api('PATCH', `/api/channels/${general}`, { token: owner.token, body: { linksOnly: true } })).status, 200);
  assert.equal((await channelFor(member)).linksOnly, true);
  assert.equal((await channelFor(member)).linksOnlyExempt, undefined);
  assert.equal((await channelFor(mod)).linksOnlyExempt, true);
  const page = (await api('GET', `/api/channels/${general}/messages`, { token: member.token })).body.channel;
  assert.equal(page.linksOnly, true);

  const refused = await say(member, 'just chatting');
  assert.equal(refused.status, 400);
  assert.match(refused.body.error, /links only/);
  const sent = await say(member, 'look at this https://example.com/page');
  assert.equal(sent.status, 200);
  assert.equal((await say(member, 'example.com')).status, 200);
  // Editing the link away is refused too.
  assert.equal((await api('PATCH', `/api/messages/${sent.body.message.id}`, { token: member.token, body: { text: 'gone' } })).status, 400);
  // Moderators can still write anything.
  assert.equal((await say(mod, 'Please only post links here.')).status, 200);

  assert.equal((await api('PATCH', `/api/channels/${general}`, { token: owner.token, body: { linksOnly: false } })).status, 200);
  assert.equal((await channelFor(member)).linksOnly, undefined);
  assert.equal((await say(member, 'just chatting')).status, 200);
});
