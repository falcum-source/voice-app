// Runs the API against a real LiveKit dev server when one is reachable on LIVEKIT_TEST_URL
// (livekit-server --dev: key "devkey", secret "secret"); voice occupancy checks are skipped otherwise.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase, shownName } from '../db.mjs';
import { liveKit, signToken } from '../livekit.mjs';

const lkUrl = process.env.LIVEKIT_TEST_URL || 'ws://127.0.0.1:7880';
const lkConfig = { url: lkUrl, apiKey: 'devkey', apiSecret: 'secret' };
const voiceService = liveKit(lkConfig);
let server, base, lkUp = false;

before(async () => {
  lkUp = await fetch(lkUrl.replace('ws', 'http')).then(() => true, () => false);
  const app = createApp({ db: openDatabase(':memory:'), liveKit: voiceService, mail: { ready: false, trustTestOwners: true }, adminEmails: ['admin@example.com'], attemptsPerMinute: 1000, accountGraceMs: 0 });
  server = app.listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  base = `http://127.0.0.1:${server.address().port}`;
});
after(() => server.close());

async function api(method, path, { token, body } = {}) {
  const response = await fetch(base + path, {
    method, headers: { 'content-type': 'application/json', ...(token && { authorization: 'Bearer ' + token }) },
    ...(body && { body: JSON.stringify(body) }),
  });
  return { status: response.status, body: await response.json() };
}
const signup = (name, email = name + '@example.com') =>
  api('POST', '/api/signup', { body: { email, username: name, password: 'password123' } }).then(r => r.body);

test('sign up, sign in, sign out', async () => {
  const made = await signup('alice');
  assert.ok(made.token);
  assert.equal(shownName(made.user.username), 'alice');
  assert.equal((await api('POST', '/api/signup', { body: { email: 'ALICE@example.com', username: 'x2', password: 'password123' } })).status, 409);
  assert.equal((await api('POST', '/api/signup', { body: { email: 'b@example.com', username: 'bob', password: 'short' } })).status, 400);
  assert.equal((await api('POST', '/api/login', { body: { login: 'alice', password: 'wrong-password' } })).status, 401);
  const login = await api('POST', '/api/login', { body: { login: 'Alice@Example.com', password: 'password123' } });
  assert.equal(login.status, 200);
  assert.equal(shownName((await api('GET', '/api/me', { token: login.body.token })).body.user.username), 'alice');
  await api('POST', '/api/logout', { token: login.body.token });
  assert.equal((await api('GET', '/api/me', { token: login.body.token })).status, 401);
  assert.equal((await api('GET', '/api/me', { token: made.token })).status, 200);
});

test('groups, invite codes, rooms, removal and bans', async () => {
  const owner = await signup('owner');
  const friend = await signup('friend');
  const { group } = (await api('POST', '/api/groups', { token: owner.token, body: { name: 'Squad' } })).body;
  assert.equal(group.rooms.length, 1);
  assert.equal(group.rooms[0].name, 'Lobby');
  assert.ok(group.isOwner);

  // Not a member yet: the group is invisible.
  assert.equal((await api('GET', `/api/groups/${group.id}`, { token: friend.token })).status, 404);
  assert.equal((await api('POST', '/api/groups/join', { token: friend.token, body: { code: 'NOPE' } })).status, 404);
  const joined = await api('POST', '/api/groups/join', { token: friend.token, body: { code: group.inviteCode.toLowerCase() } });
  assert.equal(joined.status, 200);
  assert.equal(joined.body.group.isOwner, false);
  assert.equal(joined.body.group.members.length, 2);

  // Only the owner manages rooms.
  assert.equal((await api('POST', `/api/groups/${group.id}/rooms`, { token: friend.token, body: { name: 'Ranked' } })).status, 403);
  const added = await api('POST', `/api/groups/${group.id}/rooms`, { token: owner.token, body: { name: 'Ranked' } });
  assert.deepEqual(added.body.group.rooms.map(r => r.name), ['Lobby', 'Ranked']);

  // A new invite code stops the old one working.
  const fresh = (await api('POST', `/api/groups/${group.id}/invite`, { token: owner.token })).body.inviteCode;
  assert.notEqual(fresh, group.inviteCode);

  // Removed with a ban: can't come back, even with the new code.
  await api('DELETE', `/api/groups/${group.id}/members/${friend.user.id}?ban=1`, { token: owner.token });
  assert.equal((await api('GET', `/api/groups/${group.id}`, { token: friend.token })).status, 404);
  assert.equal((await api('POST', '/api/groups/join', { token: friend.token, body: { code: fresh } })).status, 403);

  assert.equal((await api('POST', `/api/groups/${group.id}/leave`, { token: owner.token })).status, 400);
  await api('DELETE', `/api/groups/${group.id}`, { token: owner.token });
  assert.deepEqual((await api('GET', '/api/groups', { token: owner.token })).body.groups, []);
});

test('voice pass is only for members and only for that room', async () => {
  const a = await signup('voicea');
  const b = await signup('voiceb');
  const { group } = (await api('POST', '/api/groups', { token: a.token, body: { name: 'Voice' } })).body;
  const roomId = group.rooms[0].id;
  assert.equal((await api('POST', `/api/rooms/${roomId}/token`, { token: b.token })).status, 404);
  const pass = (await api('POST', `/api/rooms/${roomId}/token`, { token: a.token })).body;
  assert.equal(pass.url, lkUrl);
  const claims = JSON.parse(Buffer.from(pass.token.split('.')[1], 'base64url'));
  assert.equal(claims.sub, a.user.id);
  assert.equal(shownName(claims.name), 'voicea');
  assert.equal(claims.video.room, 'room_' + roomId);
  assert.ok(claims.exp - claims.nbf <= 15 * 60 + 10);
});

test('who is in voice comes from LiveKit', async t => {
  if (!lkUp) return t.skip('no LiveKit dev server running');
  const a = await signup('occa');
  const { group } = (await api('POST', '/api/groups', { token: a.token, body: { name: 'Occupancy' } })).body;
  const room = 'room_' + group.rooms[0].id;
  // Create the room on LiveKit with an empty-timeout, then check the API reads an empty list without failing.
  const admin = signToken(lkConfig, { grants: { roomCreate: true } });
  const made = await fetch(lkUrl.replace('ws', 'http') + '/twirp/livekit.RoomService/CreateRoom', {
    method: 'POST', headers: { authorization: 'Bearer ' + admin, 'content-type': 'application/json' }, body: JSON.stringify({ name: room, empty_timeout: 60 }),
  });
  assert.equal(made.status, 200, 'our signed admin token is accepted by LiveKit');
  const detail = (await api('GET', `/api/groups/${group.id}`, { token: a.token })).body.group;
  assert.deepEqual(detail.rooms[0].inVoice, []);
  t.diagnostic('LiveKit accepted the server-signed tokens');
  const health = await (await fetch(base + '/api/health')).json();
  assert.equal(health.voice, 'ok');
  const wrong = liveKit({ ...lkConfig, apiSecret: 'not-the-secret' });
  assert.equal(await wrong.status(), 'keys rejected');
});

test('blocking, reporting, admin review and account deletion', async () => {
  const me = await signup('reporter');
  const them = await signup('troll');
  const admin = await signup('admin', 'admin@example.com');
  await api('POST', `/api/blocks/${them.user.id}`, { token: me.token });
  assert.deepEqual((await api('GET', '/api/blocks', { token: me.token })).body.blocked.map(u => shownName(u.username)), ['troll']);
  await api('DELETE', `/api/blocks/${them.user.id}`, { token: me.token });
  assert.deepEqual((await api('GET', '/api/blocks', { token: me.token })).body.blocked, []);

  assert.equal((await api('POST', '/api/reports', { token: me.token, body: { userId: them.user.id, reason: 'Shouting slurs in voice' } })).status, 200);
  assert.equal((await api('GET', '/api/admin/reports', { token: me.token })).status, 403);
  const reports = (await api('GET', '/api/admin/reports', { token: admin.token })).body.reports;
  assert.equal(reports.length, 1);
  assert.equal(shownName(reports[0].target.username), 'troll');
  await api('POST', `/api/admin/reports/${reports[0].id}/resolve`, { token: admin.token });
  assert.equal((await api('GET', '/api/admin/reports', { token: admin.token })).body.reports.length, 0);

  assert.equal((await api('DELETE', '/api/me', { token: them.token, body: { password: 'nope-nope' } })).status, 401);
  assert.equal((await api('DELETE', '/api/me', { token: them.token, body: { password: 'password123' } })).status, 200);
  assert.equal((await api('GET', '/api/me', { token: them.token })).status, 401);
  assert.equal((await api('POST', '/api/login', { body: { login: 'troll', password: 'password123' } })).status, 401);
});

test('an app that opens clears a call it left behind on the same device', async () => {
  const a = await signup('ghost');
  assert.equal((await api('POST', '/api/voice/leave', { token: a.token, body: {} })).status, 400);
  assert.equal((await api('POST', '/api/voice/leave', { token: a.token, body: { device: 'abcdefgh12345678' } })).status, 200);
  assert.equal((await api('POST', '/api/voice/leave', { body: { device: 'abcdefgh12345678' } })).status, 401);
});

test('someone with a group open hears straight away when another person joins or leaves voice', async t => {
  const a = await signup('livea');
  const b = await signup('liveb');
  const { group } = (await api('POST', '/api/groups', { token: a.token, body: { name: 'Live' } })).body;
  await api('POST', '/api/groups/join', { token: b.token, body: { code: group.inviteCode } });
  const { mark } = (await api('GET', `/api/groups/${group.id}`, { token: a.token })).body;
  assert.ok(mark);

  // HTTP notifications alone don't put b on a real WebRTC connection. Supply the
  // corresponding occupancy change so this test works with a dev server too.
  let present = false;
  const room = 'room_' + group.rooms[0].id;
  t.mock.method(voiceService, 'occupants', async names =>
    new Map(names.map(name => [name, name === room && present ? [b.user.id] : []])));
  t.mock.method(voiceService, 'known', () => true);
  // a's app waits for a change; b joins voice 200 ms later.
  const started = Date.now();
  const waiting = api('GET', `/api/groups/${group.id}?mark=${mark}`, { token: a.token });
  await new Promise(resolve => setTimeout(resolve, 200));
  present = true;
  await api('POST', `/api/rooms/${group.rooms[0].id}/joined`, { token: b.token });
  const woke = await waiting;
  assert.equal(woke.status, 200);
  assert.notEqual(woke.body.mark, mark);
  assert.ok(Date.now() - started < 3000, 'answered as soon as b joined, not after the wait ran out');

  // And again when b leaves.
  const leaving = api('GET', `/api/groups/${group.id}?mark=${woke.body.mark}`, { token: a.token });
  await new Promise(resolve => setTimeout(resolve, 200));
  present = false;
  await api('POST', '/api/voice/leave', { token: b.token, body: { device: 'deviceofb1234' } });
  assert.notEqual((await leaving).body.mark, woke.body.mark);

  // Someone outside the group can't wait on it.
  const c = await signup('livec');
  assert.equal((await api('GET', `/api/groups/${group.id}?mark=${mark}`, { token: c.token })).status, 404);
});

test('calling someone in a DM rings them until they answer, decline or the caller hangs up', async t => {
  // No WebRTC clients in this test. Simulate a confirmed empty room when running
  // offline, since a failed lookup alone mustn't stop a call.
  if (!lkUp) {
    t.mock.method(voiceService, 'occupants', async names => new Map(names.map(name => [name, []])));
    t.mock.method(voiceService, 'known', () => true);
  }
  const a = await signup('callera');
  const b = await signup('calleeb');
  await api('POST', '/api/friends', { token: a.token, body: { username: b.user.username } });
  await api('POST', `/api/friends/${a.user.id}/accept`, { token: b.token });
  const { dm } = (await api('POST', '/api/dms', { token: a.token, body: { userIds: [b.user.id] } })).body;

  const first = (await api('GET', '/api/calls', { token: b.token })).body;
  assert.deepEqual(first.calls, []);

  // b's app waits; a starts the call 200 ms later and b hears it straight away.
  const waiting = api('GET', `/api/calls?mark=${first.mark}`, { token: b.token });
  setTimeout(() => api('POST', `/api/dms/${dm.id}/call/joined`, { token: a.token }), 200);
  const rang = (await waiting).body;
  assert.equal(rang.calls.length, 1);
  assert.equal(shownName(rang.calls[0].from.username), 'callera');
  assert.equal(rang.calls[0].chatId, dm.id);
  assert.deepEqual((await api('GET', '/api/calls', { token: a.token })).body.calls, [], 'the caller isn\'t rung');

  // Declining stops it for b.
  await api('POST', `/api/dms/${dm.id}/call/decline`, { token: b.token });
  assert.deepEqual((await api('GET', '/api/calls', { token: b.token })).body.calls, []);

  // A new call, then a hangs up before b answers: the ringing stops.
  await api('POST', `/api/dms/${dm.id}/call/joined`, { token: a.token });
  assert.equal((await api('GET', '/api/calls', { token: b.token })).body.calls.length, 1);
  await api('POST', '/api/voice/leave', { token: a.token, body: { device: 'devicea12345' } });
  assert.deepEqual((await api('GET', '/api/calls', { token: b.token })).body.calls, []);

  // Someone else can't get a pass for the call.
  const c = await signup('outsiderc');
  assert.equal((await api('POST', `/api/dms/${dm.id}/call/token`, { token: c.token })).status, 404);
  assert.ok((await api('GET', '/api/dms', { token: b.token })).body.dms[0].inCall);

  // Each call left a line in the chat; once everyone left, it says how it went.
  const { messages } = (await api('GET', `/api/channels/${dm.channelId}/messages`, { token: b.token })).body;
  const notes = messages.filter(m => m.kind === 'call');
  assert.equal(notes.length, 2);
  assert.equal(shownName(notes[0].username), 'callera');
  assert.equal(notes.at(-1).text, 'started a call that nobody answered');
  // The list of conversations says its newest line is a call's, so the app can show it as one.
  assert.equal((await api('GET', '/api/dms', { token: b.token })).body.dms[0].last.kind, 'call');
});

test('server roles, automatic roles, and join and leave messages', async () => {
  const owner = await signup('roleowner');
  const joiner = await signup('rolejoiner');
  const { group } = (await api('POST', '/api/groups', { token: owner.token, body: { name: 'Roles Place' } })).body;
  const general = group.channels[0].id;
  assert.ok(group.settings, 'the owner sees the settings');

  // Roles: one given automatically to newcomers, one by hand.
  let g = (await api('POST', `/api/groups/${group.id}/roles`, { token: owner.token, body: { name: 'Member', color: 0x57f287, auto: true } })).body.group;
  g = (await api('POST', `/api/groups/${group.id}/roles`, { token: owner.token, body: { name: 'Mod', color: 0xed4245 } })).body.group;
  const [member, mod] = g.roles;
  assert.deepEqual(g.roles.map(r => [r.name, r.auto]), [['Member', true], ['Mod', false]]);
  assert.equal((await api('POST', `/api/groups/${group.id}/roles`, { token: joiner.token, body: { name: 'Sneaky' } })).status, 404);

  // A role can be kept off profiles (hidden) and kept from colouring names (plain); leaving them out keeps them.
  g = (await api('PATCH', `/api/roles/${mod.id}`, { token: owner.token, body: { hidden: true, plain: true } })).body.group;
  assert.deepEqual(g.roles.map(r => [r.name, r.hidden ?? false, r.plain ?? false]), [['Member', false, false], ['Mod', true, true]]);
  g = (await api('PATCH', `/api/roles/${mod.id}`, { token: owner.token, body: { name: 'Mod', plain: false } })).body.group;
  assert.deepEqual([g.roles[1].hidden, g.roles[1].plain], [true, undefined]);

  // Join and leave messages in #general.
  await api('PATCH', `/api/groups/${group.id}/settings`, { token: owner.token,
    body: { welcomeChannelId: general, welcomeText: 'Hi {user}, welcome to {server}', goodbyeChannelId: general } });

  await api('POST', '/api/groups/join', { token: joiner.token, body: { code: group.inviteCode } });
  g = (await api('GET', `/api/groups/${group.id}`, { token: joiner.token })).body.group;
  assert.equal(g.settings, undefined, 'members don\'t see the settings');
  assert.deepEqual(g.members.find(m => m.id === joiner.user.id).roleIds, [member.id], 'got the automatic role');

  // The owner gives the Mod role too.
  g = (await api('PUT', `/api/groups/${group.id}/members/${joiner.user.id}/roles`, { token: owner.token, body: { roleIds: [member.id, mod.id] } })).body.group;
  assert.deepEqual(g.members.find(m => m.id === joiner.user.id).roleIds.sort(), [member.id, mod.id].sort());

  await api('POST', `/api/groups/${group.id}/leave`, { token: joiner.token });
  const messages = (await api('GET', `/api/channels/${general}/messages`, { token: owner.token })).body.messages;
  assert.deepEqual(messages.map(m => [m.kind, m.text]), [
    ['join', 'Hi rolejoiner, welcome to Roles Place'],
    ['leave', 'rolejoiner left the server.'],
  ]);

  // Rejoining starts with only the automatic role again; deleting a role takes it off everyone.
  await api('POST', '/api/groups/join', { token: joiner.token, body: { code: group.inviteCode } });
  g = (await api('GET', `/api/groups/${group.id}`, { token: owner.token })).body.group;
  assert.deepEqual(g.members.find(m => m.id === joiner.user.id).roleIds, [member.id]);

  // A join line can be replied to: with the reply's ping on it tags whoever joined, with it off it doesn't.
  const joinLine = (await api('GET', `/api/channels/${general}/messages`, { token: owner.token })).body.messages.at(-1);
  assert.equal(joinLine.kind, 'join');
  const mentionsOfJoiner = async () => (await api('GET', `/api/groups/${group.id}`, { token: joiner.token })).body.group
    .channels.find(c => c.id === general).mentions;
  await api('POST', `/api/channels/${general}/messages`, { token: owner.token, body: { text: 'quiet hello', replyTo: joinLine.id, replyPing: false } });
  assert.equal(await mentionsOfJoiner(), 0);
  const answer = (await api('POST', `/api/channels/${general}/messages`, { token: owner.token, body: { text: 'welcome!', replyTo: joinLine.id } })).body.message;
  assert.equal(answer.replyTo.id, joinLine.id);
  assert.equal(await mentionsOfJoiner(), 1);
  g = (await api('DELETE', `/api/roles/${member.id}`, { token: owner.token })).body.group;
  assert.deepEqual(g.members.find(m => m.id === joiner.user.id).roleIds, []);

  // Turning the join message off.
  g = (await api('PATCH', `/api/groups/${group.id}/settings`, { token: owner.token, body: { welcomeChannelId: null } })).body.group;
  assert.equal(g.settings.welcomeChannelId, null);
});

test('a DM message reaches the other person at once, not at their next check', async () => {
  const a = await signup('fasta');
  const b = await signup('fastb');
  await api('POST', '/api/friends', { token: a.token, body: { username: b.user.username } });
  await api('POST', `/api/friends/${a.user.id}/accept`, { token: b.token });
  const { dm } = (await api('POST', '/api/dms', { token: a.token, body: { userIds: [b.user.id] } })).body;

  const first = (await api('GET', '/api/calls', { token: b.token })).body;
  const started = Date.now();
  const waiting = api('GET', `/api/calls?mark=${first.mark}`, { token: b.token });
  setTimeout(() => api('POST', `/api/channels/${dm.channelId}/messages`, { token: a.token, body: { text: 'hi' } }), 200);
  const woke = (await waiting).body;
  assert.ok(Date.now() - started < 5000, 'woken by the message');
  assert.notEqual(woke.dms, first.dms);
  const shown = (await api('GET', '/api/dms', { token: b.token })).body.dms.find(d => d.id === dm.id);
  assert.equal(shown.unread, 1);
});

test('a friend request reaches the other person at once, so their app needs no timer for it', async () => {
  const a = await signup('reqa');
  const b = await signup('reqb');
  const first = (await api('GET', '/api/calls', { token: b.token })).body;
  assert.ok(first.friends);
  const started = Date.now();
  const waiting = api('GET', `/api/calls?mark=${first.mark}`, { token: b.token });
  setTimeout(() => api('POST', '/api/friends', { token: a.token, body: { username: b.user.username } }), 200);
  const woke = (await waiting).body;
  assert.ok(Date.now() - started < 5000, 'woken by the request');
  assert.notEqual(woke.friends, first.friends);
  // Accepting changes it for the one who asked, and removing for both.
  const asker = (await api('GET', '/api/calls', { token: a.token })).body;
  await api('POST', `/api/friends/${a.user.id}/accept`, { token: b.token });
  const accepted = (await api('GET', '/api/calls', { token: a.token })).body;
  assert.notEqual(accepted.friends, asker.friends);
  await api('DELETE', `/api/friends/${b.user.id}`, { token: a.token });
  assert.notEqual((await api('GET', '/api/calls', { token: b.token })).body.friends, woke.friends);
});

test('a friend changing their status reaches you at once, even without a DM', async () => {
  const a = await signup('statusa');
  const b = await signup('statusb');
  await api('POST', '/api/friends', { token: a.token, body: { username: b.user.username } });
  await api('POST', `/api/friends/${a.user.id}/accept`, { token: b.token });

  const first = (await api('GET', '/api/calls', { token: b.token })).body;
  const started = Date.now();
  const waiting = api('GET', `/api/calls?mark=${first.mark}`, { token: b.token });
  setTimeout(() => api('PUT', '/api/me/status', { token: a.token, body: { status: 'dnd' } }), 200);
  const woke = (await waiting).body;
  assert.ok(Date.now() - started < 5000, 'woken by the change');
  assert.notEqual(woke.dms, first.dms);
  const friend = (await api('GET', '/api/friends', { token: b.token })).body.friends.find(f => f.id === a.user.id);
  assert.equal(friend.status, 'dnd');
});

test('role permissions: admins, kicks, bans, channels, messages, and who is above whom', async () => {
  const [owner, admin, mod, joe, sam] = await Promise.all(['permowner', 'permadmin', 'permmod', 'permjoe', 'permsam'].map(n => signup(n)));
  const { group } = (await api('POST', '/api/groups', { token: owner.token, body: { name: 'Perms' } })).body;
  for (const u of [admin, mod, joe, sam]) await api('POST', '/api/groups/join', { token: u.token, body: { code: group.inviteCode } });
  const role = (body) => api('POST', `/api/groups/${group.id}/roles`, { token: owner.token, body }).then(r => r.body.group.roles.at(-1));
  const adminRole = await role({ name: 'Admin', color: 0xff0000, permissions: ['admin', 'nonsense'] });
  const modRole = await role({ name: 'Mod', color: 0x00ff00, permissions: ['kick', 'manage_messages', 'manage_roles'] });
  const memberRole = await role({ name: 'Member', color: 0x0000ff });
  assert.deepEqual(adminRole.permissions, ['admin']);
  const give = (who, ids, token = owner.token) => api('PUT', `/api/groups/${group.id}/members/${who.user.id}/roles`, { token, body: { roleIds: ids } });
  await give(admin, [adminRole.id]);
  await give(mod, [modRole.id]);

  // What each sees about themselves.
  const view = async u => (await api('GET', `/api/groups/${group.id}`, { token: u.token })).body.group;
  assert.ok((await view(admin)).permissions.includes('ban'));
  assert.ok((await view(admin)).settings);
  assert.deepEqual((await view(mod)).permissions.sort(), ['kick', 'manage_messages', 'manage_roles']);
  assert.equal((await view(mod)).settings, undefined);
  assert.deepEqual((await view(joe)).permissions, []);

  // Nobody without the permission; channels and rooms with Manage channels (an admin has it).
  assert.equal((await api('POST', `/api/groups/${group.id}/channels`, { token: joe.token, body: { name: 'nope' } })).status, 403);
  assert.equal((await api('POST', `/api/groups/${group.id}/channels`, { token: mod.token, body: { name: 'nope' } })).status, 403);
  const made = await api('POST', `/api/groups/${group.id}/channels`, { token: admin.token, body: { name: 'admins' } });
  assert.equal(made.status, 200);
  assert.equal((await api('DELETE', `/api/channels/${made.body.channel.id}`, { token: admin.token })).status, 200);
  assert.equal((await api('POST', `/api/groups/${group.id}/rooms`, { token: admin.token, body: { name: 'Games' } })).status, 200);
  assert.equal((await api('PATCH', `/api/groups/${group.id}`, { token: admin.token, body: { name: 'Perms 2' } })).status, 200);
  assert.equal((await api('PATCH', `/api/groups/${group.id}`, { token: mod.token, body: { name: 'Mine now' } })).status, 403);
  assert.equal((await api('DELETE', `/api/groups/${group.id}`, { token: admin.token })).status, 403); // only the owner

  // Deleting someone else's message: Manage messages.
  const channelId = (await view(joe)).channels[0].id;
  const said = (await api('POST', `/api/channels/${channelId}/messages`, { token: joe.token, body: { text: 'hi' } })).body.message;
  assert.equal((await api('DELETE', `/api/messages/${said.id}`, { token: sam.token })).status, 403);
  assert.equal((await api('DELETE', `/api/messages/${said.id}`, { token: mod.token })).status, 200);

  // Roles: a mod only manages roles below their own, and only gives permissions they have.
  assert.equal((await give(joe, [memberRole.id], mod.token)).status, 200);
  assert.equal((await give(joe, [memberRole.id, modRole.id], mod.token)).status, 403); // their own role
  assert.equal((await give(joe, [memberRole.id, adminRole.id], mod.token)).status, 403);
  assert.equal((await api('PATCH', `/api/roles/${memberRole.id}`, { token: mod.token, body: { permissions: ['ban'] } })).status, 403);
  assert.equal((await api('PATCH', `/api/roles/${memberRole.id}`, { token: mod.token, body: { permissions: ['kick'], color: 0x123456 } })).status, 200);
  assert.equal((await api('PATCH', `/api/roles/${adminRole.id}`, { token: mod.token, body: { name: 'Gone' } })).status, 403);
  assert.equal((await api('DELETE', `/api/roles/${modRole.id}`, { token: mod.token })).status, 403);
  // Reordering only moves roles below theirs.
  await api('PUT', `/api/groups/${group.id}/roles/order`, { token: mod.token, body: { roleIds: [memberRole.id, modRole.id, adminRole.id] } });
  assert.deepEqual((await view(owner)).roles.map(r => r.name), ['Admin', 'Mod', 'Member']);
  // The owner can still take roles away from anyone, and a mod can't touch the admin's roles.
  assert.equal((await give(admin, [], mod.token)).status, 403);

  // Kicking and banning: only people below you, never the owner; banning needs Ban members.
  assert.equal((await api('DELETE', `/api/groups/${group.id}/members/${admin.user.id}`, { token: mod.token })).status, 403);
  assert.equal((await api('DELETE', `/api/groups/${group.id}/members/${owner.user.id}`, { token: admin.token })).status, 403);
  assert.equal((await api('DELETE', `/api/groups/${group.id}/members/${sam.user.id}?ban=1`, { token: mod.token })).status, 403);
  assert.equal((await api('DELETE', `/api/groups/${group.id}/members/${sam.user.id}`, { token: mod.token })).status, 200);
  await api('POST', '/api/groups/join', { token: sam.token, body: { code: group.inviteCode } });
  assert.equal((await api('DELETE', `/api/groups/${group.id}/members/${sam.user.id}?ban=1`, { token: admin.token })).status, 200);
  assert.equal((await api('POST', '/api/groups/join', { token: sam.token, body: { code: group.inviteCode } })).status, 403);
  assert.equal((await api('GET', `/api/groups/${group.id}/bans`, { token: mod.token })).status, 403);
  assert.deepEqual((await api('GET', `/api/groups/${group.id}/bans`, { token: admin.token })).body.bans.map(b => shownName(b.username)), ['permsam']);
  assert.deepEqual((await api('DELETE', `/api/groups/${group.id}/bans/${sam.user.id}`, { token: admin.token })).body.bans, []);
  assert.equal((await api('POST', '/api/groups/join', { token: sam.token, body: { code: group.inviteCode } })).status, 200);
  assert.equal((await api('POST', `/api/groups/${group.id}/members/${joe.user.id}/disconnect`, { token: mod.token })).status, 403);
  assert.equal((await api('POST', `/api/groups/${group.id}/members/${joe.user.id}/disconnect`, { token: admin.token })).status, lkUp ? 200 : 503);
});

test('invite links and friend links', async () => {
  const owner = await signup('linkowner');
  const guest = await signup('linkguest');
  const { group } = (await api('POST', '/api/groups', { token: owner.token, body: { name: 'Link town' } })).body;
  const link = `https://destinovacall.com/invite/${group.inviteCode}`;

  // What the link leads to, then joining with the whole link pasted.
  const { invite } = (await api('GET', `/api/invites/${group.inviteCode}`, { token: guest.token })).body;
  assert.deepEqual([invite.name, invite.members, invite.joined], ['Link town', 1, false]);
  assert.equal((await api('POST', '/api/groups/join', { token: guest.token, body: { code: link } })).body.group.id, group.id);
  assert.equal((await api('GET', `/api/invites/${group.inviteCode.toLowerCase()}`, { token: guest.token })).body.invite.joined, true);
  assert.equal((await api('GET', '/api/invites/NOPE2345', { token: guest.token })).status, 404);

  // A friend link: the same one each time until a new one is made, which stops the old one.
  const { code } = (await api('GET', '/api/me/friend-link', { token: owner.token })).body;
  assert.equal((await api('GET', '/api/me/friend-link', { token: owner.token })).body.code, code);
  const seen = (await api('GET', `/api/friend-links/${code}`, { token: guest.token })).body;
  assert.deepEqual([shownName(seen.user.username), seen.friend], ['linkowner', null]);
  assert.equal((await api('GET', `/api/friend-links/${code}`, { token: owner.token })).body.friend, 'you');
  const asked = (await api('POST', `/api/friend-links/${code.toLowerCase()}`, { token: guest.token })).body;
  assert.match(asked.message, /Friend request sent to linkowner/);
  assert.equal((await api('GET', `/api/friend-links/${code}`, { token: owner.token })).body.friend, 'you');
  assert.equal((await api('GET', `/api/friend-links/${code}`, { token: guest.token })).body.friend, 'outgoing');
  const fresh = (await api('POST', '/api/me/friend-link', { token: owner.token })).body.code;
  assert.notEqual(fresh, code);
  assert.equal((await api('GET', `/api/friend-links/${code}`, { token: guest.token })).status, 404);
});

test('roles can have gradient names, kept when an older app edits the role', async () => {
  const owner = await signup('gradowner');
  const { group } = (await api('POST', '/api/groups', { token: owner.token, body: { name: 'Gradients' } })).body;
  let g = (await api('POST', `/api/groups/${group.id}/roles`, { token: owner.token,
    body: { name: 'Sunset', color: 0xff5f6d, color2: 0xffc371, animated: true } })).body.group;
  const [role] = g.roles;
  assert.deepEqual([role.color, role.color2, role.animated], [0xff5f6d, 0xffc371, true]);

  // An app that doesn't know gradients renames it: the gradient stays.
  g = (await api('PATCH', `/api/roles/${role.id}`, { token: owner.token, body: { name: 'Dusk', color: 0x112233 } })).body.group;
  assert.deepEqual([g.roles[0].name, g.roles[0].color2, g.roles[0].animated], ['Dusk', 0xffc371, true]);

  // Back to one colour.
  g = (await api('PATCH', `/api/roles/${role.id}`, { token: owner.token, body: { color2: null } })).body.group;
  assert.equal(g.roles[0].color2, undefined);
  assert.equal(g.roles[0].animated, undefined);
});

test('roles can have an emoji or a picture as their icon', async () => {
  const owner = await signup('iconowner');
  const other = await signup('iconother');
  const { group } = (await api('POST', '/api/groups', { token: owner.token, body: { name: 'Icons' } })).body;
  const [role] = (await api('POST', `/api/groups/${group.id}/roles`, { token: owner.token, body: { name: 'Star', color: 0xffd200 } })).body.group.roles;

  // An emoji.
  let g = (await api('PUT', `/api/roles/${role.id}/icon`, { token: owner.token, body: { emoji: '⭐' } })).body.group;
  assert.equal(g.roles[0].icon, '⭐');
  assert.equal((await api('PUT', `/api/roles/${role.id}/icon`, { token: owner.token, body: { emoji: 'star' } })).status, 400);
  assert.equal((await api('PUT', `/api/roles/${role.id}/icon`, { token: other.token, body: { emoji: '⭐' } })).status, 404);

  // A picture replaces it, and anyone signed in can fetch it.
  const png = Buffer.from('89504e470d0a1a0a0000000d4948445200000001000000010806000000', 'hex');
  const put = await fetch(`${base}/api/roles/${role.id}/icon`, { method: 'PUT', body: png,
    headers: { 'content-type': 'image/png', authorization: 'Bearer ' + owner.token } });
  g = (await put.json()).group;
  assert.equal(g.roles[0].icon, undefined);
  assert.ok(g.roles[0].iconPicture);
  const got = await fetch(`${base}/api/roles/${role.id}/icon`, { headers: { authorization: 'Bearer ' + other.token } });
  assert.equal(got.headers.get('content-type'), 'image/png');
  assert.deepEqual(Buffer.from(await got.arrayBuffer()), png);
  const bad = await fetch(`${base}/api/roles/${role.id}/icon`, { method: 'PUT', body: Buffer.from('nope'),
    headers: { 'content-type': 'image/png', authorization: 'Bearer ' + owner.token } });
  assert.equal(bad.status, 400);

  // Taking it away.
  g = (await api('DELETE', `/api/roles/${role.id}/icon`, { token: owner.token })).body.group;
  assert.equal(g.roles[0].iconPicture, undefined);
  assert.equal((await fetch(`${base}/api/roles/${role.id}/icon`, { headers: { authorization: 'Bearer ' + other.token } })).status, 404);
});

test('server folder pictures are your own', async () => {
  const ana = await signup('folderana');
  const ben = await signup('folderben');
  const png = Buffer.from('89504e470d0a1a0a0000000d4948445200000001000000010806000000', 'hex');
  const put = await fetch(`${base}/api/me/folders/f1/picture`, { method: 'PUT', body: png,
    headers: { 'content-type': 'image/png', authorization: 'Bearer ' + ana.token } });
  assert.equal(put.status, 200);
  assert.ok((await put.json()).picture);
  const got = await fetch(`${base}/api/me/folders/f1/picture`, { headers: { authorization: 'Bearer ' + ana.token } });
  assert.equal(got.headers.get('content-type'), 'image/png');
  assert.deepEqual(Buffer.from(await got.arrayBuffer()), png);
  // Someone else's folder of the same id is theirs: nothing there.
  assert.equal((await fetch(`${base}/api/me/folders/f1/picture`, { headers: { authorization: 'Bearer ' + ben.token } })).status, 404);
  const bad = await fetch(`${base}/api/me/folders/f1/picture`, { method: 'PUT', body: Buffer.from('nope'),
    headers: { 'content-type': 'image/png', authorization: 'Bearer ' + ana.token } });
  assert.equal(bad.status, 400);
  assert.equal((await fetch(`${base}/api/me/folders/bad%20id/picture`, { headers: { authorization: 'Bearer ' + ana.token } })).status, 400);
  assert.equal((await api('DELETE', '/api/me/folders/f1/picture', { token: ana.token })).status, 200);
  assert.equal((await fetch(`${base}/api/me/folders/f1/picture`, { headers: { authorization: 'Bearer ' + ana.token } })).status, 404);
});

test('your own emojis: put up, saved from others, and usable anywhere with servers\' ones', async () => {
  const ana = await signup('emojiana');
  const ben = await signup('emojiben');
  const png = Buffer.from('89504e470d0a1a0a0000000d4948445200000001000000010806000000', 'hex');
  const upload = (token, name, body = png) => fetch(`${base}/api/me/custom-emojis?name=${encodeURIComponent(name)}`,
    { method: 'POST', body, headers: { 'content-type': 'image/png', authorization: 'Bearer ' + token } });

  let mine = await (await upload(ana.token, 'cool cat')).json();
  assert.deepEqual(mine.mine.map(e => e.name), ['cool_cat']);
  const cat = mine.mine[0].id;
  assert.equal((await upload(ana.token, 'cool_cat')).status, 400, 'names are unique');
  assert.equal((await upload(ana.token, 'bad', Buffer.from('nope'))).status, 400, 'only pictures');
  const picture = await fetch(`${base}/api/emojis/${cat}`, { headers: { authorization: 'Bearer ' + ben.token } });
  assert.deepEqual(Buffer.from(await picture.arrayBuffer()), png);

  // A server's emoji, usable by its members anywhere.
  const { group } = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Emoji place' } })).body;
  const g = await (await fetch(`${base}/api/groups/${group.id}/emojis?name=wave`, { method: 'POST', body: png,
    headers: { 'content-type': 'image/png', authorization: 'Bearer ' + ana.token } })).json();
  const wave = g.group.emojis[0].id;
  mine = (await api('GET', '/api/me/custom-emojis', { token: ana.token })).body;
  assert.deepEqual(mine.servers.map(s => [s.name, s.emojis.map(e => e.name)]), [['Emoji place', ['wave']]]);

  // In another server: yours and the first server's work, as <:name:id>; someone else's doesn't.
  const other = (await api('POST', '/api/groups', { token: ben.token, body: { name: 'Elsewhere' } })).body.group;
  await api('POST', '/api/groups/join', { token: ana.token, body: { code: other.inviteCode } });
  const channel = (await api('GET', `/api/groups/${other.id}`, { token: ben.token })).body.group.channels[0].id;
  const said = (await api('POST', `/api/channels/${channel}/messages`, { token: ben.token, body: { text: 'hi' } })).body.message;
  const react = (token, emoji) => api('POST', `/api/messages/${said.id}/react`, { token, body: { emoji } });
  assert.equal((await react(ana.token, `<:whatever:${cat}>`)).body.reacted, `<:cool_cat:${cat}>`);
  assert.equal((await react(ana.token, `<:wave:${wave}>`)).body.reacted, `<:wave:${wave}>`);
  assert.equal((await react(ben.token, `<:cool_cat:${cat}>`)).status, 400, 'not his');
  assert.equal((await react(ben.token, `<:wave:${wave}>`)).status, 400, 'not his server');

  // Ben saves Ana's emoji (a copy), then it's his to use; saving it again says so.
  const saved = (await api('POST', '/api/me/custom-emojis/save', { token: ben.token, body: { id: cat } })).body;
  assert.deepEqual(saved.mine.map(e => e.name), ['cool_cat']);
  assert.equal((await api('POST', '/api/me/custom-emojis/save', { token: ben.token, body: { id: cat } })).status, 400);
  assert.equal((await react(ben.token, `<:cool_cat:${saved.saved.id}>`)).body.reacted, `<:cool_cat:${saved.saved.id}>`);
  // Another emoji of the same name gets a free one.
  const second = (await api('POST', '/api/me/custom-emojis/save', { token: ben.token, body: { id: wave } })).body;
  await api('PATCH', `/api/me/custom-emojis/${second.saved.id}`, { token: ben.token, body: { name: 'cool_cat_x' } });
  assert.equal((await api('PATCH', `/api/me/custom-emojis/${second.saved.id}`, { token: ben.token, body: { name: 'cool_cat' } })).status, 400);
  assert.equal((await api('DELETE', `/api/me/custom-emojis/${cat}`, { token: ben.token })).status, 404, 'only your own');

  // The copy stays when the original goes.
  await api('DELETE', `/api/me/custom-emojis/${cat}`, { token: ana.token });
  assert.equal((await fetch(`${base}/api/emojis/${saved.saved.id}`, { headers: { authorization: 'Bearer ' + ana.token } })).status, 200);
  const left = (await api('DELETE', `/api/me/custom-emojis/${saved.saved.id}`, { token: ben.token })).body;
  assert.deepEqual(left.mine.map(e => e.name), ['cool_cat_x']);
});

test('servers can have their own emojis and an icon', async () => {
  const owner = await signup('emojiowner');
  const member = await signup('emojimember');
  const { group } = (await api('POST', '/api/groups', { token: owner.token, body: { name: 'Emojis' } })).body;
  await api('POST', '/api/groups/join', { token: member.token, body: { code: group.inviteCode } });
  const png = Buffer.from('89504e470d0a1a0a0000000d4948445200000001000000010806000000', 'hex');
  const upload = (token, name, body = png) => fetch(`${base}/api/groups/${group.id}/emojis?name=${encodeURIComponent(name)}`,
    { method: 'POST', body, headers: { 'content-type': 'image/png', authorization: 'Bearer ' + token } });

  let res = await upload(owner.token, 'party parrot');
  assert.equal(res.status, 200);
  let g = (await res.json()).group;
  assert.deepEqual(g.emojis.map(e => e.name), ['party_parrot']);
  const id = g.emojis[0].id;
  assert.equal((await upload(owner.token, 'party_parrot')).status, 400, 'names are unique');
  assert.equal((await upload(owner.token, 'x')).status, 400, 'names are 2 or more');
  assert.equal((await upload(owner.token, 'nope', Buffer.from('nope'))).status, 400, 'only pictures');
  assert.equal((await upload(member.token, 'mine')).status, 403, 'needs Manage server');
  // A GIF can be up to 3 MB; any other picture up to 1 MB.
  const gifOf = size => Buffer.concat([Buffer.from('GIF89a'), Buffer.alloc(size - 6)]);
  assert.equal((await upload(owner.token, 'big_png', Buffer.concat([png, Buffer.alloc(2 * 1024 * 1024)]))).status, 413);
  assert.equal((await upload(owner.token, 'huge_gif', gifOf(3 * 1024 * 1024 + 1))).status, 413);
  res = await upload(owner.token, 'big_gif', gifOf(2.5 * 1024 * 1024));
  assert.equal(res.status, 200);
  const bigGifId = (await res.json()).group.emojis.find(e => e.name === 'big_gif').id;
  assert.equal((await api('DELETE', `/api/emojis/${bigGifId}`, { token: owner.token })).status, 200);

  // Members see it, and can fetch its picture.
  g = (await api('GET', `/api/groups/${group.id}`, { token: member.token })).body.group;
  assert.deepEqual(g.emojis, [{ id, name: 'party_parrot' }]);
  const got = await fetch(`${base}/api/emojis/${id}`, { headers: { authorization: 'Bearer ' + member.token } });
  assert.deepEqual(Buffer.from(await got.arrayBuffer()), png);

  // Reactions with it work in its server only.
  const channel = g.channels[0].id;
  const said = (await api('POST', `/api/channels/${channel}/messages`, { token: member.token, body: { text: 'hi :party_parrot:' } })).body.message;
  assert.equal((await api('POST', `/api/messages/${said.id}/react`, { token: owner.token, body: { emoji: ':party_parrot:' } })).body.reacted, ':party_parrot:');
  assert.equal((await api('POST', `/api/messages/${said.id}/react`, { token: owner.token, body: { emoji: ':unknown:' } })).status, 400);

  // Renaming and deleting.
  g = (await api('PATCH', `/api/emojis/${id}`, { token: owner.token, body: { name: 'parrot' } })).body.group;
  assert.equal(g.emojis[0].name, 'parrot');
  assert.equal((await api('PATCH', `/api/emojis/${id}`, { token: member.token, body: { name: 'x2' } })).status, 403);
  g = (await api('DELETE', `/api/emojis/${id}`, { token: owner.token })).body.group;
  assert.deepEqual(g.emojis, []);

  // The icon shows in the server list.
  res = await fetch(`${base}/api/groups/${group.id}/icon`, { method: 'PUT', body: png,
    headers: { 'content-type': 'image/png', authorization: 'Bearer ' + owner.token } });
  assert.ok((await res.json()).group.icon);
  const list = (await api('GET', '/api/groups', { token: member.token })).body.groups;
  assert.ok(list.find(x => x.id === group.id).icon);
  // ...and on profile cards' mutual servers.
  const card = (await api('GET', `/api/users/${owner.user.id}`, { token: member.token })).body;
  assert.equal(card.mutualServers.find(x => x.id === group.id).icon, list.find(x => x.id === group.id).icon);
  // Opened from the server, the card says when they joined it (not otherwise, nor for a server you're not in).
  assert.equal(card.serverJoinedAt, undefined);
  const inServer = (await api('GET', `/api/users/${owner.user.id}?server=${group.id}`, { token: member.token })).body;
  assert.ok(inServer.serverJoinedAt > 0 && inServer.serverJoinedAt <= Date.now());
  assert.equal((await fetch(`${base}/api/groups/${group.id}/icon`, { headers: { authorization: 'Bearer ' + member.token } })).status, 200);
  // A moving GIF icon can be up to 5 MB (GIF emojis up to 3 MB).
  const bigGif = Buffer.concat([Buffer.from('GIF89a'), Buffer.alloc(3 * 1024 * 1024)]);
  res = await fetch(`${base}/api/groups/${group.id}/icon`, { method: 'PUT', body: bigGif,
    headers: { 'content-type': 'image/gif', authorization: 'Bearer ' + owner.token } });
  assert.equal(res.status, 200);
  res = await fetch(`${base}/api/groups/${group.id}/icon`, { method: 'PUT', body: Buffer.concat([bigGif, Buffer.alloc(3 * 1024 * 1024)]),
    headers: { 'content-type': 'image/gif', authorization: 'Bearer ' + owner.token } });
  assert.equal(res.status, 413);
  g = (await api('DELETE', `/api/groups/${group.id}/icon`, { token: owner.token })).body.group;
  assert.equal(g.icon, undefined);
});
