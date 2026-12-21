// The DM and server lists don't wait long on LiveKit: a slow LiveKit held back new messages' notifications.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { liveKit } from '../livekit.mjs';

async function fixture(t, reply) {
  const calls = [];
  const server = createServer(async (req, res) => {
    let body = '';
    for await (const chunk of req) body += chunk;
    const { names, room } = JSON.parse(body);
    calls.push(names ?? room);
    const data = await reply(names ?? room);
    res.writeHead(data ? 200 : 404, { 'content-type': 'application/json' }).end(JSON.stringify(data));
  });
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  t.after(() => { server.closeAllConnections(); server.close(); });
  const lk = liveKit({ url: 'ws://127.0.0.1:' + server.address().port, apiKey: 'k', apiSecret: 's' });
  return { lk, calls };
}

test('a timed-out caller leaves the shared lookup running and its late reply cached', async t => {
  const slow = Promise.withResolvers();
  const { lk, calls } = await fixture(t, room => room === 'call:1' ? slow.promise : null);
  const started = Date.now();
  const first = await lk.occupants(['call:1'], { wait: 100 });
  assert.ok(Date.now() - started < 1000, 'answered without waiting for LiveKit');
  assert.deepEqual(first.get('call:1'), []);
  assert.equal(lk.known('call:1'), false);
  const waiting = lk.occupants(['call:1']);
  slow.resolve({ participants: [{ identity: 'u1' }] });
  assert.deepEqual((await waiting).get('call:1'), ['u1']);
  assert.deepEqual((await lk.occupants(['call:1'], { wait: 100 })).get('call:1'), ['u1']);
  // A single missing room gets a 404 and can be cached as empty.
  assert.deepEqual((await lk.occupants(['call:2'])).get('call:2'), []);
  assert.equal(lk.known('call:2'), true);
  assert.deepEqual(calls, ['call:1', 'call:2']);
});

test('overlapping readers can finish before the slowest room in the original batch', { timeout: 3000 }, async t => {
  const slow = Promise.withResolvers(), listed = Promise.withResolvers();
  const { lk, calls } = await fixture(t, request => {
    if (Array.isArray(request)) return listed.promise;
    if (request === 'slow') return slow.promise;
    return { participants: [{ identity: 'here' }] };
  });
  const all = lk.occupants(['slow', 'fast', 'empty', 'fast']);
  const fast = lk.occupants(['fast', 'empty']);
  listed.resolve({ rooms: [{ name: 'slow' }, { name: 'fast', num_participants: 0 }] });
  assert.deepEqual(await fast, new Map([['fast', ['here']], ['empty', []]]));
  assert.equal(lk.known('slow'), false);
  slow.resolve({ participants: [{ identity: 'late' }] });
  assert.deepEqual((await all).get('slow'), ['late']);
  assert.deepEqual(calls[0], ['slow', 'fast', 'empty']);
  assert.deepEqual(calls.slice(1).sort(), ['fast', 'slow']);
});

test('a change during discovery skips the obsolete request and shares the replacement', async t => {
  const listed = Promise.withResolvers(), started = Promise.withResolvers();
  const { lk, calls } = await fixture(t, request => {
    if (Array.isArray(request)) { started.resolve(); return listed.promise; }
    return { participants: [{ identity: 'new' }] };
  });
  const old = lk.occupants(['changing', 'quiet']);
  await started.promise;
  lk.forget('changing');
  const current = await lk.occupants(['changing']);
  listed.resolve({ rooms: [{ name: 'changing' }] });
  assert.deepEqual((await old).get('changing'), ['new']);
  assert.deepEqual(current.get('changing'), ['new']);
  assert.deepEqual(calls, [['changing', 'quiet'], 'changing']);
});
