// The page Twitch sends the phone back to after signing in: it hands the sign-in to the app.
import { test, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

const servers = [];
after(() => { for (const s of servers) { s.closeAllConnections(); s.close(); } });

test('the Twitch sign-in page hands the sign-in to the app', async () => {
  const server = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}) }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  servers.push(server);
  const res = await fetch(`http://127.0.0.1:${server.address().port}/twitch-auth`);
  assert.equal(res.status, 200);
  assert.match(res.headers.get('content-type'), /html/);
  assert.equal(res.headers.get('cache-control'), 'no-store');
  assert.match(await res.text(), /destinova-twitch:\/\/auth\?/);
});
