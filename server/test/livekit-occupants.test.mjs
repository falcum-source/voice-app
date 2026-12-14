// A self-hosted LiveKit can list a room with people in it as having 0: the room is still asked who's in it, or
// everyone not in the room saw it empty.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { liveKit } from '../livekit.mjs';

test('occupants asks every running room, even one listed with 0 people', async () => {
  const lk_ = createServer((req, res) => {
    let body = '';
    req.on('data', d => { body += d; });
    req.on('end', () => {
      const reply = req.url.endsWith('/ListRooms')
        ? { rooms: [{ name: 'room_a', num_participants: 0 }, { name: 'room_b' }] }
        : { participants: JSON.parse(body).room === 'room_a' ? [{ identity: 'u1' }, { identity: 'u2' }] : [{ identity: 'u3' }] };
      res.writeHead(200, { 'content-type': 'application/json' }).end(JSON.stringify(reply));
    });
  });
  await new Promise(resolve => lk_.listen(0, '127.0.0.1', resolve));
  try {
    const lk = liveKit({ url: `ws://127.0.0.1:${lk_.address().port}`, apiKey: 'k', apiSecret: 's' });
    const found = await lk.occupants(['room_a', 'room_b', 'room_c']);
    assert.deepEqual(found.get('room_a'), ['u1', 'u2']);
    assert.deepEqual(found.get('room_b'), ['u3']);
    assert.deepEqual(found.get('room_c'), []);
    assert.deepEqual(await lk.inVoice(), { people: 3, rooms: 2 });
  } finally {
    lk_.closeAllConnections();
    lk_.close();
  }
});

// The live and test sites share one LiveKit: each counts only its own rooms as in voice.
test('inVoice counts only the rooms it is told are ours', async () => {
  const lk_ = createServer((req, res) => {
    req.resume();
    req.on('end', () => res.writeHead(200, { 'content-type': 'application/json' }).end(JSON.stringify({
      rooms: [{ name: 'room_ours', num_participants: 2 }, { name: 'room_theirs', num_participants: 12 }, { name: 'call_ours', num_participants: 1 }],
    })));
  });
  await new Promise(resolve => lk_.listen(0, '127.0.0.1', resolve));
  try {
    const lk = liveKit({ url: `ws://127.0.0.1:${lk_.address().port}`, apiKey: 'k', apiSecret: 's' });
    assert.deepEqual(await lk.inVoice(name => name.endsWith('_ours')), { people: 3, rooms: 2 });
    assert.deepEqual(await lk.inVoice(), { people: 15, rooms: 3 });
  } finally {
    lk_.closeAllConnections();
    lk_.close();
  }
});

test('a failed room lookup stays unknown and retries immediately without losing other rooms', async t => {
  let offline = true;
  const server = createServer((req, res) => {
    let body = '';
    req.on('data', chunk => body += chunk);
    req.on('end', () => {
      const { room } = JSON.parse(body);
      if (offline && room === 'room_a') return res.writeHead(503).end();
      res.end(JSON.stringify(room ? { participants: [{ identity: room + '_user' }] }
        : { rooms: [{ name: 'room_a' }, { name: 'room_b' }] }));
    });
  });
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  t.after(() => server.close());
  const lk = liveKit({ url: `ws://127.0.0.1:${server.address().port}`, apiKey: 'k', apiSecret: 's' });
  const first = await lk.occupants(['room_a', 'room_b']);
  assert.deepEqual(first.get('room_b'), ['room_b_user']);
  assert.equal(lk.known('room_a'), false);
  offline = false;
  assert.deepEqual((await lk.occupants(['room_a'])).get('room_a'), ['room_a_user']);
});

test('LiveKit reports unsuccessful removals', async t => {
  const server = createServer((req, res) => res.writeHead(503).end());
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  t.after(() => server.close());
  const lk = liveKit({ url: `ws://127.0.0.1:${server.address().port}`, apiKey: 'k', apiSecret: 's' });
  assert.equal(await lk.removeParticipant('room_a', 'u1'), false);
});
