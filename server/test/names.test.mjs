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

test('you can pick the 4 numbers after your name when nobody has them', async () => {
  const me = (await signUp('picker', 'picker@example.com')).body;
  const picked = await api('PUT', '/api/me/name', { token: me.token, body: { name: 'picker', tag: '0042' } });
  assert.equal(picked.status, 200);
  assert.equal(picked.body.user.username, 'picker#0042');

  const other = (await signUp('picker', 'picker2@example.com')).body;
  assert.equal((await api('PUT', '/api/me/name', { token: other.token, body: { name: 'picker', tag: '0042' } })).status, 409);
  assert.equal((await api('PUT', '/api/me/name', { token: other.token, body: { name: 'picker', tag: '42' } })).status, 400);
  assert.equal((await api('PUT', '/api/me/name', { token: other.token, body: { name: 'picker', tag: '0000' } })).status, 400);
});

test('a display name shows for you everywhere people are named, and can be cleared', async () => {
  const me = (await signUp('shown', 'shown@example.com')).body;
  const friend = (await signUp('watcher', 'watcher@example.com')).body;
  await api('POST', '/api/friends', { token: friend.token, body: { username: me.user.username } });
  await api('POST', `/api/friends/${friend.user.id}/accept`, { token: me.token });

  const set = await api('PUT', '/api/me/display-name', { token: me.token, body: { displayName: '  Shown ​ One ✦ ' } });
  assert.equal(set.status, 200);
  assert.equal(set.body.user.displayName, 'Shown One ✦');
  assert.equal(set.body.user.username, me.user.username);
  assert.equal((await api('GET', '/api/me', { token: me.token })).body.user.displayName, 'Shown One ✦');
  const friends = (await api('GET', '/api/friends', { token: friend.token })).body;
  assert.equal(friends.friends.find(f => f.id === me.user.id).displayName, 'Shown One ✦');

  // Words the server writes use it too: the DM's title.
  const dm = await api('POST', '/api/dms', { token: friend.token, body: { userIds: [me.user.id] } });
  assert.equal(dm.status, 200);
  assert.equal(dm.body.dm.title, 'Shown One ✦');

  // It follows a change of username.
  await api('PUT', '/api/me/name', { token: me.token, body: { name: 'shown2' } });
  assert.equal((await api('GET', '/api/friends', { token: friend.token })).body.friends.find(f => f.id === me.user.id).displayName, 'Shown One ✦');

  assert.equal((await api('PUT', '/api/me/display-name', { token: me.token, body: { displayName: 'x'.repeat(33) } })).status, 400);
  const cleared = await api('PUT', '/api/me/display-name', { token: me.token, body: { displayName: '   ' } });
  assert.equal(cleared.status, 200);
  assert.equal(cleared.body.user.displayName, undefined);
  assert.equal((await api('GET', '/api/friends', { token: friend.token })).body.friends.find(f => f.id === me.user.id).displayName, undefined);
});

test('a name font goes with the name wherever the server names someone', async () => {
  const me = (await signUp('fonty', 'fonty@example.com')).body;
  const friend = (await signUp('fontfriend', 'fontfriend@example.com')).body;
  assert.equal((await api('PUT', '/api/me/name-font', { token: me.token, body: { nameFont: 'comic' } })).status, 400);
  const set = await api('PUT', '/api/me/name-font', { token: me.token, body: { nameFont: 'pacifico' } });
  assert.equal(set.status, 200);
  assert.equal(set.body.user.nameFont, 'pacifico');
  // Someone else sees it with the name too (here: in their friend request).
  const sent = await api('POST', '/api/friends', { token: friend.token, body: { username: me.user.username } });
  assert.equal(sent.body.outgoing.find(u => u.id === me.user.id).nameFont, 'pacifico');
  // Null goes back to the app's own font.
  const cleared = await api('PUT', '/api/me/name-font', { token: me.token, body: { nameFont: null } });
  assert.equal(cleared.status, 200);
  assert.equal(cleared.body.user.nameFont, undefined);
});

test('reusing a renamed handle does not inherit the previous display name or font', async () => {
  const a = (await signUp('reuse', 'reuse@example.com')).body;
  const b = (await signUp('otherreuse', 'otherreuse@example.com')).body;
  const update = (token, path, body) => api('PUT', '/api/me/' + path, { token, body });
  await update(a.token, 'display-name', { displayName: 'First User' });
  await update(a.token, 'name-font', { nameFont: 'pacifico' });
  const changed = await update(a.token, 'name', { name: 'newreuse' });
  assert.equal(changed.body.user.displayName, 'First User');
  assert.equal(changed.body.user.nameFont, 'pacifico');
  const reused = await update(b.token, 'name', { name: 'reuse', tag: a.user.username.slice(-4) });
  assert.equal(reused.body.user.username, a.user.username);
  assert.equal(reused.body.user.displayName, undefined);
  assert.equal(reused.body.user.nameFont, undefined);
});
