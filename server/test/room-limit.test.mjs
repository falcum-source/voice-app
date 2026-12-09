// A voice room's people limit: who may set it, how it's shown, no pass for a full room (except for those who can move
// people, and someone just moved in), and someone who got in past it with a pass fetched earlier taken out again.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';

// A LiveKit stand-in: who is in which room (in the order they came in), and who was taken out.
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

let server, base;
before(async () => {
  server = createApp({ db: openDatabase(':memory:'), liveKit: fakeLiveKit, attemptsPerMinute: 1000, moveGraceMs: 150 }).listen(0);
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

test('a voice room’s people limit', async () => {
  const [ana, ben, cy, dee, eve] = [await person('rlana'), await person('rlben'), await person('rlcy'), await person('rldee'), await person('rleve')];
  const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Limits' } })).body.group;
  for (const who of [ben, cy, dee, eve]) await api('POST', '/api/groups/join', { token: who.token, body: { code: group.inviteCode } });
  const rooms = (await api('POST', `/api/groups/${group.id}/rooms`, { token: ana.token, body: { name: 'Duo' } })).body.group.rooms;
  const [first, duo] = rooms;
  const log = (await api('POST', `/api/groups/${group.id}/channels`, { token: ana.token, body: { name: 'log', kind: 'audit' } })).body.channel.id;
  const setLimit = (who, userLimit) => api('PATCH', `/api/rooms/${duo.id}`, { token: who.token, body: { userLimit } });
  const token = who => api('POST', `/api/rooms/${duo.id}/token`, { token: who.token, body: {} });
  const joined = who => api('POST', `/api/rooms/${duo.id}/joined`, { token: who.token });
  const shown = async () => (await api('GET', `/api/groups/${group.id}`, { token: ben.token })).body.group.rooms.find(r => r.id === duo.id);

  // No limit: nothing extra in the room's details (apps from before see what they always did).
  assert.equal((await shown()).userLimit, undefined);
  assert.equal((await setLimit(ben, 2)).status, 403); // can't manage channels
  for (const bad of [-1, 1.5, 100, 'two']) assert.equal((await setLimit(ana, bad)).status, 400);
  assert.equal((await setLimit(ana, 2)).status, 200);
  assert.equal((await shown()).userLimit, 2);
  assert.equal((await shown()).name, 'Duo'); // the name stays as it was

  // Two in: the third gets no pass, with a clear message; someone already in (coming back) still does.
  put(duo.id, ben.id);
  assert.equal((await token(cy)).status, 200);
  put(duo.id, cy.id);
  const refused = await token(dee);
  assert.equal(refused.status, 409);
  assert.match(refused.body.error, /Duo is full \(2\/2\)/);
  assert.equal((await token(cy)).status, 200);
  // The owner (and anyone who can move people) goes in anyway.
  assert.equal((await token(ana)).status, 200);

  // Dee got a pass earlier (apps fetch them ahead) and comes in past the limit: taken out again. Ben and Cy stay.
  put(duo.id, dee.id);
  assert.equal((await joined(dee)).status, 409);
  assert.deepEqual(removed, [['room_' + duo.id, dee.id]]);
  assert.deepEqual([...inRoom.get('room_' + duo.id)], [ben.id, cy.id]);
  assert.equal((await joined(cy)).status, 200); // within the limit

  // Moved in by a moderator: allowed past the limit.
  put(first.id, eve.id);
  assert.equal((await api('POST', `/api/groups/${group.id}/members/${eve.id}/move`, { token: ana.token, body: { roomId: duo.id } })).status, 200);
  assert.equal((await token(eve)).status, 200);
  put(duo.id, eve.id);
  assert.equal((await joined(eve)).status, 200);
  assert.equal(removed.length, 1);

  // No limit again: anyone can come in.
  assert.equal((await setLimit(ana, 0)).status, 200);
  assert.equal((await shown()).userLimit, undefined);
  assert.equal((await token(dee)).status, 200);

  const lines = (await api('GET', `/api/channels/${log}/messages`, { token: ana.token })).body.messages.map(m => m.text);
  assert.ok(lines.includes('set the people limit of Duo to 2'));
  assert.ok(lines.includes('removed the people limit of Duo'));
});
