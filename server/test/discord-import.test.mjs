// Importing a Discord server from a template link: roles, channels (with who can see and write), voice rooms.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';
import { planImport, templateCode } from '../discord-import.mjs';

const ADMIN = 1n << 3n, VIEW = 1n << 10n, SEND = 1n << 11n, KICK = 1n << 1n, MANAGE_MESSAGES = 1n << 13n, MOVE = 1n << 24n, CONNECT = 1n << 20n;
const template = {
  code: 'abc123', name: 'Gamers',
  serialized_source_guild: {
    name: 'Gamer Hub',
    roles: [
      { id: 0, name: '@everyone', permissions: String(VIEW | SEND | CONNECT), color: 0 },
      { id: 1, name: 'Member', permissions: String(VIEW | SEND), color: 0x3498db, unicode_emoji: '🎮' },
      { id: 2, name: 'Mod', permissions: String(KICK | MANAGE_MESSAGES | MOVE), color: 0xe67e22, icon: 'a'.repeat(32) },
      { id: 3, name: 'Admin', permissions: String(ADMIN), color: 0xe74c3c },
    ],
    channels: [
      { id: 10, type: 4, name: 'Info', position: 0, parent_id: null, permission_overwrites: [] },
      { id: 11, type: 0, name: 'rules', position: 0, parent_id: 10, permission_overwrites: [{ id: 0, type: 0, allow: '0', deny: String(SEND) }] },
      { id: 12, type: 5, name: 'announcements', position: 1, parent_id: 10, permission_overwrites: [] },
      { id: 20, type: 4, name: 'Chat', position: 1, parent_id: null, permission_overwrites: [] },
      { id: 21, type: 0, name: 'General Chat', position: 0, parent_id: 20, permission_overwrites: [] },
      { id: 22, type: 0, name: 'staff', position: 1, parent_id: 20,
        permission_overwrites: [{ id: 0, type: 0, allow: '0', deny: String(VIEW) }, { id: 2, type: 0, allow: String(VIEW), deny: '0' }] },
      { id: 23, type: 2, name: 'Gaming', position: 2, parent_id: 20, permission_overwrites: [] },
      { id: 24, type: 2, name: 'Staff room', position: 3, parent_id: 20,
        permission_overwrites: [{ id: 0, type: 0, allow: '0', deny: String(VIEW) }, { id: 2, type: 0, allow: String(VIEW), deny: '0' }] },
      { id: 1, type: 0, name: 'welcome', position: 0, parent_id: null, permission_overwrites: [] },
    ],
  },
};

let server, base, answered;
before(async () => {
  const discordTemplate = async code => { await answered?.(); if (code !== 'abc123') throw new Error('Discord doesn’t know that template link.'); return template; };
  // A 1×1 PNG for the Mod role's picture icon.
  const png = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==', 'base64');
  const discordRoleIcon = async (roleId, hash) => (roleId === '2' && hash === 'a'.repeat(32) ? png : null);
  server = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), attemptsPerMinute: 1000, discordTemplate, discordRoleIcon }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  base = `http://127.0.0.1:${server.address().port}`;
});
after(() => { server.closeAllConnections(); server.close(); });

async function api(method, path, { token, body } = {}) {
  const response = await fetch(base + path, {
    method, headers: { 'content-type': 'application/json', ...(token && { authorization: 'Bearer ' + token }) },
    ...(body && { body: JSON.stringify(body) }),
  });
  return { status: response.status, body: await response.json() };
}

test('template links are read from what people paste', () => {
  assert.equal(templateCode('https://discord.new/abc123'), 'abc123');
  assert.equal(templateCode('discord.com/template/abc123'), 'abc123');
  assert.equal(templateCode('https://discord.com/template/abc123?x=1'), 'abc123');
  assert.equal(templateCode('abc123'), 'abc123');
  assert.equal(templateCode('https://example.com/nope here'), null);
});

test('a Discord template becomes a server: roles, channel types, limited channels and voice rooms', async () => {
  const ana = (await api('POST', '/api/signup', { body: { email: 'ana@example.com', username: 'ana', password: 'password123' } })).body;
  assert.equal((await api('POST', '/api/groups/import-discord', { token: ana.token, body: { link: 'discord.new/wrong1' } })).status, 400);
  const made = await api('POST', '/api/groups/import-discord', { token: ana.token, body: { link: 'https://discord.new/abc123' } });
  assert.equal(made.status, 200, JSON.stringify(made.body));
  const group = made.body.group;
  assert.equal(group.name, 'Gamer Hub');
  assert.deepEqual(group.roles.map(r => [r.name, r.permissions]), [
    ['Admin', ['admin']], ['Mod', ['manage_messages', 'kick', 'disconnect', 'move']], ['Member', []],
  ]);
  assert.deepEqual(group.channels.map(c => [c.name, c.kind]), [
    ['welcome', 'text'], ['rules', 'rules'], ['announcements', 'announcement'], ['general-chat', 'text'], ['staff', 'text'],
  ]);
  const mod = group.roles.find(r => r.name === 'Mod').id;
  assert.deepEqual(group.channels.find(c => c.name === 'staff').viewRoles, [mod]);
  assert.deepEqual(group.rooms.map(r => [r.name, r.viewRoles]), [['Gaming', null], ['Staff room', [mod]]]);
  // Role icons come along: Member's emoji, Mod's picture.
  assert.equal(group.roles.find(r => r.name === 'Member').icon, '🎮');
  const modIcon = await fetch(base + `/api/roles/${group.roles.find(r => r.name === 'Mod').id}/icon`, { headers: { authorization: 'Bearer ' + ana.token } });
  assert.equal(modIcon.status, 200);
  assert.equal(modIcon.headers.get('content-type'), 'image/png');
  assert.deepEqual(made.body.imported, { roles: 3, roleIcons: 2, roleIconsMissed: 0, channels: 5, rooms: 2, categories: 2,
    skipped: { channels: 0, rooms: 0, roles: 0, categories: 0 } });
  // Discord's categories come along, with their channels and rooms in them; #welcome has none.
  assert.deepEqual(group.categories.map(c => c.name), ['Info', 'Chat']);
  const [info, chat] = group.categories.map(c => c.id);
  assert.deepEqual(group.channels.map(c => c.categoryId ?? null), [null, info, info, chat, chat]);
  assert.equal(group.rooms[0].categoryId, chat);
});

test('what a Discord server only lets some roles see, write in or join stays that way', () => {
  const limits = { channels: 50, rooms: 50, roles: 50, categories: 50 };
  const only = (bit, ...roles) => [{ id: 0, type: 0, allow: '0', deny: String(bit) },
    ...roles.map(id => ({ id, type: 0, allow: String(bit), deny: '0' }))];
  const guild = (everyone, channels) => planImport({ serialized_source_guild: { name: 'Gated', roles: [
    { id: 0, name: '@everyone', permissions: String(everyone) },
    { id: 1, name: 'Member', permissions: String(VIEW | SEND | CONNECT) },
    { id: 2, name: 'Reader', permissions: String(VIEW) },
    { id: 3, name: 'Colour', permissions: '0' },
  ], channels: channels.map((c, position) => ({ type: 0, position, parent_id: null, permission_overwrites: [], ...c })) } }, limits);
  // Roles are highest first: Colour, Reader, Member.
  const [colour, reader, member] = [0, 1, 2];

  // A server people have to be let into: @everyone can't see its channels at all, unless a channel says so.
  const gated = guild(0n, [
    { id: 10, name: 'chat' },
    { id: 11, name: 'welcome', permission_overwrites: [{ id: 0, type: 0, allow: String(VIEW), deny: String(SEND) }] },
    { id: 12, name: 'members', permission_overwrites: [{ id: 2, type: 0, allow: '0', deny: String(VIEW) }, { id: 3, type: 0, allow: String(VIEW), deny: '0' }] },
    { id: 13, type: 2, name: 'Voice' },
  ]);
  assert.deepEqual(gated.channels.map(c => [c.name, c.viewRoles, c.sendRoles]), [
    ['chat', [reader, member], [member]], ['welcome', null, []], ['members', [colour, member], [member]],
  ]);
  assert.deepEqual(gated.items.filter(i => i.room).map(r => [r.name, r.viewRoles, r.joinRoles]), [['Voice', [reader, member], [member]]]);

  // An open server with a hidden voice room, and one everyone sees but only some can join.
  const open = guild(VIEW | SEND | CONNECT, [
    { id: 20, name: 'chat' },
    { id: 21, type: 2, name: 'Lobby' },
    { id: 22, type: 2, name: 'Staff', permission_overwrites: only(VIEW, 3) },
    { id: 23, type: 2, name: 'Stage', permission_overwrites: only(CONNECT, 1) },
  ]);
  assert.deepEqual(open.channels.map(c => [c.viewRoles, c.sendRoles]), [[null, null]]);
  assert.deepEqual(open.items.filter(i => i.room).map(r => [r.name, r.viewRoles, r.joinRoles]),
    [['Lobby', null, null], ['Staff', [colour], null], ['Stage', null, [member]]]);
});

test('imports started together stop at the number of servers someone can own', async () => {
  const { body } = await api('POST', '/api/signup', { body: { email: 'many@example.com', username: 'many', password: 'password123' } });
  for (let i = 0; i < 24; i++) assert.equal((await api('POST', '/api/groups', { token: body.token, body: { name: `S${i}` } })).status, 200);
  // Discord answers both only once both have asked.
  let asked = 0, go;
  const both = new Promise(done => { go = done; });
  answered = () => { if (++asked === 2) go(); return both; };
  const link = { token: body.token, body: { link: 'https://discord.new/abc123' } };
  const made = await Promise.all([api('POST', '/api/groups/import-discord', link), api('POST', '/api/groups/import-discord', link)]);
  answered = null;
  assert.deepEqual(made.map(r => r.status).sort(), [200, 400]);
});
