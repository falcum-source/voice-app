import test from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { createCops } from '../cops.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';
import { rankedTeams } from '../ranked-voice.mjs';

test('ranked check uses the /search player id and server token, never confirms a live roster from history', async () => {
  const calls = [];
  let matches = [{ game_type: 1, result: 1, team: 0 }, { game_type: 1, result: 3, team: 1 }];
  const key = 'cops_' + '0'.repeat(48);
  const cops = createCops({ apiKey: key, fetchImpl: async (url, opts) => {
    assert.equal(opts.headers.authorization, 'Bearer ' + key);
    calls.push(url);
    if (url.includes('/profile?')) return Response.json([{ basic_info: { user_id: 123, name: 'Two Words' } }]);
    return Response.json({ matches });
  } });
  await cops.lookUp('Two Words');
  assert.equal(await cops.rankedCheck('two words'), 'finished');
  assert.equal(calls.length, 2);
  assert.match(calls[1], /\/v2\/matches\/player\?user_id=123$/);
  matches = [{ game_type: 2, result: 1 }];
  assert.equal(await cops.rankedCheck('Two Words'), 'none');
  matches = [{ game_type: 1, team: 0, id: 'm', result: 0 }];
  assert.equal(await cops.rankedCheck('Two Words'), 'unknown');
  assert.equal(await createCops().rankedCheck('Two Words'), 'unavailable');
});

test('same active ranked match AND team, only opted-in users and neither direction of a block', () => {
  const assigned = new Map();
  for (const [id, changes] of Object.entries({
    a: {}, b: {}, c: { team: 1 }, d: { team: 1 }, e: { matchId: 'y' }, f: { matchId: 'y' },
    g: { mode: 'casual' }, h: { active: false }, i: { until: 20 }, j: { team: null },
    k: {}, l: {}, absent: {},
  })) assigned.set(id, { matchId: 'x', team: 0, mode: 'ranked', active: true, until: 30, ...changes });
  const result = rankedTeams('abcdefghijklz', assigned, 20, (a, b) => ['ak', 'lb'].includes(a + b));
  assert.deepEqual(result, [['a', 'b'], ['c', 'd'], ['e', 'f']]);
});

async function setup(t, testSite = true) {
  t.mock.timers.enable({ apis: ['Date'], now: Date.now() });
  const db = openDatabase(':memory:');
  const removed = [];
  const kit = liveKit({ apiKey: 'devkey', apiSecret: 'secret', url: 'ws://127.0.0.1:7880' });
  const signed = [], sign = kit.joinToken;
  kit.joinToken = (room, id, ...args) => {
    signed.push([room, id]);
    return sign(room, id, ...args);
  };
  kit.participants = async () => assert.fail('No participant lookups while waiting');
  kit.removeParticipant = async (room, id) => removed.push([room, id]);
  kit.rooms = async () => [];
  const server = createApp({ db, liveKit: kit, attemptsPerMinute: 1000, accountsFrom: testSite ? 'https://example.invalid' : null,
    mail: { ready: false, trustTestOwners: true }, adminEmails: ['alice@example.com', 'bobby@example.com'],
  }).listen(0, '127.0.0.1');
  await new Promise(resolve => server.once('listening', resolve));
  t.after(() => { server.closeAllConnections(); server.close(); });
  const send = async (path, token, body) => {
    const response = await fetch('http://127.0.0.1:' + server.address().port + '/api/' + path, {
      method: body ? 'POST' : 'GET', body: JSON.stringify(body),
      headers: { 'content-type': 'application/json', ...(token && { authorization: 'Bearer ' + token }) },
    });
    return { status: response.status, data: await response.json() };
  };
  const make = async username => (await send('signup', null, { email: username + '@example.com', username, password: 'password123' })).data;
  const device = 'someDevice123';
  const ask = (user, what, body = {}) => send('cops/voice/' + what, user?.token, { device, standby: true, ...body });
  const poll = (user, { id, room }) => ask(user, 'poll', { id, room });
  return { send, make, ask, poll, removed, signed };
}

test('the simulation is absent outside the test site, even for an owner', async t => {
  const { ask, make, send } = await setup(t, false);
  const a = await make('alice');
  assert.equal((await ask(a, 'test')).status, 404);
  assert.ok(!(await send('features', a.token)).data.features.includes('cops-ranked-voice-test'));
});

test('no media in standby, automatic shared audio, then no media between rounds', async t => {
  const { make, ask, poll, removed, send, signed } = await setup(t);
  const a = await make('alice'), b = await make('bobby'), other = await make('other');
  assert.equal((await ask(null, 'test')).status, 401);
  assert.equal((await ask(other, 'test')).status, 403);
  assert.equal((await send('cops/voice/check?name=Alice', other.token)).status, 403);
  assert.equal((await send('cops/voice/check?name=Alice', a.token)).data.status, 'unavailable');
  const sa = (await ask(a, 'test')).data;
  const sb = (await ask(b, 'test', { room: sa.room, id: sa.id })).data;
  assert.deepEqual(sa, { id: sa.id, room: '' });
  assert.deepEqual(sb, { id: sb.id, room: '' });
  assert.notEqual(sa.id, sb.id);
  assert.equal((await ask(a, 'test')).status, 409);
  assert.equal((await poll(b, sa)).status, 410);
  assert.equal((await ask(a, 'poll', { id: sa.id, device: 'otherdev' })).status, 410);
  assert.equal((await poll(a, sa)).data.token, undefined);

  t.mock.timers.tick(12_000);
  assert.equal((await poll(a, sa)).data.room, sa.room); // b hasn't joined voice yet
  assert.deepEqual(signed, []);
  await poll(b, sb);
  t.mock.timers.tick(6000);
  await poll(a, sa);
  await poll(b, sb);
  t.mock.timers.tick(4000);
  const ra = (await poll(a, sa)).data, rb = (await poll(b, sb)).data;
  assert.equal(ra.room, rb.room);
  assert.notEqual(ra.room, sa.room);
  for (const [pass, user] of [[ra, a], [rb, b]]) {
    const claims = JSON.parse(Buffer.from(pass.token.split('.')[1], 'base64url'));
    assert.equal(claims.sub, user.user.id);
    assert.equal(claims.video.room, ra.room);
    assert.deepEqual(claims.video.canPublishSources, ['microphone']);
    assert.ok(claims.exp <= Date.now() / 1000 + 30);
  }
  for (let i = 0; i < 3; i++) {
    t.mock.timers.tick(30_000);
    const back = (await poll(a, ra)).data;
    assert.equal(back.room, i < 2 ? ra.room : sa.room);
    assert.equal((await poll(b, rb)).data.room, i < 2 ? rb.room : sb.room);
  }
  await ask(a, 'leave', { id: sa.id });
  assert.equal((await poll(a, sa)).status, 410);
  assert.equal(signed.length, 2);
  t.mock.timers.tick(56_000);
  assert.equal((await poll(b, sb)).status, 410);
  assert.deepEqual(removed, []);
});

test('a block before connection keeps participants apart, leaving cancels a pending assignment', async t => {
  const { make, ask, poll, send } = await setup(t);
  const a = await make('alice'), b = await make('bobby');
  const sa = (await ask(a, 'test')).data, sb = (await ask(b, 'test')).data;
  await poll(a, sa);
  await poll(b, sb);
  assert.equal((await send('blocks/' + b.user.id, a.token, {})).status, 200);
  t.mock.timers.tick(8000);
  await poll(a, sa);
  await poll(b, sb);
  t.mock.timers.tick(7000);
  assert.equal((await poll(a, sa)).data.room, sa.room);
  assert.equal((await poll(b, sb)).data.room, sb.room);
  await ask(b, 'leave', { id: sb.id });
  assert.equal((await poll(b, sb)).status, 410);
  await ask(a, 'leave', { id: sa.id });
});

test('a late poll cannot move a replacement session or keep an abandoned call in the queue', async t => {
  const { make, ask, poll } = await setup(t);
  const a = await make('alice'), b = await make('bobby');
  const old = (await ask(a, 'test')).data;
  await poll(a, old);
  await ask(a, 'leave', { id: old.id });
  const next = (await ask(a, 'test')).data;
  assert.notEqual(old.id, next.id);
  await ask(a, 'leave', { id: old.id });
  assert.equal((await poll(a, old)).status, 410);
  const other = (await ask(b, 'test')).data;
  await poll(b, other);
  await poll(a, next);
  for (let i = 0; i < 12; i++) {
    t.mock.timers.tick(5000);
    assert.equal((await poll(a, next)).data.room, next.room);
  }
  assert.equal((await poll(b, other)).status, 410);
  await ask(a, 'leave', { id: next.id });
});

for (const reason of ['leave', 'empty']) {
  test('a held request wakes when the last peer leaves via ' + reason, async t => {
    const { ask, make, poll, signed } = await setup(t);
    const a = await make('alice'), b = await make('bobby');
    assert.equal((await ask(a, 'test', { standby: false })).status, 409);
    const sa = (await ask(a, 'test')).data, sb = (await ask(b, 'test')).data;
    await poll(a, sa);
    await poll(b, sb);
    t.mock.timers.tick(6000);
    await poll(b, sb);
    t.mock.timers.tick(4000);
    const team = (await poll(a, sa)).data;
    assert.ok(team.token);
    let answered = false;
    const pending = ask(a, 'poll', { id: sa.id, room: team.room, wait: true }).then(r => {
      answered = true;
      return r;
    });
    const peer = (await poll(b, sb)).data;
    assert.equal(peer.room, team.room);
    assert.equal(answered, false);
    if (reason === 'leave') await ask(b, 'leave', { id: sb.id });
    else assert.equal((await ask(b, 'poll', { id: sb.id, room: peer.room, empty: true })).data.room, '');
    assert.deepEqual((await pending).data, { id: sa.id, room: '' });
    t.mock.timers.tick(15_000);
    assert.equal((await poll(a, sa)).data.room, '');
    assert.equal(signed.length, 2);
    await ask(a, 'leave', { id: sa.id });
    await ask(b, 'leave', { id: sb.id });
  });
}
