// The DM and server lists don't wait long on LiveKit: a slow LiveKit held back new messages' notifications.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { liveKit } from '../livekit.mjs';

test('occupants with a wait answers in time, and the late answer is kept for next time', async () => {
  let delay = 1500;
  const slow = createServer((req, res) => {
    req.resume();
    const reply = req.url.endsWith('/ListRooms')
      ? { rooms: [{ name: 'call:1', num_participants: 1 }] }
      : { participants: [{ identity: 'u1' }] };
    setTimeout(() => res.writeHead(200, { 'content-type': 'application/json' }).end(JSON.stringify(reply)), delay);
  });
  await new Promise(resolve => slow.listen(0, '127.0.0.1', resolve));
  try {
    const lk = liveKit({ url: `ws://127.0.0.1:${slow.address().port}`, apiKey: 'k', apiSecret: 's' });
    const started = Date.now();
    const first = await lk.occupants(['call:1'], { wait: 100 });
    assert.ok(Date.now() - started < 1000, 'answered without waiting for LiveKit');
    assert.deepEqual(first.get('call:1'), []);
    // LiveKit's answer arrives later and is used by the next ask (within its two seconds).
    await new Promise(resolve => setTimeout(resolve, 3300));
    delay = 0;
    assert.deepEqual((await lk.occupants(['call:1'], { wait: 100 })).get('call:1'), ['u1']);
    // Without a wait it still waits for LiveKit, as before.
    assert.deepEqual((await lk.occupants(['call:2'])).get('call:2'), []);
  } finally {
    slow.closeAllConnections();
    slow.close();
  }
});
