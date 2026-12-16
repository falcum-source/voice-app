import { test } from 'node:test';
import assert from 'node:assert/strict';
import { randomBytes } from 'node:crypto';
import { mkdtempSync, rmSync, statSync } from 'node:fs';
import { join } from 'node:path';
import { tmpdir } from 'node:os';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';
import { securityAlerts, securityKey, totp } from '../security.mjs';

const email = 'alice@example.com';
const password = 'test password';
const signup = { username: 'alice', email, password };
const login = { login: email, password };

async function start(t, options = {}) {
  const db = openDatabase(':memory:');
  const events = [];
  const server = createApp({ db, liveKit: liveKit({}), attemptsPerMinute: 100,
    securityAlert: (...args) => events.push(args), ...options }).listen(0, '127.0.0.1');
  await new Promise(resolve => server.once('listening', resolve));
  t.after(() => { server.closeAllConnections(); server.close(); });
  const api = async (path, body, token, method = body ? 'POST' : 'GET') => {
    const res = await fetch('http://127.0.0.1:' + server.address().port + '/api/' + path, {
      method, headers: { 'content-type': 'application/json', ...(token && { authorization: 'Bearer ' + token }) },
      body: typeof body === 'string' ? body : JSON.stringify(body),
    });
    return { status: res.status, headers: res.headers, ...await res.json() };
  };
  return { db, api, events, base: `http://127.0.0.1:${server.address().port}` };
}

function decode(secret) {
  const bits = [...secret].map(c => 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567'.indexOf(c).toString(2).padStart(5, '0')).join('');
  return Buffer.from(bits.match(/.{8}/g).map(group => parseInt(group, 2)));
}

test('RFC 6238 SHA-1 test vector as six digits', () => {
  assert.equal(totp(Buffer.from('12345678901234567890'), 1), '287082');
});

test('enrollment is bound to the session, encrypted, and required for sign-in, reset and deletion', async t => {
  const outbox = [];
  const { db, api, events } = await start(t, {
    mail: { ready: true, send: async m => outbox.push(m) }, adminEmails: [email], requireAdminFactor: true,
  });
  const code = () => outbox.at(-1).subject.slice(0, 6);
  await api('signup', signup);
  const { token, user } = await api('signup/verify', { email, code: code() });
  const other = await api('login', login);
  assert.equal((await api('admin/stats', undefined, token)).status, 403);
  assert.equal((await api('me/2fa/start', { password: 'no' }, token)).status, 403);
  const setup = await api('me/2fa/start', { password }, token);
  assert.match(setup.secret, /^[A-Z2-7]{32}$/);
  assert.equal((await api('me/2fa', undefined, token)).enabled, false);
  const step = Math.floor(Date.now() / 30000);
  const secret = decode(setup.secret);
  const factor = totp(secret, step);
  assert.equal((await api('me/2fa/confirm', { factor }, other.token)).status, 400);
  assert.equal((await api('me/2fa/confirm', { factor }, token)).enabled, true);
  assert.equal((await api('admin/stats', undefined, token)).status, 200);
  assert.equal((await api('me', undefined, other.token)).status, 401);
  const row = db.prepare('SELECT * FROM authenticators WHERE user_id = ?').get(user.id);
  assert.equal(Buffer.from(row.secret).includes(secret), false);
  assert.notEqual(row.recovery, setup.recovery);
  assert.throws(() => createApp({ db, securityKey: randomBytes(32) }));
  assert.equal((await api('login', login)).status, 428);
  assert.equal((await api('login', { ...login, factor })).status, 403);
  const next = totp(secret, step + 1);
  const simultaneous = await Promise.all([1, 2].map(() => api('login', { ...login, factor: next })));
  assert.deepEqual(simultaneous.map(r => r.status).sort(), [200, 403]);
  assert.equal((await api('me', { password }, token, 'DELETE')).status, 428);
  assert.equal((await api('me/2fa/disable', { password, factor: 'bad' }, token)).status, 403);
  await api('password/forgot', { email });
  const reset = { email, password: 'changed password', code: code() };
  assert.equal((await api('password/reset', reset)).status, 428);
  assert.equal((await api('password/reset', { ...reset, factor: next })).status, 403);
  const recovered = await api('password/reset', { ...reset, factor: setup.recovery });
  assert.equal(recovered.status, 200);
  assert.equal((await api('password/reset', { ...reset, factor: setup.recovery })).status, 400);
  assert.equal((await api('me/2fa', undefined, recovered.token)).enabled, false);
  assert.equal((await api('me', undefined, token)).status, 401);
  assert.equal((await api('admin/stats', undefined, recovered.token)).status, 403);
  assert.ok(events.some(([event]) => event === 'recovery_used'));
  assert.ok(!JSON.stringify(events).includes(setup.recovery));
});

test('a recovery code can disable 2FA without expiring the session doing it', async t => {
  const { api } = await start(t);
  const { token } = await api('signup', signup);
  const { secret, recovery } = await api('me/2fa/start', { password }, token);
  const factor = totp(decode(secret), Math.floor(Date.now() / 30000));
  assert.equal((await api('me/2fa/confirm', { factor }, token)).enabled, true);
  assert.equal((await api('me/2fa/disable', { password, factor: recovery }, token)).enabled, false);
  assert.equal((await api('me', undefined, token)).status, 200);
});

test('owners cannot register without email verification, and malformed bodies get protected generic errors', async t => {
  const { api, events } = await start(t, { adminEmails: [email], attemptsPerMinute: 3 });
  assert.equal((await api('signup', signup)).status, 403);
  assert.equal((await api('signup', { ...signup, email: 'someone@review.invalid' })).status, 400);
  assert.equal((await api('login', [login])).status, 400);
  const invalid = await api('login', '{"password":"private');
  assert.equal(invalid.status, 400);
  assert.doesNotMatch(invalid.error, /private|stack/i);
  assert.equal(invalid.headers.get('cache-control'), 'no-store');
  assert.equal(invalid.headers.get('x-content-type-options'), 'nosniff');
  assert.match(invalid.headers.get('content-security-policy'), /frame-ancestors 'none'/);
  assert.equal((await api('login', { ...login, password: ['wrong'] })).status, 401);
  const limited = await api('login', login);
  assert.equal(limited.status, 429);
  assert.ok(Number(limited.headers.get('retry-after')) > 0);
  assert.equal(events.at(-1)[0], 'rate_limited');
});

test('SQLite and authentication key are owner-only and missing keys are not silently replaced', t => {
  const dir = mkdtempSync(join(tmpdir(), 'security-'));
  const db = openDatabase(dir);
  t.after(() => { db.close(); rmSync(dir, { recursive: true, force: true }); });
  const key = securityKey(dir, '', db);
  assert.deepEqual(securityKey(dir, '', db), key);
  for (const file of ['security.key', 'destinova.db', 'destinova.db-wal', 'destinova.db-shm']) {
    assert.equal(statSync(join(dir, file)).mode & 0o077, 0);
  }
  db.prepare("INSERT INTO authenticators VALUES ('deleted', ?, NULL, 0)").run(randomBytes(48));
  rmSync(join(dir, 'security.key'));
  assert.throws(() => securityKey(dir, '', db), /Restore/);
});

test('security email is throttled per event and does not block the request', async () => {
  const logs = [], outbox = [];
  const alert = securityAlerts({ mail: { ready: true, send: async m => outbox.push(m) },
    to: email, log: line => logs.push(line) });
  alert('admin_denied');
  alert('admin_denied');
  alert('rate_limited');
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(logs.length, 3);
  assert.equal(outbox.length, 2);
  assert.equal(outbox[0].to, email);
});

test('first sign-in to a test site relays the owner’s live factor challenge', async t => {
  const live = await start(t);
  const site = await start(t, { accountsFrom: live.base, adminEmails: [email] });
  const { token } = await live.api('signup', signup);
  const { secret } = await live.api('me/2fa/start', { password }, token);
  const step = Math.floor(Date.now() / 30000);
  const factor = totp(decode(secret), step);
  assert.equal((await live.api('me/2fa/confirm', { factor }, token)).enabled, true);
  assert.equal((await site.api('login', login)).status, 428);
  assert.equal(site.db.prepare('SELECT id FROM users WHERE email = ?').get(email), undefined);
  const signedIn = await site.api('login', { ...login, factor: totp(decode(secret), step + 1) });
  assert.equal(signedIn.status, 200);
  assert.equal((await site.api('me/2fa', undefined, signedIn.token)).enabled, false);
});
