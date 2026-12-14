// Crash reports: apps send why they closed unexpectedly; admins read them.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase, shownName } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

let server, base;
const post = (path, body, token) => fetch(base + path, {
  method: 'POST',
  headers: { 'content-type': 'application/json', ...(token && { authorization: `Bearer ${token}` }) },
  body: JSON.stringify(body),
});
before(async () => {
  server = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), mail: { ready: false, trustTestOwners: true }, adminEmails: ['boss@example.com'] }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  base = `http://127.0.0.1:${server.address().port}`;
});
after(() => { server.closeAllConnections(); server.close(); });

test('apps send crash reports, signed in or not, and only admins read them', async () => {
  const signUp = async (email, username) =>
    (await (await post('/api/signup', { email, username, password: 'hunter2hunter2', acceptedTerms: true })).json()).token;
  const admin = await signUp('boss@example.com', 'boss');
  const tester = await signUp('t@example.com', 'tester');
  const report = { platform: 'android', appVersion: '0.1.120', device: 'Pixel 8', os: 'Android 16 (API 36)',
    reports: [{ at: 1765000000000, reason: 'CRASH_NATIVE', description: 'crash', trace: 'x'.repeat(30000) }] };
  assert.equal((await post('/api/crash-reports', report, tester)).status, 200);
  assert.equal((await post('/api/crash-reports', { ...report, reports: [{ reason: 'ANR' }] })).status, 200);
  // Android clearing the app from memory while off screen isn't a crash (older apps still send it): not kept.
  assert.equal((await post('/api/crash-reports', { ...report, reports: [
    { reason: 'LOW_MEMORY', description: ', process com.falcum.destinova, in the background, memory 82 MB' },
  ] })).status, 200);
  assert.equal((await fetch(base + '/api/admin/crash-reports', { headers: { authorization: `Bearer ${tester}` } })).status, 403);
  const { reports } = await (await fetch(base + '/api/admin/crash-reports', { headers: { authorization: `Bearer ${admin}` } })).json();
  assert.equal(reports.length, 2);
  assert.equal(reports[0].reason, 'ANR');
  assert.equal(reports[0].username, null);
  assert.equal(shownName(reports[1].username), 'tester');
  assert.equal(reports[1].device, 'Pixel 8');
  assert.equal(reports[1].trace.length, 20000);
  assert.equal(reports[1].crashedAt, new Date(1765000000000).toISOString());
});
