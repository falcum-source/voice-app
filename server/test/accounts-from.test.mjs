// The test site lets the admins sign in with their live account: the live site checks it, and the same account is made.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase, shownName } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

let live, testSite, liveBase, testBase;
before(async () => {
  live = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), attemptsPerMinute: 1000 }).listen(0);
  await new Promise(resolve => live.once('listening', resolve));
  liveBase = `http://127.0.0.1:${live.address().port}`;
  testSite = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), attemptsPerMinute: 1000, accountsFrom: liveBase, adminEmails: ['ana@example.com', 'ben@example.com'] }).listen(0);
  await new Promise(resolve => testSite.once('listening', resolve));
  testBase = `http://127.0.0.1:${testSite.address().port}`;
});
after(() => { for (const s of [live, testSite]) { s.closeAllConnections(); s.close(); } });

async function api(base, method, path, { token, body } = {}) {
  const response = await fetch(base + path, {
    method, headers: { 'content-type': 'application/json', ...(token && { authorization: 'Bearer ' + token }) },
    ...(body && { body: JSON.stringify(body) }),
  });
  return { status: response.status, body: await response.json() };
}

test('an admin’s live account can sign in on the test site, and only with the right password', async () => {
  await api(liveBase, 'POST', '/api/signup', { body: { email: 'ana@example.com', username: 'ana', password: 'password123' } });

  assert.equal((await api(testBase, 'POST', '/api/login', { body: { login: 'ana', password: 'wrong-password' } })).status, 401);
  assert.equal((await api(testBase, 'POST', '/api/login', { body: { login: 'nobody', password: 'password123' } })).status, 401);

  const first = await api(testBase, 'POST', '/api/login', { body: { login: 'ana', password: 'password123' } });
  assert.equal(first.status, 200);
  assert.equal(shownName(first.body.user.username), 'ana');
  const me = await api(testBase, 'GET', '/api/me', { token: first.body.token });
  assert.equal(me.body.user.email, 'ana@example.com');

  // Now it's an account of the test site's own: signing in by email works there too.
  assert.equal((await api(testBase, 'POST', '/api/login', { body: { login: 'ana@example.com', password: 'password123' } })).status, 200);

  // A test-site account with the same name isn't overwritten.
  await api(liveBase, 'POST', '/api/signup', { body: { email: 'ben@example.com', username: 'ben', password: 'password123' } });
  await api(testBase, 'POST', '/api/signup', { body: { email: 'other@example.com', username: 'ben', password: 'different123' } });
  assert.equal((await api(testBase, 'POST', '/api/login', { body: { login: 'ben', password: 'password123' } })).status, 401);
  // Names don't have to be unique: the live Ben comes over as another ben, with his own # number.
  const liveBen = await api(testBase, 'POST', '/api/login', { body: { login: 'ben@example.com', password: 'password123' } });
  assert.equal(liveBen.status, 200);
  assert.equal(shownName(liveBen.body.user.username), 'ben');
  assert.equal((await api(testBase, 'POST', '/api/login', { body: { login: liveBen.body.user.username, password: 'password123' } })).status, 200);
  assert.equal((await api(testBase, 'POST', '/api/login', { body: { login: 'ben', password: 'password123' } })).status, 401);
});

test('other live accounts don’t come over to the test site', async () => {
  await api(liveBase, 'POST', '/api/signup', { body: { email: 'cleo@example.com', username: 'cleo', password: 'password123' } });
  const answer = await api(testBase, 'POST', '/api/login', { body: { login: 'cleo', password: 'password123' } });
  assert.equal(answer.status, 403);
  assert.equal((await api(testBase, 'POST', '/api/signup', { body: { email: 'cleo@example.com', username: 'cleo', password: 'password123' } })).status, 200);
});

test('without mail, signup cannot claim a reserved owner address', async () => {
  const site = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), adminEmails: ['owner@example.com'] }).listen(0);
  try {
    await new Promise(resolve => site.once('listening', resolve));
    const base = `http://127.0.0.1:${site.address().port}`;
    const body = { email: ' Owner@Example.com ', username: 'owner', password: 'password123' };
    assert.equal((await api(base, 'POST', '/api/signup', { body })).status, 403);
    assert.equal((await api(base, 'POST', '/api/signup', { body: { ...body, email: 'other@example.com' } })).status, 200);
  } finally {
    site.closeAllConnections();
    site.close();
  }
});
