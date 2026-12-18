// Feature switches (features.mjs): who gets a feature in each state, and that only an owner changes them.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { scryptSync, randomBytes } from 'node:crypto';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';
import { REVIEW_ACCOUNT } from '../review-account.mjs';
import { createFeatures, FEATURES } from '../features.mjs';

const hashOf = password => {
  const salt = randomBytes(16);
  return `scrypt$${salt.toString('base64url')}$${scryptSync(password, salt, 64).toString('base64url')}`;
};
const REVIEW_PASSWORD = 'test-review-password';
const SWITCHES = [
  { key: 'new-thing', name: 'New thing', description: 'A test feature.' },
  { key: 'other-thing', name: 'Other thing', description: 'Another one.' },
];

let server, base, db;
const call = (method, path, token, body) => fetch(base + path, {
  method,
  headers: { 'content-type': 'application/json', ...(token && { authorization: `Bearer ${token}` }) },
  ...(body && { body: JSON.stringify(body) }),
});
const json = async (...args) => {
  const response = await call(...args);
  return { status: response.status, body: await response.json().catch(() => null) };
};
const signUp = async (email, username) =>
  (await json('POST', '/api/signup', null, { email, username, password: 'hunter2hunter2', acceptedTerms: true })).body;
const mine = async token => (await json('GET', '/api/me', token)).body.features;

let owner, admin, listed, user, reviewer;
before(async () => {
  db = openDatabase(':memory:');
  server = createApp({ db, liveKit: liveKit({}), attemptsPerMinute: 1000, mail: { ready: false, trustTestOwners: true },
    adminEmails: ['boss@example.com'], reviewAccount: { ...REVIEW_ACCOUNT, password: hashOf(REVIEW_PASSWORD) },
    features: SWITCHES }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  base = `http://127.0.0.1:${server.address().port}`;
  owner = (await signUp('boss@example.com', 'boss')).token;
  const a = await signUp('a@example.com', 'helper');
  admin = a.token;
  listed = (await signUp('l@example.com', 'listed')).token;
  user = (await signUp('u@example.com', 'plain')).token;
  reviewer = (await json('POST', '/api/login', null, { login: 'applereview', password: REVIEW_PASSWORD })).body.token;
  assert.ok(reviewer);
  assert.equal((await call('POST', '/api/admin/admins', owner, { name: a.user.username })).status, 200);
});
after(() => { server.closeAllConnections(); server.close(); });

test('the shipped list is well formed', () => {
  const seen = new Set();
  for (const f of FEATURES) {
    assert.match(f.key, /^[a-z0-9][a-z0-9-]{0,47}$/);
    assert.ok(!seen.has(f.key));
    seen.add(f.key);
    assert.ok(f.name && typeof f.description === 'string');
  }
  assert.throws(() => createFeatures({ db: openDatabase(':memory:'), features: [{ key: 'Bad Key' }] }));
  assert.throws(() => createFeatures({ db: openDatabase(':memory:'), features: [{ key: 'a' }, { key: 'a' }] }));
});

test('a new switch is on for the owners and admins only', async () => {
  assert.deepEqual(await mine(owner), ['new-thing', 'other-thing']);
  assert.deepEqual(await mine(admin), ['new-thing', 'other-thing']);
  assert.deepEqual(await mine(listed), []);
  assert.deepEqual(await mine(user), []);
  assert.deepEqual(await mine(reviewer), []);
  assert.deepEqual((await json('GET', '/api/features', user)).body, { features: [] });
  assert.equal((await call('GET', '/api/features')).status, 401);
});

test('only an owner changes a switch; admins see the list, others do not', async () => {
  const seen = await json('GET', '/api/admin/features', admin);
  assert.equal(seen.status, 200);
  assert.equal(seen.body.canManage, false);
  assert.deepEqual(seen.body.features.map(f => [f.key, f.state]), [['new-thing', 'testers'], ['other-thing', 'testers']]);
  assert.equal((await json('GET', '/api/admin/features', owner)).body.canManage, true);
  assert.equal((await call('GET', '/api/admin/features', user)).status, 403);
  assert.equal((await call('GET', '/api/admin/features', reviewer)).status, 403);

  for (const token of [admin, user, reviewer]) {
    assert.equal((await call('PUT', '/api/admin/features/new-thing', token, { state: 'everyone' })).status, 403);
    assert.equal((await call('POST', '/api/admin/features/new-thing/people', token, { name: 'listed' })).status, 403);
  }
  assert.equal((await call('PUT', '/api/admin/features/nope', owner, { state: 'everyone' })).status, 404);
  assert.equal((await call('PUT', '/api/admin/features/new-thing', owner, { state: 'maybe' })).status, 400);
  assert.equal((await call('POST', '/api/admin/features/new-thing/people', owner, { name: 'nobody' })).status, 404);
  assert.deepEqual(await mine(user), []);
});

test('listed people get a testers switch; the review accounts never do', async () => {
  const added = await json('POST', '/api/admin/features/new-thing/people', owner, { name: 'listed' });
  assert.equal(added.status, 200);
  const people = added.body.features.find(f => f.key === 'new-thing').people;
  assert.equal(people.length, 1);
  assert.match(people[0].username, /^listed#\d{4}$/);
  assert.deepEqual(await mine(listed), ['new-thing']);
  assert.deepEqual(await mine(user), []);

  // A review account can't be listed, and even made an admin it only gets what's on for everyone.
  assert.equal((await call('POST', '/api/admin/features/new-thing/people', owner, { name: 'applereview' })).status, 400);
  assert.equal((await call('POST', '/api/admin/admins', owner, { name: 'applereview' })).status, 200);
  assert.deepEqual(await mine(reviewer), []);
  const reviewerId = db.prepare('SELECT id FROM users WHERE email = ?').get(REVIEW_ACCOUNT.email).id;
  db.prepare('INSERT INTO feature_flag_people (key, user_id) VALUES (?, ?)').run('other-thing', reviewerId);
  assert.deepEqual(await mine(reviewer), []);
  db.prepare('DELETE FROM feature_flag_people WHERE user_id = ?').run(reviewerId);
  await call('DELETE', `/api/admin/admins/${reviewerId}`, owner);

  const listedId = people[0].id;
  const removed = await json('DELETE', `/api/admin/features/new-thing/people/${listedId}`, owner);
  assert.deepEqual(removed.body.features.find(f => f.key === 'new-thing').people, []);
  assert.deepEqual(await mine(listed), []);
});

test('everyone and off apply to all, review accounts included', async () => {
  await call('POST', '/api/admin/features/other-thing/people', owner, { name: 'listed' });
  assert.equal((await call('PUT', '/api/admin/features/new-thing', owner, { state: 'everyone' })).status, 200);
  for (const token of [owner, admin, listed, user, reviewer]) assert.ok((await mine(token)).includes('new-thing'));

  assert.equal((await call('PUT', '/api/admin/features/other-thing', owner, { state: 'off' })).status, 200);
  for (const token of [owner, admin, listed, user, reviewer]) assert.ok(!(await mine(token)).includes('other-thing'));
  // The people stay listed for when it's back on testers.
  await call('PUT', '/api/admin/features/other-thing', owner, { state: 'testers' });
  assert.deepEqual(await mine(listed), ['new-thing', 'other-thing']);
  assert.deepEqual(await mine(reviewer), ['new-thing']);
});

test('switches kept for keys no longer declared are ignored', async () => {
  db.prepare("INSERT INTO feature_flags (key, state, updated_at) VALUES ('gone', 'everyone', 0)").run();
  assert.ok(!(await mine(user)).includes('gone'));
  assert.ok(!(await json('GET', '/api/admin/features', owner)).body.features.some(f => f.key === 'gone'));
});
