// The moderation commands typed in a server's chat: /mute (and /unmute), /clear, and the Mute members permission
// (which older apps, not knowing it, must not take off a role when they save it).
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
  return { token: body.token, id: body.user.id, username: body.user.username };
}
async function serverWith(owner, ...others) {
  const group = (await api('POST', '/api/groups', { token: owner.token, body: { name: 'Commands' } })).body.group;
  for (const o of others) await api('POST', '/api/groups/join', { token: o.token, body: { code: group.inviteCode } });
  const channel = (await api('GET', `/api/groups/${group.id}`, { token: owner.token })).body.group.channels[0].id;
  return { group, channel };
}
const say = (channel, who, text) => api('POST', `/api/channels/${channel}/messages`, { token: who.token, body: { text } });
const detail = (group, who) => api('GET', `/api/groups/${group.id}`, { token: who.token }).then(r => r.body.group);

test('a muted member can’t write or react until unmuted; only people with Mute members (above them) can mute', async () => {
  const [ana, ben, cy] = [await person('mana'), await person('mben'), await person('mcy')];
  const { group, channel } = await serverWith(ana, ben, cy);
  const mute = (who, target, minutes = 10) => api('POST', `/api/groups/${group.id}/members/${target.id}/mute`, { token: who.token, body: { minutes } });

  assert.equal((await mute(ben, cy)).status, 403); // no permission
  const role = (await api('POST', `/api/groups/${group.id}/roles`, { token: ana.token, body: { name: 'Mod', color: 1, permissions: ['mute'] } })).body.group.roles.at(-1);
  await api('PUT', `/api/groups/${group.id}/members/${ben.id}/roles`, { token: ana.token, body: { roleIds: [role.id] } });
  assert.equal((await mute(ben, ana)).status, 403); // not the owner
  assert.equal((await mute(ben, ben)).status, 400);
  assert.equal((await mute(ben, cy, 0)).status, 400);

  const hello = (await say(channel, ana, 'hello')).body.message;
  const muted = await mute(ben, cy, 10);
  assert.equal(muted.status, 200);
  assert.ok(muted.body.mutedUntil > Date.now() + 9 * 60e3);
  assert.ok((await detail(group, ana)).members.find(m => m.id === cy.id).mutedUntil > Date.now());
  assert.equal((await detail(group, ana)).members.find(m => m.id === ben.id).mutedUntil, undefined);

  const refused = await say(channel, cy, 'hi');
  assert.equal(refused.status, 403);
  assert.match(refused.body.error, /muted/);
  assert.equal((await api('POST', `/api/messages/${hello.id}/react`, { token: cy.token, body: { emoji: '👍' } })).status, 403);
  // Leaving and coming back doesn't lift it.
  await api('POST', `/api/groups/${group.id}/leave`, { token: cy.token });
  await api('POST', '/api/groups/join', { token: cy.token, body: { code: group.inviteCode } });
  assert.equal((await say(channel, cy, 'back')).status, 403);
  // DMs aren't affected.
  const dm = (await api('POST', '/api/dms', { token: cy.token, body: { userIds: [ana.id] } })).body.dm;
  assert.equal((await say(dm.channelId, cy, 'psst')).status, 200);

  assert.equal((await api('DELETE', `/api/groups/${group.id}/members/${cy.id}/mute`, { token: cy.token })).status, 403);
  assert.equal((await api('DELETE', `/api/groups/${group.id}/members/${cy.id}/mute`, { token: ben.token })).status, 200);
  assert.equal((await say(channel, cy, 'free')).status, 200);
  assert.equal((await detail(group, ana)).members.find(m => m.id === cy.id).mutedUntil, undefined);
});

test('member lists show only active mutes in the requested server', async () => {
  const [owner, a, b] = [await person('listowner'), await person('lista'), await person('listb')];
  const { group } = await serverWith(owner, a, b);
  const { group: other } = await serverWith(owner, a, b);
  const put = db.prepare('INSERT INTO mutes (group_id, user_id, until) VALUES (?, ?, ?)');
  const until = Date.now() + 60000;
  put.run(group.id, a.id, until);
  put.run(group.id, b.id, Date.now() - 1);
  put.run(other.id, b.id, until + 5000);
  const active = async g => (await detail(g, owner)).members
    .filter(m => m.mutedUntil != null).map(m => [m.id, m.mutedUntil]);
  assert.deepEqual(await active(group), [[a.id, until]]);
  assert.deepEqual(await active(other), [[b.id, until + 5000]]);
});

test('/mute tells them in the channel it was typed in', async () => {
  const [ana, cy] = [await person('tana'), await person('tcy')];
  const { group, channel } = await serverWith(ana, cy);
  const mute = body => api('POST', `/api/groups/${group.id}/members/${cy.id}/mute`, { token: ana.token, body });
  const notices = async () => (await api('GET', `/api/channels/${channel}/messages`, { token: cy.token })).body.messages.filter(m => m.kind === 'mute');

  assert.equal((await mute({ minutes: 10 })).status, 200); // older apps send no channel: no notice
  assert.equal((await notices()).length, 0);
  assert.equal((await mute({ minutes: 120, channelId: 'nope' })).status, 200);
  assert.equal((await notices()).length, 0);
  assert.equal((await mute({ minutes: 120, channelId: channel })).status, 200);
  const [notice] = await notices();
  assert.equal(notice.userId, cy.id);
  assert.match(notice.text, /tcy, you’ve been muted for 2 hours/);
});

test('/clear deletes the newest messages for everyone, only with Manage messages', async () => {
  const [ana, ben] = [await person('cana'), await person('cben')];
  const { channel } = await serverWith(ana, ben);
  for (let i = 1; i <= 5; i++) await say(channel, i % 2 ? ana : ben, `m${i}`);
  const clear = (who, count) => api('POST', `/api/channels/${channel}/clear`, { token: who.token, body: { count } });

  assert.equal((await clear(ben, 2)).status, 403);
  assert.equal((await clear(ana, 0)).status, 400);
  assert.equal((await clear(ana, 101)).status, 400);
  assert.deepEqual((await clear(ana, 3)).body, { deleted: 3 });
  const left = (await api('GET', `/api/channels/${channel}/messages`, { token: ben.token })).body.messages;
  const words = left.filter(m => !m.deleted && !m.kind).map(m => m.text);
  assert.deepEqual(words, ['m1', 'm2']);
  // Ones already deleted don't count again.
  assert.deepEqual((await clear(ana, 100)).body.deleted >= 2, true);
});

test('/clear isn’t for DMs', async () => {
  const [ana, ben] = [await person('dana'), await person('dben')];
  await serverWith(ana, ben); // people who share a server can message each other
  const dm = (await api('POST', '/api/dms', { token: ana.token, body: { userIds: [ben.id] } })).body.dm;
  assert.equal((await api('POST', `/api/channels/${dm.channelId}/clear`, { token: ana.token, body: { count: 1 } })).status, 403);
});

test('a role saved by an older app keeps Mute members; a newer app can take it off', async () => {
  const [ana] = [await person('rana')];
  const { group } = await serverWith(ana);
  const role = (await api('POST', `/api/groups/${group.id}/roles`, { token: ana.token, body: { name: 'Mod', color: 1, permissions: ['mute', 'kick'] } })).body.group.roles.at(-1);
  const save = body => api('PATCH', `/api/roles/${role.id}`, { token: ana.token, body }).then(r => r.body.group.roles.find(x => x.id === role.id).permissions);

  assert.deepEqual((await save({ permissions: ['kick', 'ban'] })).sort(), ['ban', 'kick', 'mute']);
  const all = ['admin', 'manage_server', 'manage_roles', 'manage_channels', 'manage_messages', 'kick', 'ban', 'disconnect', 'mute'];
  assert.deepEqual((await save({ permissions: ['ban'], knownPermissions: all })).sort(), ['ban']);
});
