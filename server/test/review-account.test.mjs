// The app review account is made at start without an email, can sign in, and isn't made twice or over someone else.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase, shownName } from '../db.mjs';
import { liveKit } from '../livekit.mjs';
import { scryptSync, randomBytes } from 'node:crypto';
import { REVIEW_ACCOUNT } from '../review-account.mjs';

// The test account uses its own credentials. Production hashes come from the server environment.
const hashOf = password => {
  const salt = randomBytes(16);
  return `scrypt$${salt.toString('base64url')}$${scryptSync(password, salt, 64).toString('base64url')}`;
};
const PASSWORD = 'test-review-password';
const ACCOUNT = { ...REVIEW_ACCOUNT, password: hashOf(PASSWORD) };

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
  let s = await start(db, ACCOUNT);
  const login = await s.api('/api/login', { login: 'applereview', password: PASSWORD });
  assert.equal(login.status, 200);
  assert.equal(shownName(login.body.user.username), 'applereview');
  s.stop();
  s = await start(db, ACCOUNT);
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
  s = await start(db, ACCOUNT);
  // Theirs has a # number; the review account's plain name is the one that signs in with only the name.
  assert.equal((await s.api('/api/login', { login: mine.user.username, password: 'password123' })).status, 200);
  assert.equal((await s.api('/api/login', { login: 'mine@example.com', password: 'password123' })).status, 200);
  assert.equal((await s.api('/api/login', { login: 'applereview', password: PASSWORD })).status, 200);
  s.stop();
});

test('admins see when the review account signed in, and from which app', async () => {
  const db = openDatabase(':memory:');
  const server = createApp({ db, liveKit: liveKit({}), attemptsPerMinute: 1000, reviewAccount: ACCOUNT, mail: { ready: false, trustTestOwners: true }, adminEmails: ['boss@example.com'] }).listen(0);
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
  await call('POST', '/api/login', { body: { login: 'applereview', password: PASSWORD }, platform: 'ios' });
  await call('POST', '/api/login', { body: { login: 'applereview', password: 'wrong-password' }, platform: 'ios' });
  await call('POST', '/api/login', { body: { login: 'someone', password: 'password123' }, platform: 'android' });
  const seen = (await call('GET', '/api/admin/review-logins', { token: boss.token })).body;
  assert.equal(shownName(seen.username), 'applereview');
  assert.deepEqual(seen.logins.map(l => l.platform), ['ios']);
  assert.equal((await call('GET', '/api/admin/review-logins', { token: other.token })).status, 403);
  } finally { server.closeAllConnections(); server.close(); }
});

test('several review accounts (one per store) are each made and can sign in', async () => {
  const { scryptSync, randomBytes } = await import('node:crypto');
  const hash = password => {
    const salt = randomBytes(16);
    return `scrypt$${salt.toString('base64url')}$${scryptSync(password, salt, 64).toString('base64url')}`;
  };
  const accounts = [
    { username: 'storeone', email: 'storeone@review.invalid', password: hash('first-store-pass') },
    { username: 'storetwo', email: 'storetwo@review.invalid', password: hash('second-store-pass') },
  ];
  const s = await start(openDatabase(':memory:'), accounts);
  assert.equal((await s.api('/api/login', { login: 'storeone', password: 'first-store-pass' })).status, 200);
  assert.equal((await s.api('/api/login', { login: 'storetwo', password: 'second-store-pass' })).status, 200);
  assert.equal((await s.api('/api/login', { login: 'storetwo', password: 'first-store-pass' })).status, 401);
  s.stop();
});

test('the Microsoft review account is its own account, separate from Apple\'s', async () => {
  const { MICROSOFT_REVIEW_ACCOUNT } = await import('../review-account.mjs');
  assert.notEqual(MICROSOFT_REVIEW_ACCOUNT.username, REVIEW_ACCOUNT.username);
  assert.notEqual(MICROSOFT_REVIEW_ACCOUNT.email, REVIEW_ACCOUNT.email);
  assert.equal(MICROSOFT_REVIEW_ACCOUNT.password, undefined);
  assert.equal(REVIEW_ACCOUNT.password, undefined);
  assert.match(MICROSOFT_REVIEW_ACCOUNT.email, /\.invalid$/);
});

test('a new password hash for the review account replaces the old one on the next start', async () => {
  const db = openDatabase(':memory:');
  let s = await start(db, ACCOUNT);
  await s.api('/api/login', { login: ACCOUNT.username, password: PASSWORD });
  assert.equal(db.prepare('SELECT count(*) n FROM sessions').get().n, 1);
  s.stop();
  s = await start(db, { ...ACCOUNT, password: hashOf('a-new-password') });
  assert.equal(db.prepare('SELECT count(*) n FROM sessions').get().n, 0);
  assert.equal((await s.api('/api/login', { login: 'applereview', password: PASSWORD })).status, 401);
  assert.equal((await s.api('/api/login', { login: 'applereview', password: 'a-new-password' })).status, 200);
  s.stop();
  const { reviewAccounts } = await import('../review-account.mjs');
  s = await start(db, reviewAccounts({}));
  assert.equal(db.prepare('SELECT count(*) n FROM sessions').get().n, 0);
  assert.equal((await s.api('/api/login', { login: 'applereview', password: 'a-new-password' })).status, 401);
  assert.throws(() => reviewAccounts({ APPLE_REVIEW_HASH: 'invalid' }), /Invalid hash/);
  s.stop();
});

test('Google Play has a separate configurable review login', async () => {
  const { reviewAccounts } = await import('../review-account.mjs');
  const accounts = reviewAccounts({ GOOGLE_REVIEW_HASH: ACCOUNT.password });
  assert.deepEqual(accounts.filter(a => a.password).map(a => a.username), ['googlereview']);
});
