// The app review account is made at start without an email, can sign in, and isn't made twice or over someone else.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase, shownName } from '../db.mjs';
import { liveKit } from '../livekit.mjs';
import { REVIEW_ACCOUNT } from '../review-account.mjs';

async function start(db, reviewAccount) {
  const server = createApp({ db, liveKit: liveKit({}), attemptsPerMinute: 1000, reviewAccount }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  const base = `http://127.0.0.1:${server.address().port}`;
  const api = async (path, body) => {
    const response = await fetch(base + path, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify(body) });
    return { status: response.status, body: await response.json().catch(() => null) };
  };
  return { api, stop: () => { server.closeAllConnections(); server.close(); } };
}

test('the review account is made once and can sign in', async () => {
  const db = openDatabase(':memory:');
  let s = await start(db, REVIEW_ACCOUNT);
  const login = await s.api('/api/login', { login: 'applereview', password: 'W2a3m-cWkk3-Xsooy-Fp2Xb' });
  assert.equal(login.status, 200);
  assert.equal(shownName(login.body.user.username), 'applereview');
  s.stop();
  s = await start(db, REVIEW_ACCOUNT);
  assert.equal(db.prepare('SELECT COUNT(*) AS n FROM users WHERE username = ?').get('applereview').n, 1);
  // Sign-up still needs a real email for everyone else.
  assert.equal((await s.api('/api/signup', { email: 'nope', username: 'other', password: 'password123' })).status, 400);
  s.stop();
});

test('someone else called applereview keeps their account, and the review account still signs in by name', async () => {
  const db = openDatabase(':memory:');
  let s = await start(db, null);
  const mine = (await s.api('/api/signup', { email: 'mine@example.com', username: 'applereview', password: 'password123' })).body;
  s.stop();
  s = await start(db, REVIEW_ACCOUNT);
  // Theirs has a # number; the review account's plain name is the one that signs in with only the name.
  assert.equal((await s.api('/api/login', { login: mine.user.username, password: 'password123' })).status, 200);
  assert.equal((await s.api('/api/login', { login: 'mine@example.com', password: 'password123' })).status, 200);
  assert.equal((await s.api('/api/login', { login: 'applereview', password: 'W2a3m-cWkk3-Xsooy-Fp2Xb' })).status, 200);
  s.stop();
});

test('admins see when the review account signed in, and from which app', async () => {
  const db = openDatabase(':memory:');
  const server = createApp({ db, liveKit: liveKit({}), attemptsPerMinute: 1000, reviewAccount: REVIEW_ACCOUNT, adminEmails: ['boss@example.com'] }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  const base = `http://127.0.0.1:${server.address().port}`;
  const call = async (method, path, { token, body, platform } = {}) => {
    const response = await fetch(base + path, { method, headers: { 'content-type': 'application/json', ...(token && { authorization: 'Bearer ' + token }),
      ...(platform && { 'x-platform': platform }) }, ...(body && { body: JSON.stringify(body) }) });
    return { status: response.status, body: await response.json().catch(() => null) };
  };
  try {
  const boss = (await call('POST', '/api/signup', { body: { email: 'boss@example.com', username: 'boss', password: 'password123' } })).body;
  const other = (await call('POST', '/api/signup', { body: { email: 'x@example.com', username: 'someone', password: 'password123' } })).body;
  assert.deepEqual((await call('GET', '/api/admin/review-logins', { token: boss.token })).body.logins, []);
  await call('POST', '/api/login', { body: { login: 'applereview', password: 'W2a3m-cWkk3-Xsooy-Fp2Xb' }, platform: 'ios' });
  await call('POST', '/api/login', { body: { login: 'applereview', password: 'wrong-password' }, platform: 'ios' });
  await call('POST', '/api/login', { body: { login: 'someone', password: 'password123' }, platform: 'android' });
  const seen = (await call('GET', '/api/admin/review-logins', { token: boss.token })).body;
  assert.equal(shownName(seen.username), 'applereview');
  assert.deepEqual(seen.logins.map(l => l.platform), ['ios']);
  assert.equal((await call('GET', '/api/admin/review-logins', { token: other.token })).status, 403);
  } finally { server.closeAllConnections(); server.close(); }
});
