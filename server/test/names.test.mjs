// Names and # numbers: the same name can belong to several people, each with their own 4 digits (sam#4821); people
// are added as friends by the whole thing, can sign in with it, and can change their name.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { createApp } from '../app.mjs';
import { openDatabase, shownName } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

let server, base, db;
before(async () => {
  db = openDatabase(':memory:');
  server = createApp({ db, liveKit: liveKit({}), attemptsPerMinute: 1000 }).listen(0);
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
const signUp = (name, email) => api('POST', '/api/signup', { body: { email, username: name, password: 'password123' } });

test('two people can have the same name; each gets their own # number', async () => {
  const one = await signUp('sam', 'sam1@example.com');
  const two = await signUp('sam', 'sam2@example.com');
  assert.equal(one.status, 200);
  assert.equal(two.status, 200);
  assert.match(one.body.user.username, /^sam#\d{4}$/);
  assert.match(two.body.user.username, /^sam#\d{4}$/);
  assert.notEqual(one.body.user.username, two.body.user.username);
  assert.equal(shownName(one.body.user.username), 'sam');

  // Only the name doesn't say which Sam: sign in with the # number or the email.
  const bare = await api('POST', '/api/login', { body: { login: 'sam', password: 'password123' } });
  assert.equal(bare.status, 401);
  assert.match(bare.body.error, /More than one person is called sam/);
  const full = await api('POST', '/api/login', { body: { login: two.body.user.username, password: 'password123' } });
  assert.equal(full.status, 200);
  assert.equal(full.body.user.id, two.body.user.id);

  // Friends are added with the # number; the name alone asks for it.
  const asker = (await signUp('asker', 'asker@example.com')).body;
  const plain = await api('POST', '/api/friends', { token: asker.token, body: { username: 'sam' } });
  assert.equal(plain.status, 400);
  assert.match(plain.body.error, /# and 4 numbers/);
  const spaced = one.body.user.username.replace('#', ' # ');
  const sent = await api('POST', '/api/friends', { token: asker.token, body: { username: spaced } });
  assert.equal(sent.status, 200);
  assert.deepEqual(sent.body.outgoing.map(u => u.id), [one.body.user.id]);
  assert.equal(sent.body.message, 'Friend request sent to sam.');
});

test('changing your name keeps your # number when it can', async () => {
  const me = (await signUp('rena', 'rena@example.com')).body;
  const tag = me.user.username.slice(-4);
  const renamed = await api('PUT', '/api/me/name', { token: me.token, body: { name: 'Renata' } });
  assert.equal(renamed.status, 200);
  assert.equal(renamed.body.user.username, `Renata#${tag}`);
  assert.equal((await api('GET', '/api/me', { token: me.token })).body.user.username, `Renata#${tag}`);

  // Someone else already has that name with that number: a new number.
  const other = (await signUp('taken', 'taken@example.com')).body;
  db.prepare('UPDATE users SET username = ? WHERE id = ?').run(`taken#${tag}`, other.user.id);
  const moved = await api('PUT', '/api/me/name', { token: me.token, body: { name: 'TAKEN' } });
  assert.equal(moved.status, 200);
  assert.match(moved.body.user.username, /^TAKEN#\d{4}$/);
  assert.notEqual(moved.body.user.username.slice(-4), tag);

  assert.equal((await api('PUT', '/api/me/name', { token: me.token, body: { name: 'no spaces' } })).status, 400);
  assert.equal((await api('PUT', '/api/me/name', { token: me.token, body: { name: 'x' } })).status, 400);
  assert.equal((await api('PUT', '/api/me/name', { token: me.token, body: { name: 'hash#1234' } })).status, 400);
});

test('accounts from before get a # number when the server starts', () => {
  const dir = mkdtempSync(join(tmpdir(), 'names-'));
  try {
    let old = openDatabase(dir);
    old.prepare("INSERT INTO users (id, email, username, password, created_at) VALUES ('u1', 'old@example.com', 'oldie', 'x', 0)").run();
    old.close();
    old = openDatabase(dir);
    assert.match(old.prepare("SELECT username FROM users WHERE id = 'u1'").get().username, /^oldie#\d{4}$/);
    assert.equal(old.prepare("SELECT username FROM users WHERE id = 'deleted'").get().username, 'Deleted user');
    old.close();
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
