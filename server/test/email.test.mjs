// Sign-up and password reset with emailed codes. Emails are captured instead of sent.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase, shownName } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

const outbox = [];
const mail = { ready: true, send: async message => { outbox.push(message); } };
let server, base;

before(async () => {
  const app = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), mail, attemptsPerMinute: 1000 });
  server = app.listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  base = `http://127.0.0.1:${server.address().port}`;
});
after(() => server.close());

async function api(method, path, { token, body } = {}) {
  const response = await fetch(base + path, {
    method, headers: { 'content-type': 'application/json', ...(token && { authorization: 'Bearer ' + token }) },
    ...(body && { body: JSON.stringify(body) }),
  });
  return { status: response.status, body: await response.json() };
}
const lastCodeTo = email => outbox.findLast(m => m.to === email)?.text.match(/Your code: (\d{6})/)?.[1];

test('sign-up needs the emailed code', async () => {
  const start = await api('POST', '/api/signup', { body: { email: 'New@Example.com', username: 'newbie', password: 'password123' } });
  assert.equal(start.status, 200);
  assert.deepEqual(start.body, { verify: true, email: 'new@example.com' });
  const code = lastCodeTo('new@example.com');
  assert.match(code, /^\d{6}$/);
  assert.match(outbox.at(-1).subject, new RegExp(code));
  assert.ok(outbox.at(-1).html.includes(code));

  // No account until the code is entered.
  assert.equal((await api('POST', '/api/login', { body: { login: 'newbie', password: 'password123' } })).status, 401);
  // Names don't have to be unique: someone else can sign up with the same one (each gets their own # number).
  assert.equal((await api('POST', '/api/signup', { body: { email: 'other@example.com', username: 'NEWBIE', password: 'password123' } })).status, 200);

  const wrong = code === '000000' ? '111111' : '000000';
  assert.equal((await api('POST', '/api/signup/verify', { body: { email: 'new@example.com', code: wrong } })).status, 400);
  const done = await api('POST', '/api/signup/verify', { body: { email: 'new@example.com', code: code.slice(0, 3) + ' ' + code.slice(3) } });
  assert.equal(done.status, 200);
  assert.equal(shownName(done.body.user.username), 'newbie');
  assert.equal((await api('GET', '/api/me', { token: done.body.token })).body.user.email, 'new@example.com');

  // The code can't be used twice, and the email is now taken.
  assert.equal((await api('POST', '/api/signup/verify', { body: { email: 'new@example.com', code } })).status, 400);
  assert.equal((await api('POST', '/api/signup', { body: { email: 'new@example.com', username: 'again', password: 'password123' } })).status, 409);
});

test('a code stops working after 5 wrong tries', async () => {
  await api('POST', '/api/signup', { body: { email: 'guess@example.com', username: 'guesser', password: 'password123' } });
  const code = lastCodeTo('guess@example.com');
  const wrong = code === '000000' ? '111111' : '000000';
  for (let i = 0; i < 5; i++) await api('POST', '/api/signup/verify', { body: { email: 'guess@example.com', code: wrong } });
  const late = await api('POST', '/api/signup/verify', { body: { email: 'guess@example.com', code } });
  assert.equal(late.status, 400);
  assert.match(late.body.error, /expired/);
  // Asking again sends a fresh code that works.
  await api('POST', '/api/signup', { body: { email: 'guess@example.com', username: 'guesser', password: 'password123' } });
  assert.equal((await api('POST', '/api/signup/verify', { body: { email: 'guess@example.com', code: lastCodeTo('guess@example.com') } })).status, 200);
});

test('forgotten password: code by email, new password, other sign-ins ended', async () => {
  await api('POST', '/api/signup', { body: { email: 'forgetful@example.com', username: 'forgetful', password: 'oldpassword1' } });
  const signedUp = await api('POST', '/api/signup/verify', { body: { email: 'forgetful@example.com', code: lastCodeTo('forgetful@example.com') } });
  const oldToken = signedUp.body.token;
  const b64 = n => Buffer.alloc(n, 7).toString('base64');
  const key = { publicKey: b64(32), privateKey: b64(60), salt: b64(16), iterations: 310000 };
  assert.equal((await api('PUT', '/api/me/keys', { token: oldToken, body: key })).status, 200);

  // Unknown emails get the same answer and no email.
  const before = outbox.length;
  assert.deepEqual((await api('POST', '/api/password/forgot', { body: { email: 'nobody@example.com' } })).body, { sent: true });
  assert.equal(outbox.length, before);

  await api('POST', '/api/password/forgot', { body: { email: 'Forgetful@example.com' } });
  const code = lastCodeTo('forgetful@example.com');
  assert.match(outbox.at(-1).subject, /reset code/);
  assert.equal((await api('POST', '/api/password/reset', { body: { email: 'forgetful@example.com', code, password: 'short' } })).status, 400);
  const reset = await api('POST', '/api/password/reset', { body: { email: 'forgetful@example.com', code, password: 'newpassword1' } });
  assert.equal(reset.status, 200);
  assert.ok(reset.body.token);
  // The encryption key was locked with the old password: it's gone, so the app makes a new one.
  assert.deepEqual((await api('GET', '/api/me/keys', { token: reset.body.token })).body, { key: null });

  assert.equal((await api('GET', '/api/me', { token: oldToken })).status, 401, 'old sign-in ended');
  assert.equal((await api('POST', '/api/login', { body: { login: 'forgetful', password: 'oldpassword1' } })).status, 401);
  assert.equal((await api('POST', '/api/login', { body: { login: 'forgetful', password: 'newpassword1' } })).status, 200);
  assert.equal((await api('POST', '/api/password/reset', { body: { email: 'forgetful@example.com', code, password: 'another123' } })).status, 400, 'code used up');
});

test('health says whether email is set up', async () => {
  assert.equal((await api('GET', '/api/health')).body.email, true);
});

test('concurrent resets consume a code only once', async () => {
  const email = 'once@example.com';
  await api('POST', '/api/signup', { body: { email, username: 'once', password: 'password123' } });
  await api('POST', '/api/signup/verify', { body: { email, code: lastCodeTo(email) } });
  await api('POST', '/api/password/forgot', { body: { email } });
  const body = { email, code: lastCodeTo(email), password: 'newpassword123' };
  const responses = await Promise.all([1, 2].map(() => api('POST', '/api/password/reset', { body })));
  assert.deepEqual(responses.map(r => r.status).sort(), [200, 400]);
  const winner = responses.find(r => r.status === 200);
  assert.equal((await api('GET', '/api/me', { token: winner.body.token })).status, 200);
});

test('early API errors also prevent caching and cross-site framing', async () => {
  const response = await fetch(base + '/API/login', {
    method: 'POST', headers: { 'content-type': 'application/json' }, body: '{',
  });
  assert.equal(response.status, 400);
  assert.equal(response.headers.get('cache-control'), 'no-store');
  assert.match(response.headers.get('content-security-policy'), /frame-ancestors 'none'/);
  assert.equal(response.headers.get('x-frame-options'), 'DENY');
  assert.equal(response.headers.get('x-content-type-options'), 'nosniff');
});

test('a failed resend leaves the last delivered sign-up or reset code usable', async t => {
  const email = 'resend@example.com';
  const body = { email, username: 'resend', password: 'a long password' };
  const send = mail.send;
  const offline = async () => { throw new Error('test mailbox offline'); };
  t.after(() => { mail.send = send; });
  assert.equal((await api('POST', '/api/signup', { body })).status, 200);
  mail.send = offline;
  assert.equal((await api('POST', '/api/signup', { body })).status, 502);
  const verify = await api('POST', '/api/signup/verify', { body: { email, code: lastCodeTo(email) } });
  assert.equal(verify.status, 200);

  mail.send = send;
  await api('POST', '/api/password/forgot', { body: { email } });
  mail.send = offline;
  const retry = await api('POST', '/api/password/forgot', { body: { email } });
  assert.deepEqual(retry.body, { sent: true });
  const reset = await api('POST', '/api/password/reset', { body: { email, code: lastCodeTo(email), password: 'another password' } });
  assert.equal(reset.status, 200);
});
