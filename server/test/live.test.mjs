// One waiting request per app for everything it follows (calls, the open server, the open channel).
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';
import { chatWaits } from '../live.mjs';

let server, base, app;
before(async () => {
  app = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), attemptsPerMinute: 1000 });
  server = app.listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  base = `http://127.0.0.1:${server.address().port}`;
});
after(() => { server.closeAllConnections(); server.close(); });

async function api(method, path, { token, body } = {}) {
  const response = await fetch(base + path, {
    method, headers: { 'content-type': 'application/json', ...(token && { authorization: 'Bearer ' + token }) },
    ...(body && { body: JSON.stringify(body) }),
  });
  return { status: response.status, body: await response.json(), headers: response.headers };
}
async function person(username) {
  const { body } = await api('POST', '/api/signup', { body: { email: `${username}@example.com`, username, password: 'password123' } });
  return { token: body.token, id: body.user.id, username: body.user.username };
}
const live = (token, want) => api('GET', '/api/live?w=' + encodeURIComponent(JSON.stringify(want)), { token });

test('one request waits for calls, the server and the channel, and answers when any of them changes', async () => {
  const [ana, ben, cy] = [await person('ana'), await person('ben'), await person('cy')];
  const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Squad' } })).body.group;
  await api('POST', '/api/groups/join', { token: ben.token, body: { code: group.inviteCode } });
  const channel = (await api('GET', `/api/groups/${group.id}`, { token: ana.token })).body.group.channels[0].id;
  const keys = { calls: '', [`group:${group.id}`]: '', [`channel:${channel}`]: '' };

  // Unknown marks: answered at once with the current ones.
  const first = await live(ana.token, keys);
  assert.equal(first.status, 200);
  for (const key of Object.keys(keys)) assert.equal(typeof first.body.marks[key], 'string');
  const marks = first.body.marks;

  // A message in the channel wakes it, with only the channel's mark changed.
  let t = Date.now();
  const waiting = live(ana.token, marks);
  await new Promise(resolve => setTimeout(resolve, 150));
  await api('POST', `/api/channels/${channel}/messages`, { token: ben.token, body: { text: 'hi' } });
  const woke = await waiting;
  assert.ok(Date.now() - t < 3000);
  assert.notEqual(woke.body.marks[`channel:${channel}`], marks[`channel:${channel}`]);
  assert.equal(woke.body.marks[`group:${group.id}`], marks[`group:${group.id}`]);
  assert.equal(woke.body.marks.calls, marks.calls);

  // A change in the server (a new room) wakes it too.
  const next = woke.body.marks;
  t = Date.now();
  const waiting2 = live(ana.token, next);
  await new Promise(resolve => setTimeout(resolve, 150));
  await api('POST', `/api/groups/${group.id}/rooms`, { token: ana.token, body: { name: 'Raid' } });
  const woke2 = await waiting2;
  assert.ok(Date.now() - t < 3000);
  assert.notEqual(woke2.body.marks[`group:${group.id}`], next[`group:${group.id}`]);

  // Things you can't follow come back as null at once, without waiting.
  const outsider = await live(cy.token, { [`group:${group.id}`]: 'x', [`channel:${channel}`]: 'y' });
  assert.equal(outsider.status, 200);
  assert.equal(outsider.body.marks[`group:${group.id}`], null);
  assert.equal(outsider.body.marks[`channel:${channel}`], null);

  assert.equal((await api('GET', '/api/live?w=nonsense', { token: ana.token })).status, 400);
});

test('only repeated interruptions shorten a chat wait, for one sign-in and chat, temporarily', () => {
  let t = 0;
  const waits = chatWaits(() => t, 25000);
  const start = () => waits.start('phone', 'chat');
  const drop = duration => {
    const wait = start();
    t += duration;
    wait.finish(true);
    t += 2000;
  };
  drop(300); // A quick cancellation.
  drop(10000);
  assert.equal(start().ms, 25000);
  start().finish(false); // A normal reply breaks the streak.
  drop(8000);
  assert.equal(start().ms, 25000);
  drop(10000);
  assert.equal(start().ms, 6000);
  assert.equal(waits.start('desktop', 'chat').ms, 25000);
  assert.equal(waits.start('phone', 'other').ms, 25000);
  start().finish(false);
  assert.equal(start().ms, 6000);
  t += 300e3;
  assert.equal(start().ms, 25000);
  waits.prune();
  drop(6000);
  t += 61e3;
  drop(6000);
  assert.equal(start().ms, 25000);
});

test('an older iPhone gets a normal quiet reply before the network cuts off a third chat wait', async t => {
  const { token } = await person('ivy');
  const { group } = (await api('POST', '/api/groups', { token, body: { name: 'Chat' } })).body;
  const channel = (await api('GET', `/api/groups/${group.id}`, { token })).body.group.channels[0].id;
  const marks = (await live(token, { calls: '', [`channel:${channel}`]: '' })).body.marks;
  const url = base + '/api/live?w=' + encodeURIComponent(JSON.stringify(marks));
  const headers = { authorization: 'Bearer ' + token, 'x-platform': 'ios' };
  t.mock.timers.enable({ apis: ['Date'], now: Date.now() });
  for (let i = 0; i < 2; i++) {
    const controller = new AbortController();
    const closed = new Promise(resolve => server.once('request', (req, res) => {
      res.once('close', resolve);
      setImmediate(() => {
        t.mock.timers.tick(3000);
        controller.abort();
      });
    }));
    await assert.rejects(fetch(url, { headers, signal: controller.signal }), { name: 'AbortError' });
    await closed;
    t.mock.timers.tick(2000);
  }
  const response = await fetch(url, { headers, signal: AbortSignal.timeout(3000) });
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), { marks });
});

test('a server update answers every waiting request at once and says so, only to those that were waiting', async () => {
  const dee = await person('dee');
  const health = await api('GET', '/api/health');
  assert.equal(health.headers.get('x-destinova-update-notice'), '1');
  const marks = (await live(dee.token, { calls: '' })).body.marks;
  const t = Date.now();
  const waiting = live(dee.token, marks);
  await new Promise(resolve => setTimeout(resolve, 150));
  app.locals.serverUpdating();
  const woke = await waiting;
  assert.ok(Date.now() - t < 3000);
  assert.equal(woke.status, 200);
  assert.equal(woke.body.updating, true);
  assert.deepEqual(woke.body.marks, marks);
  // For a while answers close their connection, so the proxy moves to the new copy.
  assert.equal(woke.headers.get('connection'), 'close');
  // A request that wasn't waiting when the update started isn't told.
  assert.equal((await live(dee.token, { calls: '' })).body.updating, undefined);
});
