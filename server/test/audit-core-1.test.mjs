// Edge cases found in an audit of app.mjs: requests without a body, banning someone who doesn't exist, a double-tapped
// sign-up, and someone removed from a group chat staying in its call.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase, shownName } from '../db.mjs';

// A stand-in for LiveKit that remembers who it was asked to remove.
const removed = [];
const fakeLiveKit = {
  ready: false, url: '',
  status: async () => 'not set up',
  occupants: async rooms => new Map(rooms.map(room => [room, []])),
  forget() {},
  removeAll: async () => {},
  removeDevice: async () => {},
  removeParticipant: async (room, identity) => { removed.push([room, identity]); },
};

let server, base;
before(async () => {
  const app = createApp({ db: openDatabase(':memory:'), liveKit: fakeLiveKit, attemptsPerMinute: 1000 });
  server = app.listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  base = `http://127.0.0.1:${server.address().port}`;
});
after(() => server.close());

async function api(method, path, { token, body } = {}) {
  const response = await fetch(base + path, {
    method, headers: { ...(body !== undefined && { 'content-type': 'application/json' }), ...(token && { authorization: 'Bearer ' + token }) },
    ...(body !== undefined && { body: JSON.stringify(body) }),
  });
  return { status: response.status, body: await response.json() };
}
const signup = name => api('POST', '/api/signup', { body: { email: name + '@example.com', username: name, password: 'password123' } })
  .then(r => r.body);

test('a request without a JSON body is answered 400, not 500', async () => {
  const me = await signup('nobody1');
  assert.equal((await api('PUT', '/api/me/status', { token: me.token })).status, 400);
  assert.equal((await api('POST', '/api/login')).status, 401);
  assert.equal((await api('POST', '/api/groups', { token: me.token })).status, 400);
  const { group } = (await api('POST', '/api/groups', { token: me.token, body: { name: 'S' } })).body;
  // Nothing to change: the settings stay as they were.
  const settings = await api('PATCH', `/api/groups/${group.id}/settings`, { token: me.token });
  assert.equal(settings.status, 200);
  assert.equal(settings.body.group.settings.welcomeChannelId, null);
});

test('banning someone who does not exist is a 404, and banning a real non-member still works', async () => {
  const owner = await signup('banowner');
  const other = await signup('banother');
  const { group } = (await api('POST', '/api/groups', { token: owner.token, body: { name: 'B' } })).body;
  assert.equal((await api('DELETE', `/api/groups/${group.id}/members/no-such-user?ban=1`, { token: owner.token })).status, 404);
  assert.equal((await api('DELETE', `/api/groups/${group.id}/members/${other.user.id}?ban=1`, { token: owner.token })).status, 200);
  const bans = await api('GET', `/api/groups/${group.id}/bans`, { token: owner.token });
  assert.deepEqual(bans.body.bans.map(b => shownName(b.username)), ['banother']);
  const join = await api('POST', '/api/groups/join', { token: other.token, body: { code: group.inviteCode } });
  assert.equal(join.status, 403);
});

test('a double-tapped sign-up makes one account and answers the other with 409', async () => {
  const body = { email: 'twice@example.com', username: 'twice', password: 'password123' };
  const answers = await Promise.all([api('POST', '/api/signup', { body }), api('POST', '/api/signup', { body })]);
  assert.deepEqual(answers.map(a => a.status).sort(), [200, 409]);
});

test('someone removed from a group chat is taken out of its call', async () => {
  const [a, b, c] = await Promise.all(['gcowner', 'gcb', 'gcc'].map(signup));
  for (const friend of [b, c]) {
    await api('POST', '/api/friends', { token: a.token, body: { username: friend.user.username } });
    assert.equal((await api('POST', `/api/friends/${a.user.id}/accept`, { token: friend.token })).status, 200);
  }
  const { dm } = (await api('POST', '/api/dms', { token: a.token, body: { userIds: [b.user.id, c.user.id] } })).body;
  removed.length = 0;
  assert.equal((await api('DELETE', `/api/dms/${dm.id}/members/${b.user.id}`, { token: a.token })).status, 200);
  assert.deepEqual(removed, [['call_' + dm.id, b.user.id]]);
  // Leaving yourself does the same.
  removed.length = 0;
  assert.equal((await api('DELETE', `/api/dms/${dm.id}/members/${c.user.id}`, { token: c.token })).status, 200);
  assert.deepEqual(removed, [['call_' + dm.id, c.user.id]]);
});

test('a group chat owner can disconnect someone from its call, and they stay in the chat', async () => {
  const [a, b, c] = await Promise.all(['dcowner', 'dcb', 'dcc'].map(signup));
  for (const friend of [b, c]) {
    await api('POST', '/api/friends', { token: a.token, body: { username: friend.user.username } });
    assert.equal((await api('POST', `/api/friends/${a.user.id}/accept`, { token: friend.token })).status, 200);
  }
  const { dm } = (await api('POST', '/api/dms', { token: a.token, body: { userIds: [b.user.id, c.user.id] } })).body;
  removed.length = 0;
  // Only the owner, and not themselves.
  assert.equal((await api('POST', `/api/dms/${dm.id}/members/${c.user.id}/disconnect`, { token: b.token })).status, 403);
  assert.equal((await api('POST', `/api/dms/${dm.id}/members/${a.user.id}/disconnect`, { token: a.token })).status, 400);
  assert.deepEqual(removed, []);
  assert.equal((await api('POST', `/api/dms/${dm.id}/members/${b.user.id}/disconnect`, { token: a.token })).status, 200);
  assert.deepEqual(removed, [['call_' + dm.id, b.user.id]]);
  const list = await api('GET', '/api/dms', { token: b.token });
  assert.ok(list.body.dms.some(d => d.id === dm.id));
});
