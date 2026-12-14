// The admins' push check (GET /api/admin/push, POST /api/admin/push/test): the saved iPhones and Apple's answers.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

const KEY = 'k'.repeat(32);
const sent = [];
const fakeApns = { send: async (token, sandbox, payload) => { sent.push({ token, payload }); return { status: 400, reason: 'BadTopic' }; } };
const db = openDatabase(':memory:');
let server, base;
before(async () => {
  server = createApp({ db, liveKit: liveKit({}), attemptsPerMinute: 1000, ticketsKey: KEY, apns: fakeApns }).listen(0);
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

test('admins can see the saved iPhones and what Apple answered', async () => {
  const { body } = await api('POST', '/api/signup', { body: { email: 'pa@example.com', username: 'pushadmin', password: 'password123' } });
  await api('POST', '/api/me/push', { token: body.token, body: { token: 'ab'.repeat(32) } });

  assert.equal((await api('GET', '/api/admin/push')).status, 401);
  assert.equal((await api('GET', '/api/admin/push', { token: 'wrong'.repeat(8) })).status, 401);

  let report = (await api('GET', '/api/admin/push', { token: KEY })).body;
  assert.equal(report.on, true);
  assert.deepEqual(report.devices.map(d => [d.user, d.token, d.signedIn]), [[body.user.username, 'ababab', true]]);
  assert.equal(report.recent[0].event, 'token saved');

  assert.equal((await api('POST', '/api/admin/push/test', { token: KEY, body: { username: 'nobody' } })).status, 404);
  assert.deepEqual((await api('POST', '/api/admin/push/test', { token: KEY, body: { username: body.user.username.toUpperCase() } })).body, { sent: 1, on: true });
  await new Promise(resolve => setTimeout(resolve, 30));
  assert.equal(sent.length, 1);
  report = (await api('GET', '/api/admin/push', { token: KEY })).body;
  assert.deepEqual([report.recent[0].event, report.recent[0].status, report.recent[0].reason], ['test', 400, 'BadTopic']);

  // Expiry applies even before a later login cleans up stale session rows.
  db.prepare('UPDATE sessions SET used_at = 0 WHERE user_id = ?').run(body.user.id);
  assert.equal((await api('GET', '/api/me', { token: body.token })).status, 401);
  assert.equal((await api('GET', '/api/admin/push', { token: KEY })).body.devices[0].signedIn, false);
  assert.equal((await api('POST', '/api/admin/push/test', { token: KEY, body: { username: body.user.username } })).body.sent, 0);
  assert.equal(sent.length, 1);
});
