// LiveKit tells the server the moment someone joins or leaves a room (its `webhook` setting): everyone who sees the
// room hears of it at once, whether or not any app says so, each change is told once however many things report it,
// and LiveKit is asked no more than needed.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createHash, createHmac } from 'node:crypto';
import { createServer } from 'node:http';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit, readWebhook } from '../livekit.mjs';

const keys = { apiKey: 'APItestkey', apiSecret: 'a-secret-for-the-tests' };
const b64 = value => Buffer.from(JSON.stringify(value)).toString('base64url');
// A webhook as LiveKit signs it: a token holding the SHA-256 of the body.
function signed(event, { secret = keys.apiSecret, now = Date.now(), alg = 'HS256' } = {}) {
  const body = Buffer.from(JSON.stringify(event));
  const seconds = Math.floor(now / 1000);
  const unsigned = b64({ alg, typ: 'JWT' }) + '.' + b64({ iss: keys.apiKey, nbf: seconds, exp: seconds + 300,
    sha256: createHash('sha256').update(body).digest('base64') });
  return { body, authorization: unsigned + '.' + createHmac('sha256', secret).update(unsigned).digest('base64url') };
}

// A LiveKit stand-in: who is in which room, and what it was asked.
const inRoom = new Map(); // room → [participants]
const asked = [];
let delay = 0;
const fake = createServer((req, res) => {
  let body = '';
  req.on('data', d => { body += d; });
  req.on('end', () => {
    const method = req.url.split('/').pop();
    const said = JSON.parse(body || '{}');
    asked.push(method + (said.room ? ' ' + said.room : ''));
    const running = [...inRoom].filter(([, people]) => people.length).map(([name]) => name);
    const reply = method === 'ListRooms' ? { rooms: running.filter(name => !said.names || said.names.includes(name)).map(name => ({ name })) }
      : method === 'ListParticipants' ? { participants: inRoom.get(said.room) ?? [] } : {};
    setTimeout(() => res.writeHead(200, { 'content-type': 'application/json' }).end(JSON.stringify(reply)), delay);
  });
});
const put = (room, ...ids) => inRoom.set(room, ids.map(identity => ({ identity, tracks: [] })));

let server, base, lk, lkUrl;
before(async () => {
  await new Promise(resolve => fake.listen(0, '127.0.0.1', resolve));
  lkUrl = `ws://127.0.0.1:${fake.address().port}`;
  lk = liveKit({ url: lkUrl, ...keys });
  server = createApp({ db: openDatabase(':memory:'), liveKit: lk, attemptsPerMinute: 1000 }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  base = `http://127.0.0.1:${server.address().port}`;
});
after(() => { server.closeAllConnections(); server.close(); fake.closeAllConnections(); fake.close(); });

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
const push = (event, how) => {
  const { body, authorization } = signed(event, how);
  return fetch(base + '/api/livekit/webhook', { method: 'POST', headers: { 'content-type': 'application/webhook+json', authorization }, body });
};
const shown = group => Object.fromEntries(group.rooms.map(room => [room.name, room.inVoice.map(p => p.id)]));
const wait = ms => new Promise(resolve => setTimeout(resolve, ms));

test('a webhook is only taken from LiveKit: its token is signed with our secret and holds the body’s hash', () => {
  const event = { event: 'participant_joined', room: { name: 'room_x' }, participant: { identity: 'u1' } };
  const good = signed(event);
  assert.deepEqual(readWebhook(keys, good.authorization, good.body), event);
  assert.deepEqual(readWebhook(keys, 'Bearer ' + good.authorization, good.body), event);
  assert.equal(readWebhook(keys, signed(event, { secret: 'someone-elses' }).authorization, good.body), null);
  assert.equal(readWebhook(keys, good.authorization, Buffer.from(JSON.stringify({ ...event, room: { name: 'room_y' } }))), null, 'another body');
  assert.equal(readWebhook(keys, signed(event, { now: Date.now() - 3600e3 }).authorization, good.body), null, 'an old one sent again');
  assert.equal(readWebhook(keys, signed(event, { alg: 'none' }).authorization, good.body), null);
  assert.equal(readWebhook({ ...keys, apiKey: 'APIother' }, good.authorization, good.body), null);
  for (const bad of [undefined, '', 'a.b', 'a.b.c', 'a.b.c.d']) assert.equal(readWebhook(keys, bad, good.body), null);
  assert.equal(readWebhook(keys, good.authorization, good.body.toString()), null, 'the body as sent, not text read from it');
});

test('everyone with a server open hears at once when LiveKit says someone joined or left, and only once', async () => {
  const [ana, ben] = [await person('psana'), await person('psben')];
  const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Pushed' } })).body.group;
  await api('POST', '/api/groups/join', { token: ben.token, body: { code: group.inviteCode } });
  const room = group.rooms[0];
  const name = 'room_' + room.id;
  let { mark } = (await api('GET', `/api/groups/${group.id}`, { token: ben.token })).body;

  // Ana's app connects. Nothing but LiveKit says so, and Ben sees her straight away.
  let waiting = api('GET', `/api/groups/${group.id}?mark=${mark}`, { token: ben.token });
  let started = Date.now();
  await wait(150);
  put(name, ana.id);
  assert.equal((await push({ event: 'participant_joined', room: { name }, participant: { identity: ana.id } })).status, 200);
  let woke = (await waiting).body;
  assert.ok(Date.now() - started < 3000, 'told at once, not at the next look');
  assert.deepEqual(shown(woke.group), { [room.name]: [ana.id] });
  mark = woke.mark;

  // Her app then says "joined" too: nothing new to show, so nobody is told again, and LiveKit isn't asked again.
  asked.length = 0;
  assert.equal((await api('POST', `/api/rooms/${room.id}/joined`, { token: ana.token })).status, 200);
  assert.equal((await api('GET', `/api/groups/${group.id}`, { token: ben.token })).body.mark, mark, 'one join, one update');
  assert.deepEqual(asked, [], 'what LiveKit said a moment ago is still known');
  // Her microphone comes on (until her app says so, she showed as muted): that's told, once, whoever reports it.
  assert.equal(woke.group.rooms[0].inVoice[0].muted, true);
  assert.equal((await api('POST', `/api/rooms/${room.id}/joined`, { token: ana.token, body: { micOff: false, deafened: false } })).status, 200);
  const unmuted = (await api('GET', `/api/groups/${group.id}`, { token: ben.token })).body;
  assert.notEqual(unmuted.mark, mark);
  assert.equal(unmuted.group.rooms[0].inVoice[0].muted, false);
  mark = unmuted.mark;
  inRoom.get(name)[0].tracks = [{ type: 'AUDIO', source: 'MICROPHONE' }];
  await push({ event: 'track_published', room: { name }, participant: { identity: ana.id } });
  await wait(200);
  await api('POST', `/api/rooms/${room.id}/joined`, { token: ana.token });
  await api('POST', `/api/rooms/${room.id}/state`, { token: ana.token, body: { micOff: false, deafened: false } });
  assert.equal((await api('GET', `/api/groups/${group.id}`, { token: ben.token })).body.mark, mark);
  // Muting does show.
  await api('POST', `/api/rooms/${room.id}/state`, { token: ana.token, body: { micOff: true, deafened: false } });
  const muted = (await api('GET', `/api/groups/${group.id}`, { token: ben.token })).body;
  assert.notEqual(muted.mark, mark);
  assert.equal(muted.group.rooms[0].inVoice[0].muted, true);
  mark = muted.mark;

  // Her app crashes: no "left" from it, but LiveKit says she's gone.
  waiting = api('GET', `/api/groups/${group.id}?mark=${mark}`, { token: ben.token });
  started = Date.now();
  await wait(150);
  put(name);
  await push({ event: 'participant_left', room: { name }, participant: { identity: ana.id } });
  woke = (await waiting).body;
  assert.ok(Date.now() - started < 3000);
  assert.deepEqual(shown(woke.group), { [room.name]: [] });

  // Not LiveKit's, or about a room that isn't this site's (the test and live sites share the voice server).
  mark = woke.mark;
  assert.equal((await push({ event: 'participant_joined', room: { name } }, { secret: 'not-ours' })).status, 401);
  assert.equal((await fetch(base + '/api/livekit/webhook', { method: 'POST', body: '{}' })).status, 401);
  assert.equal((await push({ event: 'participant_joined', room: { name: 'room_of-the-other-site' } })).status, 200);
  assert.equal((await push({ event: 'egress_started', egressInfo: {} })).status, 200);
  await wait(100);
  assert.equal((await api('GET', `/api/groups/${group.id}`, { token: ben.token })).body.mark, mark);
});

test('a DM call: the other person’s list hears at once who is in it', async () => {
  const [ana, ben] = [await person('pcana'), await person('pcben')];
  await api('POST', '/api/friends', { token: ana.token, body: { username: ben.username } });
  await api('POST', `/api/friends/${ana.id}/accept`, { token: ben.token });
  const { dm } = (await api('POST', '/api/dms', { token: ana.token, body: { userIds: [ben.id] } })).body;
  const first = (await api('GET', '/api/calls', { token: ben.token })).body;
  const waiting = api('GET', `/api/calls?mark=${first.mark}`, { token: ben.token });
  await wait(150);
  put('call_' + dm.id, ana.id);
  await push({ event: 'participant_joined', room: { name: 'call_' + dm.id }, participant: { identity: ana.id } });
  assert.notEqual((await waiting).body.dms, first.dms);
  assert.deepEqual((await api('GET', '/api/dms', { token: ben.token })).body.dms[0].inCall.map(p => p.id), [ana.id]);
  put('call_' + dm.id);
  await push({ event: 'participant_left', room: { name: 'call_' + dm.id }, participant: { identity: ana.id } });
  await wait(200);
  assert.deepEqual((await api('GET', '/api/dms', { token: ben.token })).body.dms[0].inCall, []);
});

test('an app opening asks LiveKit about the running rooms only, not each of your rooms', async () => {
  const ana = await person('prana');
  const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Many rooms' } })).body.group;
  for (const n of [1, 2, 3, 4]) await api('POST', `/api/groups/${group.id}/rooms`, { token: ana.token, body: { name: 'Room ' + n } });
  const rooms = (await api('GET', `/api/groups/${group.id}`, { token: ana.token })).body.group.rooms;
  put('room_' + rooms[2].id, 'someone-else');
  asked.length = 0;
  assert.equal((await api('POST', '/api/voice/leave', { token: ana.token, body: { device: 'device-of-ana-1' } })).status, 200);
  assert.deepEqual([...new Set(asked.filter(a => a.startsWith('ListParticipants')))], ['ListParticipants room_' + rooms[2].id]);
  put('room_' + rooms[2].id);
});

test('many asking at the same moment make one question to LiveKit, and a room forgotten meanwhile is asked again', async () => {
  const fresh = liveKit({ url: lkUrl, ...keys });
  put('room_herd', 'u1');
  asked.length = 0;
  delay = 100;
  try {
    const answers = await Promise.all(Array.from({ length: 40 }, () => fresh.occupants(['room_herd', 'room_quiet'])));
    assert.ok(answers.every(found => found.get('room_herd').join() === 'u1' && found.get('room_quiet').length === 0));
    assert.deepEqual(asked, ['ListRooms', 'ListParticipants room_herd']);

    // Someone leaves while an ask is under way, and the room is forgotten for it: the answer is from after that.
    await wait(2100);
    const asking = fresh.occupants(['room_herd']);
    await wait(30);
    put('room_herd');
    fresh.forget('room_herd');
    assert.deepEqual((await asking).get('room_herd'), []);
  } finally {
    delay = 0;
    inRoom.delete('room_herd');
  }
});

test('a look that finds voice changed without anyone having been told tells the others', async () => {
  // A server LiveKit doesn't send webhooks to: what it knows is two seconds old at most.
  const plain = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({ url: lkUrl, ...keys }), attemptsPerMinute: 1000 }).listen(0);
  await new Promise(resolve => plain.once('listening', resolve));
  const was = base;
  base = `http://127.0.0.1:${plain.address().port}`;
  try {
    const [ana, ben] = [await person('plana'), await person('plben')];
    const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Plain' } })).body.group;
    await api('POST', '/api/groups/join', { token: ben.token, body: { code: group.inviteCode } });
    const room = group.rooms[0];
    put('room_' + room.id, ana.id);
    await api('POST', `/api/rooms/${room.id}/joined`, { token: ana.token });
    const { mark, group: seen } = (await api('GET', `/api/groups/${group.id}`, { token: ben.token })).body;
    assert.deepEqual(shown(seen), { [room.name]: [ana.id] });
    // Ana's app is gone without a word. Ben's app is waiting; Ana's other look (its check every 25 seconds) finds out.
    put('room_' + room.id);
    await wait(2100);
    const waiting = api('GET', `/api/groups/${group.id}?mark=${mark}`, { token: ben.token });
    const started = Date.now();
    await wait(150);
    const looked = (await api('GET', `/api/groups/${group.id}`, { token: ana.token })).body;
    assert.deepEqual(shown(looked.group), { [room.name]: [] });
    const woke = (await waiting).body;
    assert.ok(Date.now() - started < 3000, 'Ben is told when anyone finds out, not at his own next look');
    assert.deepEqual(shown(woke.group), { [room.name]: [] });
    assert.equal(looked.mark, woke.mark, 'and the one who found out isn’t sent to look again');
  } finally {
    base = was;
    plain.closeAllConnections();
    plain.close();
  }
});

test('someone sharing their screen who leaves the call isn’t shown live any more, even if their app said nothing', async () => {
  const [ana, ben] = [await person('liveana'), await person('liveben')];
  const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Live left' } })).body.group;
  await api('POST', '/api/groups/join', { token: ben.token, body: { code: group.inviteCode } });
  const room = group.rooms.find(r => r.kind !== 'text') ?? group.rooms[0];
  put('room_' + room.id, ana.id);
  assert.equal((await api('PUT', '/api/me/streaming', { token: ana.token, body: { room: room.id } })).status, 200);
  const card = async () => (await api('GET', `/api/users/${ana.id}`, { token: ben.token })).body.user.streaming;
  assert.ok(await card());
  // Someone else leaving changes nothing for her.
  await push({ event: 'participant_left', room: { name: 'room_' + room.id }, participant: { identity: ben.id } });
  await wait(150);
  assert.ok(await card());
  // She leaves (her app crashed and said nothing).
  put('room_' + room.id);
  await push({ event: 'participant_left', room: { name: 'room_' + room.id }, participant: { identity: ana.id } });
  await wait(150);
  assert.equal(await card(), undefined);
});
