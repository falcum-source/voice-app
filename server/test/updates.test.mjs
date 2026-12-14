// Updates channels: the newest update's notes are posted in each one once (chat.mjs shareUpdate).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase, shownName } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

async function start(db, updateNotes) {
  const server = createApp({ db, liveKit: liveKit({}), attemptsPerMinute: 1000, messagesPer10s: 1000, updateNotes, mail: { ready: false, trustTestOwners: true }, adminEmails: ['upd@example.com'] }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  const base = `http://127.0.0.1:${server.address().port}`;
  const api = async (method, path, { token, body } = {}) => {
    const response = await fetch(base + path, {
      method, headers: { 'content-type': 'application/json', ...(token && { authorization: 'Bearer ' + token }) },
      ...(body && { body: JSON.stringify(body) }),
    });
    return { status: response.status, body: await response.json().catch(() => ({})) };
  };
  return { api, stop: () => { server.closeAllConnections(); server.close(); } };
}

test('an update is posted once in every updates channel, and a new update after a restart', async () => {
  const db = openDatabase(':memory:');
  const first = { id: 'one', version: '0.1.300', text: '## Added\n- Tickets' };
  let s = await start(db, first);
  const ana = (await s.api('POST', '/api/signup', { body: { email: 'upd@example.com', username: 'updana', password: 'password123' } })).body;
  const ben = (await s.api('POST', '/api/signup', { body: { email: 'updb@example.com', username: 'updben', password: 'password123' } })).body;
  const group = (await s.api('POST', '/api/groups', { token: ana.token, body: { name: 'News' } })).body.group;
  await s.api('POST', '/api/groups/join', { token: ben.token, body: { code: group.inviteCode } });
  // Only Destinova's admins can make one, even in their own server.
  const bens = (await s.api('POST', '/api/groups', { token: ben.token, body: { name: 'Mine' } })).body.group;
  assert.equal((await s.api('POST', `/api/groups/${bens.id}/channels`, { token: ben.token, body: { name: 'updates', kind: 'updates' } })).status, 403);
  const channel = (await s.api('POST', `/api/groups/${group.id}/channels`, { token: ana.token, body: { name: 'updates', kind: 'updates' } })).body.channel.id;
  const posts = async () => (await s.api('GET', `/api/channels/${channel}/messages`, { token: ben.token })).body.messages.filter(m => m.kind === 'update');

  // A new updates channel gets the newest notes at once; only moderators can write in it.
  assert.deepEqual((await posts()).map(m => [shownName(m.username), m.text]), [['updana', 'Destinova 0.1.300\n\n## Added\n- Tickets']]);
  assert.equal((await s.api('POST', `/api/channels/${channel}/messages`, { token: ben.token, body: { text: 'hi' } })).status, 403);
  // Nobody is asked yet; following counts an unread update once, and reading it clears it.
  const channelOf = async () => (await s.api('GET', `/api/groups/${group.id}`, { token: ben.token })).body.group.channels.find(c => c.id === channel);
  const updatesFor = async () => (await s.api('GET', '/api/groups', { token: ben.token })).body.groups.find(g => g.id === group.id).updates ?? 0;
  assert.equal((await channelOf()).follow, null);
  assert.equal(await updatesFor(), 0);
  assert.equal((await s.api('PUT', `/api/channels/${channel}/follow`, { token: ben.token, body: { follow: true } })).status, 200);
  assert.equal((await channelOf()).follow, true);
  assert.equal(await updatesFor(), 1);
  await s.api('POST', `/api/channels/${channel}/read`, { token: ben.token, body: {} });
  assert.equal(await updatesFor(), 0);
  // The notes are posted in the owner's name, but they're news to the owner too: unread, and counted when following.
  const anaChannel = async () => (await s.api('GET', `/api/groups/${group.id}`, { token: ana.token })).body.group.channels.find(c => c.id === channel);
  assert.ok((await anaChannel()).unread > 0);
  await s.api('PUT', `/api/channels/${channel}/follow`, { token: ana.token, body: { follow: true } });
  assert.equal((await s.api('GET', '/api/groups', { token: ana.token })).body.groups.find(g => g.id === group.id).updates, 1);
  s.stop();

  // Restarting with the same notes doesn't post them again; new notes are posted.
  s = await start(db, first);
  assert.equal((await posts()).length, 1);
  s.stop();
  s = await start(db, { id: 'two', version: '0.1.301', text: '## Fixed\n- Crash' });
  assert.deepEqual((await posts()).map(m => m.text), ['Destinova 0.1.300\n\n## Added\n- Tickets', 'Destinova 0.1.301\n\n## Fixed\n- Crash']);
  assert.equal(await updatesFor(), 1);
  // A third update while the second is unread doesn't count twice (no second notification).
  s.stop();
  s = await start(db, { id: 'three', version: '0.1.302', text: 'More' });
  assert.equal(await updatesFor(), 1);
  await s.api('PUT', `/api/channels/${channel}/follow`, { token: ben.token, body: { follow: false } });
  assert.equal(await updatesFor(), 0);
  s.stop();
});

test('each platform gets its own post, once its build is out, and notes already posted whole are not posted again', async () => {
  const db = openDatabase(':memory:');
  // What the deploy has recorded so far (update-builds.json, see server.mjs): read again every few milliseconds here.
  let builds = [{ id: 'old', version: '0.1.4', text: 'Old' }];
  const server = createApp({ db, liveKit: liveKit({}), attemptsPerMinute: 1000, messagesPer10s: 1000, updateNotes: () => builds,
    updateNotesEveryMs: 20, mail: { ready: false, trustTestOwners: true }, adminEmails: ['plat@example.com'] }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  const base = `http://127.0.0.1:${server.address().port}`;
  const api = async (method, path, { token, body } = {}) => {
    const response = await fetch(base + path, {
      method, headers: { 'content-type': 'application/json', ...(token && { authorization: 'Bearer ' + token }) },
      ...(body && { body: JSON.stringify(body) }),
    });
    return { status: response.status, body: await response.json().catch(() => ({})) };
  };
  const wait = () => new Promise(resolve => setTimeout(resolve, 80));
  const ana = (await api('POST', '/api/signup', { body: { email: 'plat@example.com', username: 'platana', password: 'password123' } })).body;
  const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'News' } })).body.group;
  const channel = (await api('POST', `/api/groups/${group.id}/channels`, { token: ana.token, body: { name: 'updates', kind: 'updates' } })).body.channel.id;
  const posts = async () => (await api('GET', `/api/channels/${channel}/messages`, { token: ana.token })).body.messages
    .filter(m => m.kind === 'update').map(m => m.text.split('\n')[0]);
  assert.deepEqual(await posts(), ['Destinova 0.1.4']);

  // Notes already posted as one post (before builds were posted per platform) aren't posted again per platform.
  builds = [{ id: 'old', version: '0.1.4', text: 'Old', platform: 'web' }, { id: 'old', version: '0.1.4', text: 'Old', platform: 'windows' }];
  await wait();
  assert.deepEqual(await posts(), ['Destinova 0.1.4']);

  // New notes: the website's build is out first, then Windows and Android, then the iPhone, each in its own post.
  const notes = { id: 'new', text: '## Added\n- Videos' };
  builds = [{ ...notes, version: '0.1.5-test.9', platform: 'web' }, { id: 'old', version: '0.1.4', text: 'Old', platform: 'windows' }];
  await wait();
  assert.deepEqual(await posts(), ['Destinova 0.1.4', 'Destinova 0.1.5-test.9 on the web']);
  builds = ['web', 'windows', 'android'].map(platform => ({ ...notes, version: '0.1.5-test.9', platform }));
  await wait();
  builds.push({ ...notes, version: '0.1.5', platform: 'ios' });
  await wait();
  await wait();
  assert.deepEqual(await posts(), ['Destinova 0.1.4', 'Destinova 0.1.5-test.9 on the web', 'Destinova 0.1.5-test.9 for Windows',
    'Destinova 0.1.5-test.9 for Android', 'Destinova 0.1.5 for iOS']);

  // Each app only sees the post for its own build (and posts not for one platform); an older app that doesn't say
  // which it is sees them all. The same for what's unread.
  const seen = async (platform, headers = { 'x-platform': platform }) => (await (await fetch(`${base}/api/channels/${channel}/messages`,
    { headers: { authorization: 'Bearer ' + ana.token, ...headers } })).json()).messages.filter(m => m.kind === 'update').map(m => m.text.split('\n')[0]);
  assert.deepEqual(await seen('windows'), ['Destinova 0.1.4', 'Destinova 0.1.5-test.9 for Windows']);
  assert.deepEqual(await seen('ios'), ['Destinova 0.1.4', 'Destinova 0.1.5 for iOS']);
  assert.deepEqual(await seen('web', { 'user-agent': 'Mozilla/5.0' }), ['Destinova 0.1.4', 'Destinova 0.1.5-test.9 on the web']);
  const unread = async platform => (await (await fetch(`${base}/api/groups/${group.id}`,
    { headers: { authorization: 'Bearer ' + ana.token, 'x-platform': platform } })).json()).group.channels.find(c => c.id === channel).unread;
  assert.equal(await unread('android'), 2);
  assert.equal(await unread('macos'), 5);
  server.closeAllConnections(); server.close();
});

test("an app's update post only reaches apps that have that build, with its unread count; the website's reaches all", async () => {
  const db = openDatabase(':memory:');
  const builds = [{ id: 'b', version: '0.1.6', text: 'New', platform: 'ios', build: 500 },
    { id: 'b', version: '0.1.6', text: 'New', platform: 'web', build: 500 }];
  const server = createApp({ db, liveKit: liveKit({}), attemptsPerMinute: 1000, messagesPer10s: 1000, updateNotes: () => builds,
    mail: { ready: false, trustTestOwners: true }, adminEmails: ['bld@example.com'] }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  const base = `http://127.0.0.1:${server.address().port}`;
  const call = async (path, { token, body, headers = {} } = {}) => (await fetch(base + path, {
    method: body ? 'POST' : 'GET',
    headers: { 'content-type': 'application/json', ...(token && { authorization: 'Bearer ' + token }), ...headers },
    ...(body && { body: JSON.stringify(body) }),
  })).json();
  const ana = await call('/api/signup', { body: { email: 'bld@example.com', username: 'bldana', password: 'password123' } });
  const group = (await call('/api/groups', { token: ana.token, body: { name: 'News' } })).group;
  const channel = (await call(`/api/groups/${group.id}/channels`, { token: ana.token, body: { name: 'updates', kind: 'updates' } })).channel.id;
  const seen = async headers => (await call(`/api/channels/${channel}/messages`, { token: ana.token, headers })).messages
    .filter(m => m.kind === 'update').map(m => m.text.split('\n')[0]);
  const unread = async headers => (await call(`/api/groups/${group.id}`, { token: ana.token, headers })).group.channels
    .find(c => c.id === channel).unread;

  // An iPhone still on an older build (or one that doesn't say its build) doesn't see it yet; with the build, it does.
  assert.deepEqual(await seen({ 'x-platform': 'ios', 'x-app-build': '499' }), []);
  assert.equal(await unread({ 'x-platform': 'ios', 'x-app-build': '499' }), 0);
  assert.deepEqual(await seen({ 'x-platform': 'ios' }), []);
  assert.deepEqual(await seen({ 'x-platform': 'ios', 'x-app-build': '500' }), ['Destinova 0.1.6 for iOS']);
  assert.equal(await unread({ 'x-platform': 'ios', 'x-app-build': '501' }), 1);
  // The website's post has no build: every browser sees it.
  assert.deepEqual(await seen({ 'x-platform': 'web', 'x-app-build': '1' }), ['Destinova 0.1.6 on the web']);
  server.closeAllConnections(); server.close();
});
