// Moving someone between a server's voice rooms (Move members): the permission, the ranks, the room's server, the
// audit log line, the `move` their app picks up from /api/calls, and taking an older app out of the old room.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase, shownName } from '../db.mjs';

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
const put = (roomId, userId) => { for (const set of inRoom.values()) set.delete(userId); inRoom.set('room_' + roomId, (inRoom.get('room_' + roomId) ?? new Set()).add(userId)); };

// Allow the intervening HTTP requests to finish even on a busy CI runner.
const moveGraceMs = 1000;
let server, base;
before(async () => {
  server = createApp({ db: openDatabase(':memory:'), liveKit: fakeLiveKit, attemptsPerMinute: 1000, moveGraceMs }).listen(0);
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
const wait = ms => new Promise(resolve => setTimeout(resolve, ms));

test('moving people between voice rooms', async () => {
  const [ana, ben, cy, dee] = [await person('mvana'), await person('mvben'), await person('mvcy'), await person('mvdee')];
  const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Movers' } })).body.group;
  for (const who of [ben, cy, dee]) await api('POST', '/api/groups/join', { token: who.token, body: { code: group.inviteCode } });
  const rooms = (await api('POST', `/api/groups/${group.id}/rooms`, { token: ana.token, body: { name: 'Lounge' } })).body.group.rooms;
  const [first, second] = rooms;
  const log = (await api('POST', `/api/groups/${group.id}/channels`, { token: ana.token, body: { name: 'log', kind: 'audit' } })).body.channel.id;
  const other = (await api('POST', '/api/groups', { token: dee.token, body: { name: 'Elsewhere' } })).body.group;
  const move = (who, target, roomId) => api('POST', `/api/groups/${group.id}/members/${target.id}/move`, { token: who.token, body: { roomId } });

  // Ben has Move members; Cy has nothing.
  const mover = (await api('POST', `/api/groups/${group.id}/roles`, { token: ana.token, body: { name: 'Mover', color: 1, permissions: ['move'] } })).body.group.roles.at(-1);
  assert.deepEqual(mover.permissions, ['move']);
  await api('PUT', `/api/groups/${group.id}/members/${ben.id}/roles`, { token: ana.token, body: { roleIds: [mover.id] } });

  put(first.id, cy.id);
  assert.equal((await move(cy, dee, second.id)).status, 403); // no permission
  assert.equal((await move(ben, ana, second.id)).status, 403); // the owner is above everyone
  assert.equal((await move(ben, cy, other.rooms[0].id)).status, 404); // another server's room
  assert.equal((await move(ben, dee, second.id)).status, 409); // not in voice
  assert.equal((await move(ben, ben, second.id)).status, 400);

  // A move: Cy's app hears it, joins the new room, and isn't taken out.
  const calls = async who => (await api('GET', '/api/calls', { token: who.token })).body;
  const markBefore = (await calls(cy)).mark;
  assert.deepEqual((await move(ben, cy, second.id)).body, { moved: true });
  const heard = await calls(cy);
  assert.notEqual(heard.mark, markBefore);
  assert.deepEqual([heard.move.groupId, heard.move.from, heard.move.roomId], [group.id, first.id, second.id]);
  assert.equal((await calls(dee)).move, undefined);
  put(second.id, cy.id);
  await wait(moveGraceMs + 150);
  assert.deepEqual(removed, []);
  assert.deepEqual((await move(ben, cy, second.id)).body, { moved: false }); // already there

  // An app from before moves stays where it was: it's taken out of the old room.
  assert.equal((await move(ana, cy, first.id)).status, 200);
  await wait(moveGraceMs + 150);
  assert.deepEqual(removed, [['room_' + second.id, cy.id]]);

  const lines = (await api('GET', `/api/channels/${log}/messages`, { token: ana.token })).body.messages.map(m => `${shownName(m.username)} ${m.text}`);
  assert.deepEqual(lines.filter(l => l.includes('moved')), [`mvben moved mvcy from ${first.name} to Lounge`, 'mvana moved mvcy from Lounge to ' + first.name]);
});

test('someone just moved shows in the new room at once and can be moved again while switching', async () => {
  const [ana, bo] = [await person('mvana2'), await person('mvbo2')];
  const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Switchers' } })).body.group;
  await api('POST', '/api/groups/join', { token: bo.token, body: { code: group.inviteCode } });
  await api('POST', `/api/groups/${group.id}/rooms`, { token: ana.token, body: { name: 'Two' } });
  const rooms = (await api('POST', `/api/groups/${group.id}/rooms`, { token: ana.token, body: { name: 'Three' } })).body.group.rooms;
  const [one, two, three] = rooms;
  const move = roomId => api('POST', `/api/groups/${group.id}/members/${bo.id}/move`, { token: ana.token, body: { roomId } });
  const where = async () => (await api('GET', `/api/groups/${group.id}`, { token: ana.token })).body.group.rooms
    .filter(r => r.inVoice.some(u => u.id === bo.id)).map(r => r.id);
  const calls = async () => (await api('GET', '/api/calls', { token: bo.token })).body;

  put(one.id, bo.id);
  assert.deepEqual((await move(two.id)).body, { moved: true });
  assert.deepEqual(await where(), [two.id]); // still in the old room in LiveKit, shown in the new one

  // Their app left the old room and hasn't joined the new one yet: they can be moved on from there.
  inRoom.get('room_' + one.id).delete(bo.id);
  assert.deepEqual(await where(), [two.id]);
  assert.deepEqual((await move(three.id)).body, { moved: true });
  assert.deepEqual([(await calls()).move.from, (await calls()).move.roomId], [two.id, three.id]);
  assert.deepEqual(await where(), [three.id]);
  assert.deepEqual((await move(three.id)).body, { moved: false });

  // Once in it, LiveKit's word stands; the first move's check takes no one out of their new room.
  put(three.id, bo.id);
  await wait(moveGraceMs + 150);
  assert.deepEqual(await where(), [three.id]);
  assert.ok(!removed.some(([, id]) => id === bo.id));
});
