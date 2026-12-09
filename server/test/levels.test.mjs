// Levels: a server can turn them on; messages earn XP (once a minute at most), a level-up is announced and can give
// reward roles, and everyone in the server sees the leaderboard.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase, shownName } from '../db.mjs';
import { liveKit } from '../livekit.mjs';
import { levelOf, xpForLevel } from '../levels.mjs';

let server, base, cooldown;
before(async () => {
  cooldown = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), attemptsPerMinute: 1000, messagesPer10s: 1000 }).listen(0);
  server = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), attemptsPerMinute: 1000, messagesPer10s: 1000, levelCooldownMs: 0 }).listen(0);
  await Promise.all([server, cooldown].map(s => new Promise(resolve => s.once('listening', resolve))));
  base = s => `http://127.0.0.1:${s.address().port}`;
});
after(() => { for (const s of [server, cooldown]) { s.closeAllConnections(); s.close(); } });

const client = s => async (method, path, { token, body } = {}) => {
  const response = await fetch(base(s) + path, {
    method, headers: { 'content-type': 'application/json', ...(token && { authorization: 'Bearer ' + token }) },
    ...(body && { body: JSON.stringify(body) }),
  });
  return { status: response.status, body: await response.json().catch(() => null) };
};
const person = api => async username => {
  const { body } = await api('POST', '/api/signup', { body: { email: `${username}@example.com`, username, password: 'password123' } });
  return { token: body.token, id: body.user.id, username };
};

test('the level curve', () => {
  assert.deepEqual(levelOf(0), { level: 0, into: 0, next: 100 });
  assert.deepEqual(levelOf(99), { level: 0, into: 99, next: 100 });
  assert.deepEqual(levelOf(100), { level: 1, into: 0, next: 155 });
  assert.equal(xpForLevel(2), 255);
  assert.equal(levelOf(xpForLevel(10)).level, 10);
});

test('levels: off until turned on, XP per message, level-ups, rewards and the leaderboard', async () => {
  const api = client(server);
  const [ana, ben, cy] = [await person(api)('lana'), await person(api)('lben'), await person(api)('lcy')];
  let group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Levels' } })).body.group;
  for (const who of [ben, cy]) await api('POST', '/api/groups/join', { token: who.token, body: { code: group.inviteCode } });
  const general = group.channels[0].id;
  const send = (who, text = 'hi') => api('POST', `/api/channels/${general}/messages`, { token: who.token, body: { text } });

  // Off: nothing is earned, and members don't see it.
  await send(ben);
  let board = (await api('GET', `/api/groups/${group.id}/levels`, { token: ben.token })).body.levels;
  assert.equal(board.on, false);
  assert.equal(board.people.length, 0);
  assert.equal(group.settings.levelsOn, false);
  assert.equal(group.levels, undefined);

  // Only whoever can change the server's settings turns them on.
  assert.equal((await api('PATCH', `/api/groups/${group.id}/settings`, { token: ben.token, body: { levelsOn: true } })).status, 403);
  group = (await api('PATCH', `/api/groups/${group.id}/settings`, { token: ana.token, body: { levelsOn: true } })).body.group;
  assert.equal(group.settings.levelsOn, true);
  assert.equal(group.settings.levelText, '{user} reached level {level}!');
  assert.equal(group.levels, true);

  // A reward role for level 1; a member can't set rewards.
  group = (await api('POST', `/api/groups/${group.id}/roles`, { token: ana.token, body: { name: 'Regular' } })).body.group;
  const regular = group.roles.find(r => r.name === 'Regular').id;
  assert.equal((await api('PATCH', `/api/groups/${group.id}/settings`, { token: ben.token, body: { levelRoles: [{ level: 1, roleId: regular }] } })).status, 403);
  assert.equal((await api('PATCH', `/api/groups/${group.id}/settings`, { token: ana.token, body: { levelRoles: [{ level: 0, roleId: regular }] } })).status, 400);
  group = (await api('PATCH', `/api/groups/${group.id}/settings`, { token: ana.token, body: { levelRoles: [{ level: 1, roleId: regular }] } })).body.group;
  assert.deepEqual(group.settings.levelRoles, [{ level: 1, roleId: regular }]);

  // 20 XP a message: level 1 at the fifth, announced in the channel they wrote in, with the reward role.
  for (let i = 0; i < 4; i++) await send(ben);
  let messages = (await api('GET', `/api/channels/${general}/messages`, { token: ana.token })).body.messages;
  assert.ok(!messages.some(m => m.kind === 'level'));
  await send(ben);
  messages = (await api('GET', `/api/channels/${general}/messages`, { token: ana.token })).body.messages;
  const notice = messages.at(-1);
  assert.equal(notice.kind, 'level');
  assert.equal(notice.text, 'lben reached level 1!');
  group = (await api('GET', `/api/groups/${group.id}`, { token: ana.token })).body.group;
  assert.deepEqual(group.members.find(m => m.id === ben.id).roleIds, [regular]);
  assert.equal(group.members.find(m => m.id === ben.id).level, 1);
  assert.equal(group.members.find(m => m.id === cy.id).level, 0);

  // Whoever can manage messages can delete a level-up line; another member can't.
  assert.equal((await api('DELETE', `/api/messages/${notice.id}`, { token: cy.token })).status, 403);
  assert.equal((await api('DELETE', `/api/messages/${notice.id}`, { token: ana.token })).status, 200);
  messages = (await api('GET', `/api/channels/${general}/messages`, { token: ana.token })).body.messages;
  assert.ok(messages.find(m => m.id === notice.id)?.deleted ?? true);

  await send(cy);
  board = (await api('GET', `/api/groups/${group.id}/levels`, { token: cy.token })).body.levels;
  assert.deepEqual(board.people.map(p => [shownName(p.username), p.xp, p.level, p.rank]), [['lben', 100, 1, 1], ['lcy', 20, 0, 2]]);
  assert.equal(shownName(board.me.username), 'lcy');
  assert.equal(board.me.rank, 2);
  assert.equal(board.me.into, 20);
  assert.equal(board.me.next, 100);

  // Announced elsewhere, in other words; or not at all.
  group = (await api('POST', `/api/groups/${group.id}/channels`, { token: ana.token, body: { name: 'levels' } })).body.group ?? group;
  const levelsChannel = (await api('GET', `/api/groups/${group.id}`, { token: ana.token })).body.group.channels.find(c => c.name === 'levels').id;
  await api('PATCH', `/api/groups/${group.id}/settings`, { token: ana.token, body: { levelChannelId: levelsChannel, levelText: 'GG {user}, level {level} in {server}' } });
  for (let i = 0; i < 4; i++) await send(cy);
  const there = (await api('GET', `/api/channels/${levelsChannel}/messages`, { token: ana.token })).body.messages;
  assert.equal(there.at(-1).text, 'GG lcy, level 1 in Levels');
  await api('PATCH', `/api/groups/${group.id}/settings`, { token: ana.token, body: { levelAnnounce: false } });
  for (let i = 0; i < 8; i++) await send(cy); // level 2
  assert.equal((await api('GET', `/api/channels/${levelsChannel}/messages`, { token: ana.token })).body.messages.length, 1);
  assert.equal((await api('GET', `/api/groups/${group.id}/levels`, { token: cy.token })).body.levels.me.level, 2);

  // Reset: only managers; everyone starts again.
  assert.equal((await api('DELETE', `/api/groups/${group.id}/levels`, { token: ben.token })).status, 403);
  assert.equal((await api('DELETE', `/api/groups/${group.id}/levels`, { token: ana.token })).status, 200);
  board = (await api('GET', `/api/groups/${group.id}/levels`, { token: cy.token })).body.levels;
  assert.equal(board.people.length, 0);
  assert.equal(board.me.rank, null);

  // Off again: XP stops.
  await api('PATCH', `/api/groups/${group.id}/settings`, { token: ana.token, body: { levelsOn: false } });
  await send(cy);
  assert.equal((await api('GET', `/api/groups/${group.id}/levels`, { token: cy.token })).body.levels.people.length, 0);
});

test('levels: XP once a minute at most', async () => {
  const api = client(cooldown);
  const [ana, ben] = [await person(api)('cana'), await person(api)('cben')];
  const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Slow' } })).body.group;
  await api('POST', '/api/groups/join', { token: ben.token, body: { code: group.inviteCode } });
  await api('PATCH', `/api/groups/${group.id}/settings`, { token: ana.token, body: { levelsOn: true } });
  for (let i = 0; i < 5; i++) await api('POST', `/api/channels/${group.channels[0].id}/messages`, { token: ben.token, body: { text: 'spam' } });
  assert.equal((await api('GET', `/api/groups/${group.id}/levels`, { token: ben.token })).body.levels.me.xp, 20);
});

test('a level-up isn\'t posted in an announcements channel', async () => {
  const api = client(server);
  const ana = await person(api)('nana');
  const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'News' } })).body.group;
  await api('PATCH', `/api/groups/${group.id}/settings`, { token: ana.token, body: { levelsOn: true } });
  const news = (await api('POST', `/api/groups/${group.id}/channels`, { token: ana.token, body: { name: 'news', kind: 'announcement' } })).body.channel.id;
  for (let i = 0; i < 5; i++) await api('POST', `/api/channels/${news}/messages`, { token: ana.token, body: { text: 'hi' } });
  const messages = (await api('GET', `/api/channels/${news}/messages`, { token: ana.token })).body.messages;
  assert.ok(!messages.some(m => m.kind === 'level'));
  const board = (await api('GET', `/api/groups/${group.id}/levels`, { token: ana.token })).body.levels;
  assert.equal(board.me.level, 1); // still counted
});
