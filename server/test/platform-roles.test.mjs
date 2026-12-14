// Platform roles: which app people use is noted; a site admin can turn on Windows/Android/iOS/Browser roles in a server,
// which fill themselves, and only a site admin's @Android pings everyone in that role.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase, shownName } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

let server, base;
before(async () => {
  server = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), attemptsPerMinute: 1000, messagesPer10s: 1000,
    mail: { ready: false, trustTestOwners: true }, adminEmails: ['boss@example.com', 'boss2@example.com', 'vowner@example.com'] }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  base = `http://127.0.0.1:${server.address().port}`;
});
after(() => { server.closeAllConnections(); server.close(); });

async function api(method, path, { token, body, platform, headers } = {}) {
  const response = await fetch(base + path, {
    method, headers: { 'content-type': 'application/json', 'user-agent': 'Dart/3.9 (dart:io)',
      ...(platform && { 'x-platform': platform }), ...headers, ...(token && { authorization: 'Bearer ' + token }) },
    ...(body && { body: JSON.stringify(body) }),
  });
  return { status: response.status, body: await response.json().catch(() => null) };
}
async function person(username) {
  const { body } = await api('POST', '/api/signup', { body: { email: `${username}@example.com`, username, password: 'password123' } });
  return { token: body.token, id: body.user.id, username: body.user.username };
}
const rolesOf = (group, who) => api('GET', `/api/groups/${group.id}`, { token: who.token }).then(r => r.body.group);
const mentionsIn = async (group, who) => (await api('GET', '/api/groups', { token: who.token })).body.groups.find(g => g.id === group.id).mentions;

test('platform roles fill themselves and only a site admin can ping them', async () => {
  const [boss, ana, ben] = [await person('boss'), await person('pana'), await person('pben')];
  await api('GET', '/api/me', { token: ana.token, platform: 'android' });
  const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Testers' } })).body.group;
  for (const who of [boss, ben]) await api('POST', '/api/groups/join', { token: who.token, body: { code: group.inviteCode } });

  assert.equal((await api('PUT', `/api/groups/${group.id}/platform-roles`, { token: ana.token, body: { on: true } })).status, 403);
  const on = await api('PUT', `/api/groups/${group.id}/platform-roles`, { token: boss.token, body: { on: true } });
  assert.equal(on.status, 200);
  const roles = on.body.group.roles.filter(r => r.platform);
  assert.deepEqual(roles.map(r => r.name).sort(), ['Android', 'Browser', 'Windows', 'iOS']);
  const android = roles.find(r => r.platform === 'android'), windows = roles.find(r => r.platform === 'windows');
  const member = (g, who) => g.members.find(m => m.id === who.id);
  let g = await rolesOf(group, boss);
  assert.ok(member(g, ana).roleIds.includes(android.id));
  assert.ok(!member(g, ben).roleIds.includes(windows.id));

  // Ben opens the Windows app: he gets the Windows role.
  await api('GET', '/api/me', { token: ben.token, platform: 'windows' });
  g = await rolesOf(group, boss);
  assert.ok(member(g, ben).roleIds.includes(windows.id));

  // And the iPhone app: the iOS role.
  const iphone = roles.find(r => r.platform === 'ios');
  await api('GET', '/api/me', { token: ben.token, platform: 'ios' });
  assert.ok(member(await rolesOf(group, boss), ben).roleIds.includes(iphone.id));

  // They can't be deleted, and setting someone's roles doesn't take them away.
  assert.equal((await api('DELETE', `/api/roles/${android.id}`, { token: ana.token })).status, 403);
  await api('PUT', `/api/groups/${group.id}/members/${ana.id}/roles`, { token: ana.token, body: { roleIds: [] } });
  assert.ok(member(await rolesOf(group, boss), ana).roleIds.includes(android.id));

  const channel = g.channels[0].id;
  // Someone else's @Android is just words; the site admin's pings ana (and not ben).
  await api('POST', `/api/channels/${channel}/messages`, { token: ben.token, body: { text: 'hey @Android' } });
  assert.equal(await mentionsIn(group, ana), 0);
  await api('POST', `/api/channels/${channel}/messages`, { token: boss.token, body: { text: '@android does the update work?' } });
  assert.equal(await mentionsIn(group, ana), 1);
  assert.equal(await mentionsIn(group, ben), 0);

  const stats = await api('GET', '/api/admin/platforms', { token: boss.token });
  assert.deepEqual(stats.body.people.filter(p => p.username !== 'boss').map(p => [shownName(p.username), p.platform]), [['pana', 'android'], ['pben', 'ios'], ['pben', 'windows']]);
  assert.equal((await api('GET', '/api/admin/platforms', { token: ana.token })).status, 403);

  // Off again: the roles go.
  const off = await api('PUT', `/api/groups/${group.id}/platform-roles`, { token: boss.token, body: { on: false } });
  assert.equal(off.body.group.roles.filter(r => r.platform).length, 0);
});

test('turning platform roles on again adds none twice, and an iPhone user is in the iOS role', async () => {
  const boss = await person('boss2'), cat = await person('pcat');
  await api('GET', '/api/me', { token: cat.token, platform: 'ios' });
  const group = (await api('POST', '/api/groups', { token: boss.token, body: { name: 'Old' } })).body.group;
  await api('POST', '/api/groups/join', { token: cat.token, body: { code: group.inviteCode } });
  await api('PUT', `/api/groups/${group.id}/platform-roles`, { token: boss.token, body: { on: true } });
  const before = (await rolesOf(group, boss)).roles.filter(r => r.platform);
  const again = await api('PUT', `/api/groups/${group.id}/platform-roles`, { token: boss.token, body: { on: true } });
  const roles = again.body.group.roles.filter(r => r.platform);
  assert.equal(roles.length, before.length);
  const iphone = roles.find(r => r.platform === 'ios');
  assert.ok(again.body.group.members.find(m => m.id === cat.id).roleIds.includes(iphone.id));
});

test('the owners and admins see which app versions someone is on, on their profile card; nobody else does', async () => {
  const [owner, cara, dan] = [await person('vowner'), await person('vcara'), await person('vdan')];
  const group = (await api('POST', '/api/groups', { token: cara.token, body: { name: 'Versions' } })).body.group;
  for (const who of [owner, dan]) await api('POST', '/api/groups/join', { token: who.token, body: { code: group.inviteCode } });

  await api('GET', '/api/me', { token: cara.token, platform: 'android', headers: { 'x-app-build': '600' } });
  await api('GET', '/api/me', { token: cara.token, platform: 'windows', headers: { 'x-app-build': '640', 'x-app-version': '0.1.17-test.640' } });
  // A newer build is noted at once (not only once an hour).
  await api('GET', '/api/me', { token: cara.token, platform: 'windows', headers: { 'x-app-build': '641', 'x-app-version': '0.1.17-test.641' } });

  const card = await api('GET', `/api/users/${cara.id}`, { token: owner.token });
  const apps = Object.fromEntries(card.body.apps.map(a => [a.platform, [a.version, a.build]]));
  assert.deepEqual(apps, { android: [null, 600], windows: ['0.1.17-test.641', 641] });
  assert.ok(card.body.apps.every(a => typeof a.lastAt === 'number'));

  // Not for anyone else, nor the person themselves.
  assert.equal((await api('GET', `/api/users/${cara.id}`, { token: dan.token })).body.apps, undefined);
  assert.equal((await api('GET', `/api/users/${cara.id}`, { token: cara.token })).body.apps, undefined);
});

test('the statistics count each app and where the Windows and Android copies came from', async () => {
  const [ann, bob] = [await person('sann'), await person('sbob')];
  const owner = (await api('POST', '/api/login', { body: { login: 'boss@example.com', password: 'password123' } })).body;
  await api('GET', '/api/me', { token: ann.token, platform: 'windows', headers: { 'x-app-store': 'microsoft' } });
  await api('GET', '/api/me', { token: bob.token, platform: 'windows', headers: { 'x-app-store': 'none' } });
  await api('GET', '/api/me', { token: ann.token, platform: 'android', headers: { 'x-app-store': 'google' } });
  // An older app says nothing.
  await api('GET', '/api/me', { token: bob.token, platform: 'android' });
  await api('GET', '/api/me', { token: bob.token, platform: 'ios' });

  const { apps, platforms } = (await api('GET', '/api/admin/stats', { token: owner.token })).body;
  assert.equal(apps.windows.total, platforms.windows);
  assert.ok(apps.windows.from.microsoft.total >= 1 && apps.windows.from.microsoft.month >= 1);
  assert.ok(apps.windows.from.none.total >= 1);
  assert.ok(apps.android.from.google.total >= 1 && apps.android.from.unknown.total >= 1);
  assert.equal(apps.ios.from.apple.total, apps.ios.total);
});
