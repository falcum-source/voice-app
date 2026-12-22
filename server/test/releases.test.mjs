// Held releases (releases.mjs): a live release's app builds and update posts reach only the owners, admins and listed
// people until an owner greenlights it; then everyone. App review accounts never get held ones.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, mkdirSync, writeFileSync } from 'node:fs';
import { scryptSync, randomBytes } from 'node:crypto';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';
import { REVIEW_ACCOUNT } from '../review-account.mjs';

const hashOf = password => {
  const salt = randomBytes(16);
  return `scrypt$${salt.toString('base64url')}$${scryptSync(password, salt, 64).toString('base64url')}`;
};
const REVIEW_PASSWORD = 'test-review-password';
const sha = c => c.repeat(64);
// What everyone had before releases were held (the site's downloads/latest.json, as the deploy writes it).
const DISK = {
  version: '0.1.100', name: '0.1.20', build: 100,
  windows: { url: 'https://github.com/x/y/releases/download/v0.1.20/DestinovaSetup.exe', sha256: sha('a') },
  android: { version: '0.1.90', name: '0.1.19', build: 90, url: 'https://github.com/x/y/releases/download/v0.1.19/Destinova.apk', sha256: sha('b') },
};
const build = (n, file) => ({ version: `0.1.${n}`, name: `0.1.${n - 89}`, build: n,
  url: `https://github.com/x/y/releases/download/v0.1.${n - 89}/${file}-${n}.${file === 'Destinova' ? 'apk' : 'exe'}`, sha256: sha('c') });

let server, base, held, notes, db;
let owner, admin, listed, plain, reviewer, group, channel;
const call = (method, path, token, body, headers = {}) => fetch(base + path, {
  method, redirect: 'manual',
  headers: { 'content-type': 'application/json', ...(token && { authorization: `Bearer ${token}` }), ...headers },
  ...(body && { body: JSON.stringify(body) }),
});
const json = async (...args) => {
  const response = await call(...args);
  return { status: response.status, body: await response.json().catch(() => null) };
};
const signUp = async (email, username) =>
  (await json('POST', '/api/signup', null, { email, username, password: 'hunter2hunter2', acceptedTerms: true })).body;
const offered = async (token, platform = 'windows') => {
  const m = (await json('GET', '/downloads/latest.json', token)).body;
  return platform === 'windows' ? m.build : m.android.build;
};
const wait = () => new Promise(resolve => setTimeout(resolve, 80));
const posts = async (token, headers) => (await json('GET', `/api/channels/${channel}/messages`, token, null, headers)).body.messages
  .filter(m => m.kind === 'update').map(m => m.text.split('\n')[0]);
const unread = async (token, headers) => (await json('GET', `/api/groups/${group}`, token, null, headers)).body.group.channels
  .find(c => c.id === channel).unread;
const WEB = { 'user-agent': 'Mozilla/5.0' };
const WINDOWS = build => ({ 'x-platform': 'windows', 'x-app-build': String(build) });

before(async () => {
  const webDir = mkdtempSync(join(tmpdir(), 'web-'));
  writeFileSync(join(webDir, 'index.html'), '<html>site</html>');
  mkdirSync(join(webDir, 'downloads'));
  writeFileSync(join(webDir, 'downloads', 'latest.json'), JSON.stringify(DISK));
  writeFileSync(join(webDir, 'downloads', 'DestinovaSetup.exe'), 'old installer');
  held = null;
  notes = [];
  db = openDatabase(':memory:');
  server = createApp({ db, liveKit: liveKit({}), webDir, attemptsPerMinute: 1000, messagesPer10s: 1000,
    mail: { ready: false, trustTestOwners: true }, adminEmails: ['boss@example.com'],
    reviewAccount: { ...REVIEW_ACCOUNT, password: hashOf(REVIEW_PASSWORD) },
    heldApps: () => held, updateNotes: () => notes, updateNotesEveryMs: 20 }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  base = `http://127.0.0.1:${server.address().port}`;
  owner = (await signUp('boss@example.com', 'boss')).token;
  const a = await signUp('a@example.com', 'helper');
  admin = a.token;
  listed = (await signUp('l@example.com', 'listed')).token;
  plain = (await signUp('u@example.com', 'plain')).token;
  reviewer = (await json('POST', '/api/login', null, { login: 'applereview', password: REVIEW_PASSWORD })).body.token;
  assert.ok(reviewer);
  assert.equal((await call('POST', '/api/admin/admins', owner, { name: a.user.username })).status, 200);
  const made = (await json('POST', '/api/groups', owner, { name: 'News' })).body.group;
  group = made.id;
  for (const token of [admin, listed, plain, reviewer]) {
    assert.equal((await call('POST', '/api/groups/join', token, { code: made.inviteCode })).status, 200);
  }
  channel = (await json('POST', `/api/groups/${group}/channels`, owner, { name: 'updates', kind: 'updates' })).body.channel.id;
});
after(() => { server.closeAllConnections(); server.close(); });

test('with nothing held, everyone gets the downloads as they are on disk', async () => {
  const response = await call('GET', '/downloads/latest.json', owner);
  assert.deepEqual(await response.json(), DISK);
  assert.equal(await (await call('GET', '/downloads/DestinovaSetup.exe')).text(), 'old installer');
  const state = (await json('GET', '/api/admin/releases', owner)).body;
  assert.equal(state.canManage, true);
  assert.deepEqual(state.platforms.map(p => [p.platform, p.held]), [['web', false], ['windows', false], ['android', false], ['ios', false]]);
});

test('a held build is offered to the owners, admins and listed people only, never to reviewers', async () => {
  held = { windows: build(110, 'DestinovaSetup') };
  assert.equal(await offered(owner), 110);
  assert.equal(await offered(admin), 110);
  assert.equal(await offered(listed), 100);
  assert.equal(await offered(plain), 100);
  assert.equal(await offered(reviewer), 100);
  assert.equal(await offered(null), 100, 'apps that do not say who they are');
  assert.equal(await offered('not-a-token'), 100);
  // Android isn't held: everyone keeps what's on disk.
  assert.equal(await offered(owner, 'android'), 90);
  const answer = await call('GET', '/downloads/latest.json', admin);
  assert.equal(answer.headers.get('cache-control'), 'no-store');
  assert.match(answer.headers.get('vary'), /authorization/i);
  // The site's own download link stays the old one until it's greenlit.
  assert.equal(await (await call('GET', '/downloads/DestinovaSetup.exe')).text(), 'old installer');

  // Someone listed for Windows gets Windows' held build; Android's list doesn't count for Windows.
  assert.equal((await call('POST', '/api/admin/releases/android/people', owner, { name: 'listed' })).status, 200);
  assert.equal(await offered(listed), 100);
  assert.equal((await call('POST', '/api/admin/releases/windows/people', owner, { name: 'listed' })).status, 200);
  assert.equal(await offered(listed), 110);
  // Admins can't list people; reviewers can't be listed.
  assert.equal((await call('POST', '/api/admin/releases/windows/people', admin, { name: 'plain' })).status, 403);
  assert.equal((await call('POST', '/api/admin/releases/windows/people', owner, { name: 'applereview' })).status, 400);
  assert.equal(await offered(reviewer), 100);
});

test('only an owner greenlights; admins see the state; then everyone is offered it', async () => {
  assert.equal((await call('GET', '/api/admin/releases', plain)).status, 403);
  const seen = (await json('GET', '/api/admin/releases', admin)).body;
  assert.equal(seen.canManage, false);
  const windows = seen.platforms.find(p => p.platform === 'windows');
  assert.equal(windows.held, true);
  assert.equal(windows.build.build, 110);
  assert.equal(windows.released.build, 100);
  assert.deepEqual(windows.people.map(p => p.username.split('#')[0]), ['listed']);
  assert.equal((await call('POST', '/api/admin/releases/windows/greenlight', admin, { build: 110, notesId: null })).status, 403);
  assert.equal((await call('POST', '/api/admin/releases/windows/greenlight', plain, { build: 110, notesId: null })).status, 403);
  // What the owner saw must still be the newest: a newer build that came in meanwhile is not released unseen.
  assert.equal((await call('POST', '/api/admin/releases/windows/greenlight', owner, { build: 105, notesId: null })).status, 409);
  assert.equal(await offered(plain), 100);
  assert.equal((await call('POST', '/api/admin/releases/android/greenlight', owner, { build: null, notesId: null })).status, 400);

  const done = await json('POST', '/api/admin/releases/windows/greenlight', owner, { build: 110, notesId: null });
  assert.equal(done.status, 200);
  assert.equal(done.body.platforms.find(p => p.platform === 'windows').held, false);
  for (const token of [owner, plain, reviewer, null]) assert.equal(await offered(token), 110);
  // The site's own link now sends everyone the greenlit build.
  const link = await call('GET', '/downloads/DestinovaSetup.exe');
  assert.equal(link.status, 302);
  assert.equal(link.headers.get('location'), build(110, 'DestinovaSetup').url);

  // The next live release is held again, from the greenlit one.
  held = { windows: build(120, 'DestinovaSetup'), android: build(121, 'Destinova') };
  assert.equal(await offered(admin), 120);
  assert.equal(await offered(plain), 110);
  assert.equal(await offered(admin, 'android'), 121);
  assert.equal(await offered(plain, 'android'), 90);
  assert.equal((await call('GET', '/downloads/Destinova.apk')).status, 404, 'not greenlit: the copy on disk (none here)');
});

test('held update posts are shown to insiders only until greenlit, then to everyone as new', async () => {
  notes = [
    { id: 'n1', version: '0.1.31', text: '## Added\n- Web thing', platform: 'web', held: true },
    { id: 'n1', version: '0.1.31', text: '## Added\n- App thing', platform: 'windows', build: 120, held: true },
    { id: 'old', version: '0.1.30', text: 'Old', platform: 'android', build: 90 },
  ];
  await wait();
  // The owner, an admin and a person listed for Windows see their platform's held post; others don't, nor reviewers.
  assert.deepEqual(await posts(owner, WEB), ['Destinova 0.1.31 on the web']);
  assert.deepEqual(await posts(admin, WINDOWS(120)), ['Destinova 0.1.31 for Windows']);
  assert.deepEqual(await posts(listed, WINDOWS(120)), ['Destinova 0.1.31 for Windows']);
  assert.deepEqual(await posts(listed, WEB), [], 'listed for Windows only');
  assert.deepEqual(await posts(plain, WEB), []);
  assert.deepEqual(await posts(plain, WINDOWS(120)), []);
  assert.deepEqual(await posts(reviewer, WEB), []);
  assert.equal(await unread(plain, WEB), 0);
  // Someone reads the channel meanwhile (it's empty for them).
  assert.equal((await call('POST', `/api/channels/${channel}/read`, plain, {}, WEB)).status, 200);
  await call('PUT', `/api/channels/${channel}/follow`, plain, { follow: true });

  const seen = (await json('GET', '/api/admin/releases', owner)).body.platforms;
  assert.deepEqual(seen.find(p => p.platform === 'web').notes, { id: 'n1', version: '0.1.31', held: true, text: '## Added\n- Web thing' });
  assert.equal(seen.find(p => p.platform === 'android').notes.held, false);
  assert.equal((await call('POST', '/api/admin/releases/web/greenlight', owner, { build: null, notesId: 'n1' })).status, 200);
  // Out for everyone, and new (unread, counted for followers) even for those who read the channel before.
  assert.deepEqual(await posts(plain, WEB), ['Destinova 0.1.31 on the web']);
  assert.deepEqual(await posts(reviewer, WEB), ['Destinova 0.1.31 on the web']);
  assert.equal(await unread(plain, WEB), 1);
  assert.equal((await json('GET', '/api/groups', plain, null, WEB)).body.groups.find(g => g.id === group).updates, 1);
  assert.deepEqual(await posts(owner, WEB), ['Destinova 0.1.31 on the web'], 'insiders see it once');
  // Windows is still held: its post and its build.
  assert.deepEqual(await posts(plain, WINDOWS(120)), []);
  assert.equal(await offered(plain), 110);
  // Greenlighting Windows puts out both, and the same notes in a later build aren't held again.
  assert.equal((await call('POST', '/api/admin/releases/windows/greenlight', owner, { build: 120, notesId: 'n1' })).status, 200);
  assert.deepEqual(await posts(plain, WINDOWS(120)), ['Destinova 0.1.31 for Windows']);
  assert.equal(await offered(plain), 120);
  notes = [...notes, { id: 'n2', version: '0.1.32', text: 'iOS', platform: 'ios', build: 130, held: true }];
  await wait();
  assert.deepEqual(await posts(plain, { 'x-platform': 'ios', 'x-app-build': '130' }), []);
  assert.deepEqual(await posts(admin, { 'x-platform': 'ios', 'x-app-build': '130' }), ['Destinova 0.1.32 for iOS']);
  // A later build of the same, still held version with changed notes replaces the held post instead of adding one.
  notes = [...notes, { id: 'n2b', version: '0.1.32', text: 'iOS, more', platform: 'ios', build: 131, held: true }];
  await wait();
  assert.deepEqual(await posts(admin, { 'x-platform': 'ios', 'x-app-build': '131' }), ['Destinova 0.1.32 for iOS']);
  // A test site's notes (not held) go to everyone at once, as before.
  notes = [...notes, { id: 'n3', version: '0.1.33', text: 'Test', platform: 'android', build: 91 }];
  await wait();
  assert.deepEqual(await posts(plain, { 'x-platform': 'android', 'x-app-build': '91' }), ['Destinova 0.1.30 for Android', 'Destinova 0.1.33 for Android']);
});

test('edited notes for a version that is already out replace its post, for testers at once and for everyone at the greenlight', async () => {
  const texts = async (user, headers) => (await json('GET', `/api/channels/${channel}/messages`, user, null, headers)).body.messages
    .filter(m => m.kind === 'update' && m.text.startsWith('Destinova 0.1.40 ')).map(m => m.text.split('\n').at(-1));
  const windows = (id, text, build, held) => ({ id, version: '0.1.40', text, platform: 'windows', build, held });
  const greenlight = (build, notesId) => call('POST', '/api/admin/releases/windows/greenlight', owner, { build, notesId });
  held = { windows: build(140, 'DestinovaSetup') };
  notes = [windows('e1', 'First', 140, true)];
  await wait();
  assert.equal((await greenlight(140, 'e1')).status, 200);
  assert.deepEqual(await texts(plain, WINDOWS(140)), ['First']);

  // Another build of it, held: whoever has the edited notes no longer sees the first ones; everyone else still does.
  held = { windows: build(141, 'DestinovaSetup') };
  notes = [windows('e2', 'Edited', 141, true)];
  await wait();
  assert.deepEqual(await texts(owner, WINDOWS(141)), ['Edited']);
  assert.deepEqual(await texts(listed, WINDOWS(141)), ['Edited']);
  assert.deepEqual(await texts(plain, WINDOWS(140)), ['First']);
  // Edited once more before the greenlight.
  held = { windows: build(142, 'DestinovaSetup') };
  notes = [windows('e3', 'Edited again', 142, true)];
  await wait();
  assert.deepEqual(await texts(owner, WINDOWS(142)), ['Edited again']);
  assert.deepEqual(await texts(plain, WINDOWS(140)), ['First']);
  assert.equal((await greenlight(142, 'e3')).status, 200);
  for (const user of [owner, listed, plain, reviewer]) assert.deepEqual(await texts(user, WINDOWS(142)), ['Edited again']);

  // Both posts from before edited notes replaced a released one: the older goes by itself, other versions stay.
  const others = (await posts(owner, WINDOWS(142))).filter(line => !line.includes('0.1.40'));
  db.prepare(`INSERT INTO messages (id, channel_id, user_id, text, created_at, kind, platform, build, held)
    SELECT 'dup', channel_id, user_id, replace(text, 'Edited again', 'Newest'), created_at, kind, platform, build, 1
    FROM messages WHERE text LIKE '%Edited again' AND deleted = 0`).run();
  await wait();
  assert.deepEqual(await texts(owner, WINDOWS(142)), ['Newest']);
  assert.deepEqual(await texts(plain, WINDOWS(142)), ['Edited again']);
  assert.ok(others.length > 0);
  assert.deepEqual((await posts(owner, WINDOWS(142))).filter(line => !line.includes('0.1.40')), others);
});
