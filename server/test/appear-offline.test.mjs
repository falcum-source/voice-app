// Someone who chose to appear offline: nothing they do (songs, games, streams, their app coming and going) reaches the
// others, not even as "something changed": their apps would load everything again to find it all the same.
import { test, before, after, beforeEach, afterEach, mock } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

let server, base, group, dm, viewer, shy;
beforeEach(() => mock.timers.setTime(Date.now() + 1000));
before(async () => {
  mock.timers.enable({ apis: ['Date', 'setInterval'], now: Date.UTC(2026, 11, 1, 12) });
  server = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), attemptsPerMinute: 1000 }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  base = `http://127.0.0.1:${server.address().port}`;
  [viewer, shy] = [await person('viewer'), await person('shy')];
  ({ group } = await ask('POST', '/api/groups', viewer, { name: 'Squad' }));
  await ask('POST', '/api/groups/join', shy, { code: group.inviteCode });
  await ask('POST', '/api/friends', viewer, { username: shy.username });
  await ask('POST', '/api/friends', shy, { username: viewer.username });
  dm = (await ask('POST', '/api/dms', shy, { userIds: [viewer.id] })).dm;
});
after(() => { mock.timers.reset(); server.closeAllConnections(); server.close(); });
afterEach(() => ask('PUT', '/api/me/status', shy, { status: 'online' }));

async function ask(method, path, who, body) {
  const response = await fetch(base + path, {
    method, headers: { 'content-type': 'application/json', ...(who && { authorization: 'Bearer ' + who.token }) },
    ...(body && { body: JSON.stringify(body) }),
  });
  const answer = await response.json();
  assert.equal(response.status, 200, `${path} ${JSON.stringify(answer)}`);
  return answer;
}
async function person(username) {
  const { token, user } = await ask('POST', '/api/signup', null, { email: `${username}@example.com`, username, password: 'password123' });
  return { token, id: user.id, username: user.username };
}
// What the viewer's app waits on: the server they share, and their own lists of DMs and friends.
const marks = async () => JSON.stringify((await ask('GET', `/api/live?w=${encodeURIComponent(JSON.stringify({ calls: '', [`group:${group.id}`]: '' }))}`, viewer)).marks);
const seen = async () => (await ask('GET', `/api/groups/${group.id}`, viewer)).group.members.find(m => m.id === shy.id);

const song = title => ask('PUT', '/api/me/listening', shy, title ? { window: `The Band - ${title}` } : {});
const game = name => ask('PUT', '/api/me/activity', shy, name ? { name } : { name: null });
const stream = on => ask('PUT', '/api/me/streaming', shy, on ? { call: dm.id } : {});
// Time passes with the viewer's app there all along, and the other one's too, or not.
async function pass(seconds, ...there) {
  for (let s = 0; s < seconds; s += 15) {
    mock.timers.tick(15e3);
    for (const who of [viewer, ...there]) await ask('GET', '/api/me', who);
  }
}
const steps = {
  'a song starts': () => song('One'),
  'another one': () => song('Two'),
  'a game starts': () => game('Celeste'),
  'they share their screen': () => stream(true),
  'the game stops': () => game(null),
  'they stop sharing': () => stream(false),
  'the music stops': () => song(null),
  'another song': () => song('Three'),
  'the app stopped saying it': () => pass(200, shy),
  'they share again': () => stream(true),
  'and the app stopped saying that': () => pass(6 * 60, shy),
  'a last song': () => song('Four'),
  'they hide what they listen to': () => ask('PUT', '/api/me/spotify', shy, { show: false }),
  'and show it again, with a song': async () => { await ask('PUT', '/api/me/spotify', shy, { show: true }); await song('Five'); },
  'their app closes': () => pass(90),
  'and comes back': () => ask('GET', '/api/me', shy),
};

test('someone online: the others are told each time', async () => {
  for (const [what, step] of Object.entries(steps)) {
    const was = await marks();
    await step();
    assert.notEqual(await marks(), was, what);
  }
});

test('someone who appears offline: the others are never told', async () => {
  await ask('PUT', '/api/me/status', shy, { status: 'offline' });
  const was = await marks(), shown = await seen();
  assert.equal(shown.status, 'offline');
  for (const [what, step] of Object.entries(steps)) {
    await step();
    assert.equal(await marks(), was, what);
    assert.deepEqual(await seen(), shown, what);
  }
});

test('from the moment they show again, what they’re doing shows too', async () => {
  await ask('PUT', '/api/me/status', shy, { status: 'offline' });
  await song('One');
  await game('Celeste');
  const was = await marks();
  await ask('PUT', '/api/me/status', shy, { status: 'online' });
  assert.notEqual(await marks(), was);
  const now = await seen();
  assert.deepEqual([now.status, now.listening?.title, now.activity?.name], ['online', 'One', 'Celeste']);
  // And hiding again takes it all away at once.
  const then = await marks();
  await ask('PUT', '/api/me/status', shy, { status: 'offline' });
  assert.notEqual(await marks(), then);
  assert.deepEqual([(await seen()).status, (await seen()).listening, (await seen()).activity], ['offline', undefined, undefined]);
});

test('a custom status still shows for someone who appears offline', async () => {
  await ask('PUT', '/api/me/status', shy, { status: 'offline' });
  const was = await marks();
  await ask('PUT', '/api/me/custom-status', shy, { text: 'back on Monday', clearAfter: 1 });
  const set = await marks();
  assert.notEqual(set, was);
  assert.equal((await seen()).customStatus.text, 'back on Monday');
  await pass(75);
  assert.notEqual(await marks(), set);
  assert.equal((await seen()).customStatus, undefined);
});
