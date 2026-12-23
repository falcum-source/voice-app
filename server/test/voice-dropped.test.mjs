// A room picked and left again (or swapped for another) before the app was properly in it: the app says so, the
// server takes that device out of the room and everyone with the server open sees it at once, instead of the person
// staying listed in two rooms until the next check.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';

// A LiveKit stand-in that, like the real one, remembers its last answer about a room until told to forget it.
const inRoom = new Map(); // LiveKit room → Set(user ids)
const known = new Map(); // LiveKit room → the ids last answered
const removedDevices = [];
const fakeLiveKit = {
  ready: true,
  url: 'ws://livekit.test',
  status: async () => 'ok',
  joinToken: () => 'token',
  async occupants(rooms) {
    for (const room of rooms) if (!known.has(room)) known.set(room, [...(inRoom.get(room) ?? [])]);
    return new Map(rooms.map(room => [room, known.get(room)]));
  },
  described: () => new Map(),
  forget(room) { known.delete(room); },
  inVoice: async () => ({ people: 0, rooms: 0 }),
  removeAll: async () => {},
  async removeDevice(room, identity, device, before) {
    known.delete(room);
    removedDevices.push({ room, identity, device, before });
    if (device !== 'another-device') inRoom.get(room)?.delete(identity);
  },
  setCanPublish: async () => {},
  removeParticipant: async () => {},
};
const connect = (room, userId) => inRoom.set(room, (inRoom.get(room) ?? new Set()).add(userId));

let server, base;
before(async () => {
  server = createApp({ db: openDatabase(':memory:'), liveKit: fakeLiveKit, attemptsPerMinute: 1000 }).listen(0);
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
const inVoice = async (group, who) => Object.fromEntries((await api('GET', `/api/groups/${group.id}`, { token: who.token })).body.group.rooms
  .map(room => [room.name, room.inVoice.map(p => p.id)]));

test('picking a second voice room while the first is still connecting doesn’t leave you listed in both', async () => {
  const [ana, ben] = [await person('drana'), await person('drben')];
  const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Two rooms' } })).body.group;
  await api('POST', '/api/groups/join', { token: ben.token, body: { code: group.inviteCode } });
  const [first, second] = (await api('POST', `/api/groups/${group.id}/rooms`, { token: ana.token, body: { name: 'Second' } })).body.group.rooms;
  const device = 'device-of-ana-1';

  // Ana's app starts connecting to the first room (LiveKit has her there), and the room list is looked at meanwhile.
  connect('room_' + first.id, ana.id);
  known.clear();
  assert.deepEqual(await inVoice(group, ben), { [first.name]: [ana.id], Second: [] });

  // She picks the second room; the app closes the first connection and says it's in the second.
  inRoom.get('room_' + first.id).delete(ana.id);
  connect('room_' + second.id, ana.id);
  assert.equal((await api('POST', `/api/rooms/${second.id}/joined`, { token: ana.token })).status, 200);
  assert.deepEqual(await inVoice(group, ben), { [first.name]: [], Second: [ana.id] }, 'the first room is asked about again, not remembered');

  // The other order: the first connection only comes up (and is closed) after she's in the second room.
  connect('room_' + first.id, ana.id);
  known.clear();
  const { mark } = (await api('GET', `/api/groups/${group.id}`, { token: ben.token })).body;
  assert.deepEqual(await inVoice(group, ben), { [first.name]: [ana.id], Second: [ana.id] });
  const waiting = api('GET', `/api/groups/${group.id}?mark=${mark}`, { token: ben.token });
  const started = Date.now();
  setTimeout(() => api('POST', `/api/rooms/${first.id}/left`, { token: ana.token, body: { device } }), 200);
  const woke = await waiting;
  assert.ok(Date.now() - started < 3000, 'everyone with the server open hears of it straight away');
  assert.deepEqual(Object.fromEntries(woke.body.group.rooms.map(room => [room.name, room.inVoice.map(p => p.id)])),
    { [first.name]: [], Second: [ana.id] });
  // Only that device, only that room, and only a connection from before the app said so.
  const gone = removedDevices.at(-1);
  assert.equal(removedDevices.length, 1);
  assert.deepEqual([gone.room, gone.identity, gone.device], ['room_' + first.id, ana.id, device]);
  assert.ok(gone.before <= Date.now() && gone.before > started - 1000);

  assert.equal((await api('POST', `/api/rooms/${first.id}/left`, { token: ana.token, body: {} })).status, 400);
  assert.equal((await api('POST', `/api/rooms/${first.id}/left`, { body: { device } })).status, 401);
  const eve = await person('dreve');
  assert.equal((await api('POST', `/api/rooms/${first.id}/left`, { token: eve.token, body: { device } })).status, 404);
});

test('a DM call closed before the app was in it is cleared the same way', async () => {
  const [ana, ben, eve] = [await person('dcana'), await person('dcben'), await person('dceve')];
  await api('POST', '/api/friends', { token: ana.token, body: { username: ben.username } });
  await api('POST', `/api/friends/${ana.id}/accept`, { token: ben.token });
  const { dm } = (await api('POST', '/api/dms', { token: ana.token, body: { userIds: [ben.id] } })).body;
  const device = 'device-of-ana-1';
  connect('call_' + dm.id, ana.id);
  known.clear();
  assert.deepEqual((await api('GET', '/api/dms', { token: ben.token })).body.dms[0].inCall.map(p => p.id), [ana.id]);
  await api('POST', `/api/dms/${dm.id}/call/joined`, { token: ana.token });
  const incoming = async () => (await api('GET', '/api/calls', { token: ben.token })).body.calls;
  assert.equal((await incoming()).length, 1);
  for (const path of ['/api/voice/leave', `/api/dms/${dm.id}/call/left`]) {
    const response = await api('POST', path, { token: ana.token, body: { device: 'another-device' } });
    assert.equal(response.status, 200);
    assert.equal((await incoming()).length, 1, 'opening another device must not cancel the original call');
  }
  const before = removedDevices.length;
  assert.equal((await api('POST', `/api/dms/${dm.id}/call/left`, { token: ana.token, body: { device } })).status, 200);
  assert.deepEqual(await incoming(), [], 'the caller left before the other person answered');
  assert.equal(removedDevices.length, before + 1);
  assert.equal(removedDevices.at(-1).room, 'call_' + dm.id);
  assert.deepEqual((await api('GET', '/api/dms', { token: ben.token })).body.dms[0].inCall, []);
  assert.equal((await api('POST', `/api/dms/${dm.id}/call/left`, { token: ana.token, body: {} })).status, 400);
  assert.equal((await api('POST', `/api/dms/${dm.id}/call/left`, { token: eve.token, body: { device } })).status, 404);
});

for (const [when, seen] of [['before LiveKit lists either', false], ['once LiveKit lists both', true]]) {
  test(`two people calling each other at the same moment are in one call, and neither phone keeps ringing (${when})`, async t => {
    const [ana, ben] = [await person(`bothana${seen}`), await person(`bothben${seen}`)];
    await api('POST', '/api/friends', { token: ana.token, body: { username: ben.username } });
    await api('POST', `/api/friends/${ana.id}/accept`, { token: ben.token });
    const { dm } = (await api('POST', '/api/dms', { token: ana.token, body: { userIds: [ben.id] } })).body;
    // Both have said they joined before LiveKit answers who is in the call.
    let asked = 0, answer;
    const both = new Promise(resolve => { answer = resolve; });
    const looks = t.mock.method(fakeLiveKit, 'occupants', async rooms => {
      if (++asked === 2) answer();
      await both;
      return new Map(rooms.map(room => [room, seen ? [ana.id, ben.id] : []]));
    });
    await Promise.all([ana, ben].map(p => api('POST', `/api/dms/${dm.id}/call/joined`, { token: p.token })));
    looks.mock.restore();
    for (const p of [ana, ben]) {
      assert.deepEqual((await api('GET', '/api/calls', { token: p.token })).body.calls, [], `${p.username}’s phone doesn’t ring for the call they’re in`);
    }
    const lines = async () => (await api('GET', `/api/channels/${dm.channelId}/messages`, { token: ben.token })).body.messages
      .filter(m => m.kind === 'call').map(m => m.text);
    assert.deepEqual(await lines(), ['started a call']);
    // They talked, and hung up.
    connect('call_' + dm.id, ana.id);
    connect('call_' + dm.id, ben.id);
    known.clear();
    for (const p of [ana, ben]) await api('POST', `/api/dms/${dm.id}/call/left`, { token: p.token, body: { device: 'device-of-both' } });
    assert.deepEqual(await lines(), ['started a call that lasted under a minute']);
  });
}
