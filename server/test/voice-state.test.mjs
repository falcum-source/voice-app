// How someone in a voice room shows to people who aren't in it (livekit.mjs voiceState), from LiveKit's
// ListParticipants answers (enums as names or numbers) and what their app told the server.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit, voiceState } from '../livekit.mjs';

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

test('only the server’s members can say how they are in its voice rooms', async () => {
  const [ana, eve] = [await person('ana'), await person('eve')];
  const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Squad' } })).body.group;
  const room = (await api('GET', `/api/groups/${group.id}`, { token: ana.token })).body.group.rooms[0];
  assert.equal((await api('POST', `/api/rooms/${room.id}/state`, { token: ana.token, body: { micOff: true, deafened: false } })).status, 200);
  assert.ok([403, 404].includes((await api('POST', `/api/rooms/${room.id}/state`, { token: eve.token, body: { micOff: true } })).status));
  assert.equal((await api('POST', '/api/rooms/nope/state', { token: ana.token, body: {} })).status, 404);
  assert.equal((await api('POST', `/api/rooms/${room.id}/state`, { body: {} })).status, 401);
});

const mic = (muted = false, source = 'MICROPHONE') => ({ type: 'AUDIO', source, muted });
const screen = (source = 'SCREEN_SHARE') => ({ type: 'VIDEO', source });

test('older apps: the microphone track says whether they can be heard', () => {
  assert.deepEqual(voiceState({ tracks: [mic()] }), { muted: false, deafened: false, sharing: false });
  assert.deepEqual(voiceState({ tracks: [mic(true)] }), { muted: true, deafened: false, sharing: false });
  assert.deepEqual(voiceState({ tracks: [] }), { muted: true, deafened: false, sharing: false });
  assert.deepEqual(voiceState({ tracks: [mic(false, 2), screen(3)] }), { muted: false, deafened: false, sharing: true });
});

test('what the app said wins: push to talk between presses is not muted, deafened is muted too', () => {
  assert.equal(voiceState({ tracks: [mic(true)] }, { micOff: false, deafened: false }).muted, false);
  assert.equal(voiceState({ tracks: [mic()] }, { micOff: true, deafened: false }).muted, true);
  assert.deepEqual(voiceState({ tracks: [] }, { micOff: false, deafened: true }), { muted: true, deafened: true, sharing: false });
});

test('sharing a screen, a moderator’s mute, and LiveKit not answering', () => {
  assert.equal(voiceState({ tracks: [mic(), screen()] }).sharing, true);
  assert.equal(voiceState({ tracks: [mic()], permission: { canPublish: false } }, { micOff: false }).muted, true);
  assert.deepEqual(voiceState(undefined), {});
});

test('a camera is not a shared screen', () => {
  const camera = (source = 'CAMERA') => ({ type: 'VIDEO', source });
  assert.equal(voiceState({ tracks: [mic(), camera()] }).sharing, false);
  assert.equal(voiceState({ tracks: [mic(false, 2), camera(1)] }).sharing, false);
  assert.equal(voiceState({ tracks: [mic(), camera(), screen()] }).sharing, true);
});

test('join tokens let people publish their camera, and a moderator’s mute takes it away with the rest', () => {
  const lk = liveKit({ url: 'wss://lk.example.com', apiKey: 'key', apiSecret: 'secret' });
  const grants = token => JSON.parse(Buffer.from(token.split('.')[1], 'base64url').toString()).video;
  const open = grants(lk.joinToken('room-1', 'u1', 'ana', 'dev-1'));
  assert.equal(open.canPublish, true);
  assert.equal(open.canPublishSources, undefined); // no list: microphone, camera and screen share all allowed
  const muted = grants(lk.joinToken('room-1', 'u1', 'ana', 'dev-1', { canPublish: false }));
  assert.equal(muted.canPublish, false);
  assert.equal(muted.canSubscribe, true);
});
