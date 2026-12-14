// Private voice rooms and categories: only some roles see them (and the channels and rooms in a private category),
// with who is in them; the others can't join, read or write, and lose their place in voice when they lose access.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';

// A LiveKit stand-in: who is in which room, and who was taken out.
const inRoom = new Map(); // LiveKit room → Set(user ids)
const removed = [];
const fakeLiveKit = {
  ready: true,
  url: 'ws://livekit.test',
  status: async () => 'ok',
  joinToken: () => 'token',
  occupants: async rooms => new Map(rooms.map(room => [room, [...(inRoom.get(room) ?? [])]])),
  described: () => new Map(),
  forget() {},
  inVoice: async () => ({ people: 0, rooms: 0 }),
  removeAll: async () => {},
  removeDevice: async () => {},
  setCanPublish: async () => {},
  async removeParticipant(room, identity) { removed.push([room, identity]); inRoom.get(room)?.delete(identity); },
};
const put = (roomId, userId) => inRoom.set('room_' + roomId, (inRoom.get('room_' + roomId) ?? new Set()).add(userId));

let server, base;
before(async () => {
  server = createApp({ db: openDatabase(':memory:'), liveKit: fakeLiveKit, attemptsPerMinute: 1000, messagesPer10s: 1000 }).listen(0);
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
const detail = async (group, who) => (await api('GET', `/api/groups/${group.id}`, { token: who.token })).body.group;

test('server list keeps voice previews and unread badges separate across servers', async () => {
  const viewer = await person('listviewer');
  const other = await person('listother');
  const list = async () => (await api('GET', '/api/groups', { token: viewer.token })).body.groups;
  assert.deepEqual(await list(), []);
  const ids = [];
  for (const [owner, member] of [[viewer, other], [other, viewer]]) {
    const token = owner.token;
    const { body: { group } } = await api('POST', '/api/groups', { token, body: { name: owner.username } });
    ids.push(group.id);
    await api('POST', '/api/groups/join', { token: member.token, body: { code: group.inviteCode } });
    const channel = group.channels[0].id;
    assert.ok((await api('POST', `/api/channels/${channel}/messages`, {
      token: other.token, body: { text: '@listviewer hello' },
    })).status < 300);
    const room = group.rooms[0].id;
    for (const place of [`channels/${channel}`, `rooms/${room}`]) {
      assert.equal((await api('PATCH', `/api/${place}`, { token, body: { viewRoles: [] } })).status, 200);
    }
    put(room, other.id);
    if (owner === viewer) {
      const { body } = await api('POST', `/api/groups/${group.id}/rooms`, { token, body: { name: 'Second' } });
      const second = body.group.rooms.find(r => r.name === 'Second');
      put(second.id, other.id);
      put(second.id, viewer.id);
    }
  }
  const listed = new Map((await list()).map(g => [g.id, g]));
  const own = listed.get(ids[0]), hidden = listed.get(ids[1]);
  assert.equal(own.voice, 3);
  assert.deepEqual(own.voicePeople, [other.username, viewer.username]);
  assert.equal(own.unread, true);
  assert.equal(own.mentions, 1);
  assert.equal(hidden.voice, undefined);
  assert.equal(hidden.voicePeople, undefined);
  assert.equal(hidden.unread, false);
  assert.equal(hidden.mentions, 0);
});

test('private voice rooms and categories', async () => {
  const [ana, ben, cy, mod] = [await person('ppana'), await person('ppben'), await person('ppcy'), await person('ppmod')];
  let group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Private' } })).body.group;
  for (const who of [ben, cy, mod]) await api('POST', '/api/groups/join', { token: who.token, body: { code: group.inviteCode } });
  group = (await api('POST', `/api/groups/${group.id}/roles`, { token: ana.token, body: { name: 'Crew' } })).body.group;
  group = (await api('POST', `/api/groups/${group.id}/roles`, { token: ana.token, body: { name: 'Mods', permissions: ['manage_channels', 'move'] } })).body.group;
  const crew = group.roles.find(r => r.name === 'Crew').id;
  const mods = group.roles.find(r => r.name === 'Mods').id;
  await api('PUT', `/api/groups/${group.id}/members/${ben.id}/roles`, { token: ana.token, body: { roleIds: [crew] } });
  await api('PUT', `/api/groups/${group.id}/members/${mod.id}/roles`, { token: ana.token, body: { roleIds: [mods] } });
  const lobby = group.rooms[0];

  // A private room: only Crew (and Mods, the owner) see it, its people, and can join it.
  group = (await api('POST', `/api/groups/${group.id}/rooms`, { token: ana.token, body: { name: 'Crew room' } })).body.group;
  const room = group.rooms.find(r => r.name === 'Crew room');
  assert.equal((await api('PATCH', `/api/rooms/${room.id}`, { token: ben.token, body: { viewRoles: [] } })).status, 403);
  assert.equal((await api('PATCH', `/api/rooms/${room.id}`, { token: ana.token, body: { viewRoles: [crew, 'nonsense'] } })).status, 200);
  put(room.id, ben.id);
  const forCy = await detail(group, cy);
  assert.deepEqual(forCy.rooms.map(r => r.name), [lobby.name]);
  assert.equal(forCy.rooms[0].viewRoles, undefined);
  assert.equal((await api('POST', `/api/rooms/${room.id}/token`, { token: cy.token, body: {} })).status, 404);
  assert.equal((await api('POST', `/api/rooms/${room.id}/state`, { token: cy.token, body: {} })).status, 404);
  assert.equal((await api('POST', `/api/rooms/${room.id}/token`, { token: ben.token, body: {} })).status, 200);
  const forBen = await detail(group, ben);
  assert.deepEqual(forBen.rooms.find(r => r.id === room.id).inVoice.map(u => u.id), [ben.id]);
  // The server list shows people in voice only to those who can see the room they're in.
  const listed = async who => (await api('GET', '/api/groups', { token: who.token })).body.groups.find(g => g.id === group.id);
  assert.equal((await listed(ben)).voice, 1);
  assert.equal((await listed(ana)).voice, 1);
  assert.equal((await listed(cy)).voice, undefined);
  // With who they are, for the pictures on hover (only for those who can see them).
  assert.deepEqual((await listed(ana)).voicePeople, [ben.username]);
  assert.equal((await listed(cy)).voicePeople, undefined);
  for (const who of [mod, ana]) {
    const seen = (await detail(group, who)).rooms.find(r => r.id === room.id);
    assert.deepEqual(seen.viewRoles, [crew]);
    assert.equal((await detail(group, who)).rooms.find(r => r.id === lobby.id).viewRoles, null);
  }

  // A moderator can move someone into a room they can't see: while they're in it, they see it.
  put(lobby.id, cy.id);
  const move = await api('POST', `/api/groups/${group.id}/members/${cy.id}/move`, { token: mod.token, body: { roomId: room.id } });
  assert.equal(move.status, 200);
  assert.equal((await api('POST', `/api/rooms/${room.id}/token`, { token: cy.token, body: {} })).status, 200);
  assert.equal((await detail(group, cy)).rooms.find(r => r.id === room.id).canJoin, false);
  // Moved back out, it's hidden from them again.
  inRoom.get('room_' + lobby.id).delete(cy.id);
  put(room.id, cy.id);
  assert.equal((await api('POST', `/api/groups/${group.id}/members/${cy.id}/move`, { token: mod.token, body: { roomId: lobby.id } })).status, 200);
  inRoom.get('room_' + room.id).delete(cy.id);
  put(lobby.id, cy.id);
  assert.equal((await detail(group, cy)).rooms.find(r => r.id === room.id), undefined);
  inRoom.get('room_' + lobby.id).delete(cy.id);

  // Taking Ben's role takes him out of the room's voice.
  await api('PUT', `/api/groups/${group.id}/members/${ben.id}/roles`, { token: ana.token, body: { roleIds: [] } });
  assert.deepEqual(removed, [['room_' + room.id, ben.id]]);
  await api('PUT', `/api/groups/${group.id}/members/${ben.id}/roles`, { token: ana.token, body: { roleIds: [crew] } });

  // A private category: its channels and rooms are private too, even ones open to everyone themselves.
  group = (await api('POST', `/api/groups/${group.id}/categories`, { token: ana.token, body: { name: 'Staff' } })).body.group;
  const staff = group.categories.find(c => c.name === 'Staff').id;
  const channel = (await api('POST', `/api/groups/${group.id}/channels`, { token: ana.token, body: { name: 'staff-chat', categoryId: staff } })).body.channel.id;
  group = (await api('POST', `/api/groups/${group.id}/rooms`, { token: ana.token, body: { name: 'Staff room', categoryId: staff } })).body.group;
  const staffRoom = group.rooms.find(r => r.name === 'Staff room').id;
  await api('POST', `/api/channels/${channel}/messages`, { token: ana.token, body: { text: 'staff only' } });
  put(staffRoom, cy.id);
  const made = await api('PATCH', `/api/categories/${staff}`, { token: ana.token, body: { viewRoles: [crew] } });
  assert.equal(made.status, 200);
  assert.equal(made.body.group.categories.find(c => c.id === staff).name, 'Staff'); // the name stays
  assert.deepEqual(made.body.group.categories.find(c => c.id === staff).viewRoles, [crew]);
  assert.deepEqual(removed.at(-1), ['room_' + staffRoom, cy.id]); // Cy was in its room

  const cyNow = await detail(group, cy);
  assert.equal(cyNow.categories.some(c => c.id === staff), false);
  assert.equal(cyNow.channels.some(c => c.id === channel), false);
  assert.equal(cyNow.rooms.some(r => r.id === staffRoom), false);
  assert.equal((await api('GET', `/api/channels/${channel}/messages`, { token: cy.token })).status, 404);
  assert.equal((await api('POST', `/api/channels/${channel}/messages`, { token: cy.token, body: { text: 'hi' } })).status, 404);
  assert.equal((await api('POST', `/api/rooms/${staffRoom}/token`, { token: cy.token, body: {} })).status, 404);

  const benNow = await detail(group, ben);
  assert.equal(benNow.categories.some(c => c.id === staff), true);
  assert.equal(benNow.categories.find(c => c.id === staff).viewRoles, undefined);
  assert.equal(benNow.channels.some(c => c.id === channel), true);
  assert.equal((await api('POST', `/api/rooms/${staffRoom}/token`, { token: ben.token, body: {} })).status, 200);
  // Inside a private category, a channel private to another role is for people with both.
  await api('PATCH', `/api/channels/${channel}`, { token: ana.token, body: { viewRoles: [mods] } });
  assert.equal((await api('GET', `/api/channels/${channel}/messages`, { token: ben.token })).status, 404);
  assert.equal((await api('GET', `/api/channels/${channel}/messages`, { token: mod.token })).status, 200);

  // Open to everyone again (a rename alone leaves it private).
  await api('PATCH', `/api/categories/${staff}`, { token: ana.token, body: { name: 'Team' } });
  assert.equal((await detail(group, cy)).categories.some(c => c.id === staff), false);
  await api('PATCH', `/api/categories/${staff}`, { token: ana.token, body: { viewRoles: null } });
  await api('PATCH', `/api/rooms/${room.id}`, { token: ana.token, body: { viewRoles: null } });
  const open = await detail(group, cy);
  assert.equal(open.categories.find(c => c.id === staff).name, 'Team');
  assert.equal(open.rooms.length, 3);
});

test('who can see a voice room and who can join it are set apart', async () => {
  const [ana, ben, cy, mod] = [await person('pjana'), await person('pjben'), await person('pjcy'), await person('pjmod')];
  let group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Stage' } })).body.group;
  for (const who of [ben, cy, mod]) await api('POST', '/api/groups/join', { token: who.token, body: { code: group.inviteCode } });
  group = (await api('POST', `/api/groups/${group.id}/roles`, { token: ana.token, body: { name: 'Speakers' } })).body.group;
  group = (await api('POST', `/api/groups/${group.id}/roles`, { token: ana.token, body: { name: 'Movers', permissions: ['move'] } })).body.group;
  const speakers = group.roles.find(r => r.name === 'Speakers').id;
  const movers = group.roles.find(r => r.name === 'Movers').id;
  await api('PUT', `/api/groups/${group.id}/members/${ben.id}/roles`, { token: ana.token, body: { roleIds: [speakers] } });
  await api('PUT', `/api/groups/${group.id}/members/${mod.id}/roles`, { token: ana.token, body: { roleIds: [movers] } });
  const lobby = group.rooms[0];
  group = (await api('POST', `/api/groups/${group.id}/rooms`, { token: ana.token, body: { name: 'Stage' } })).body.group;
  const stage = group.rooms.find(r => r.name === 'Stage');

  // Everyone sees it, only Speakers join it.
  assert.equal((await api('PATCH', `/api/rooms/${stage.id}`, { token: ben.token, body: { joinRoles: [] } })).status, 403);
  put(stage.id, cy.id); // Cy got in before (a pass fetched earlier): taken out
  const made = await api('PATCH', `/api/rooms/${stage.id}`, { token: ana.token, body: { joinRoles: [speakers, 'nonsense'] } });
  assert.equal(made.status, 200);
  assert.deepEqual(removed.at(-1), ['room_' + stage.id, cy.id]);
  const mine = made.body.group.rooms.find(r => r.id === stage.id);
  assert.deepEqual(mine.joinRoles, [speakers]);
  assert.equal(mine.viewRoles, null);
  assert.equal(mine.canJoin, undefined);

  const forCy = (await detail(group, cy)).rooms.find(r => r.id === stage.id);
  assert.equal(forCy.canJoin, false);
  assert.equal(forCy.joinRoles, undefined);
  assert.equal((await detail(group, ben)).rooms.find(r => r.id === stage.id).canJoin, undefined);
  assert.equal((await api('POST', `/api/rooms/${stage.id}/token`, { token: cy.token, body: {} })).status, 403);
  assert.equal((await api('POST', `/api/rooms/${stage.id}/token`, { token: ben.token, body: {} })).status, 200);
  assert.equal((await api('POST', `/api/rooms/${stage.id}/token`, { token: ana.token, body: {} })).status, 200);

  // Somebody already in with an old pass is taken out when the app says it joined.
  put(stage.id, cy.id);
  assert.equal((await api('POST', `/api/rooms/${stage.id}/joined`, { token: cy.token, body: {} })).status, 403);
  assert.deepEqual(removed.at(-1), ['room_' + stage.id, cy.id]);

  // Someone with Move members can move anyone in, even a person who can't join it themselves: they get in and stay.
  put(lobby.id, cy.id);
  const move = await api('POST', `/api/groups/${group.id}/members/${cy.id}/move`, { token: mod.token, body: { roomId: stage.id } });
  assert.equal(move.status, 200);
  assert.equal(move.body.moved, true);
  assert.equal((await api('POST', `/api/rooms/${stage.id}/token`, { token: cy.token, body: {} })).status, 200);
  inRoom.get('room_' + lobby.id).delete(cy.id);
  put(stage.id, cy.id);
  const removals = removed.length;
  assert.equal((await api('POST', `/api/rooms/${stage.id}/joined`, { token: cy.token, body: {} })).status, 200);
  await api('PUT', `/api/groups/${group.id}/members/${ben.id}/roles`, { token: ana.token, body: { roleIds: [speakers] } });
  assert.equal(removed.length, removals); // not taken out when roles change
  // Going to another room ends it: they can't come back by themselves.
  assert.equal((await api('POST', `/api/rooms/${lobby.id}/token`, { token: cy.token, body: {} })).status, 200);
  inRoom.get('room_' + stage.id).delete(cy.id);
  assert.equal((await api('POST', `/api/rooms/${stage.id}/token`, { token: cy.token, body: {} })).status, 403);

  // Losing the role takes you out; open to all who see it again lets anyone in.
  put(stage.id, ben.id);
  await api('PUT', `/api/groups/${group.id}/members/${ben.id}/roles`, { token: ana.token, body: { roleIds: [] } });
  assert.deepEqual(removed.at(-1), ['room_' + stage.id, ben.id]);
  await api('PATCH', `/api/rooms/${stage.id}`, { token: ana.token, body: { joinRoles: null } });
  assert.equal((await api('POST', `/api/rooms/${stage.id}/token`, { token: cy.token, body: {} })).status, 200);
});
