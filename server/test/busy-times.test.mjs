// Busy times: read with the tickets key; every request is counted by its route for them.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

const KEY = 'k'.repeat(32);
const counted = [];
const machine = {
  snapshot: () => ({}),
  countRequest: route => counted.push(route),
  busyTimes: () => [{ from: 1, to: 2, cpu: 97, programs: [{ name: 'node (test site)', cpu: 60 }] }],
};
let server, base;

before(async () => {
  server = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), ticketsKey: KEY, machine }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  base = `http://127.0.0.1:${server.address().port}`;
});
after(() => { server.closeAllConnections(); server.close(); });

test('busy times are read with the key only, and requests are counted by route', async () => {
  assert.equal((await fetch(`${base}/api/admin/busy-times`)).status, 401);
  assert.equal((await fetch(`${base}/api/admin/busy-times`, { headers: { authorization: 'Bearer wrong' } })).status, 401);
  const res = await fetch(`${base}/api/admin/busy-times`, { headers: { authorization: `Bearer ${KEY}` } });
  assert.equal(res.status, 200);
  assert.equal((await res.json()).busyTimes[0].programs[0].name, 'node (test site)');
  await fetch(`${base}/api/groups/abc`);
  await new Promise(resolve => setTimeout(resolve, 20));
  assert.ok(counted.includes('GET /api/admin/busy-times'), counted.join(', '));
  assert.ok(counted.some(r => r.startsWith('GET /api/groups')), counted.join(', '));
});
