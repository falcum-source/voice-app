// Text channels: making them, sending, replies, reactions, "Seen by", typing, editing, deleting and live updates.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase, shownName } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

let server, base;
before(async () => {
  server = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), attemptsPerMinute: 1000, messagesPer10s: 1000 }).listen(0);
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
async function person(username) {
  const { body } = await api('POST', '/api/signup', { body: { email: `${username}@example.com`, username, password: 'password123' } });
  return { token: body.token, id: body.user.id, username: body.user.username };
}

test('channels, messages, replies, reactions, seen, typing, edit and delete', async () => {
  const [ana, ben, cy] = [await person('ana'), await person('ben'), await person('cy')];
  const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Squad' } })).body.group;
  assert.deepEqual(group.channels.map(c => c.name), ['general']);
  await api('POST', '/api/groups/join', { token: ben.token, body: { code: group.inviteCode } });

  // Only the owner makes channels; names become Discord-like.
  assert.equal((await api('POST', `/api/groups/${group.id}/channels`, { token: ben.token, body: { name: 'x' } })).status, 403);
  const made = await api('POST', `/api/groups/${group.id}/channels`, { token: ana.token, body: { name: 'Game Night' } });
  assert.equal(made.body.channel.name, 'game-night');
  const general = group.channels[0].id;

  // Someone outside the group can't read or write.
  assert.equal((await api('GET', `/api/channels/${general}/messages`, { token: cy.token })).status, 404);
  assert.equal((await api('POST', `/api/channels/${general}/messages`, { token: cy.token, body: { text: 'hi' } })).status, 404);

  const sendTag = 'a0'.repeat(16);
  const first = (await api('POST', `/api/channels/${general}/messages`, { token: ana.token, body: { text: '  hello   squad ', sendTag } })).body.message;
  assert.equal(first.text, 'hello   squad');
  assert.equal(first.mine, true);
  assert.equal(first.sendTag, sendTag);
  const retry = await api('POST', `/api/channels/${general}/messages`, { token: ana.token, body: { text: 'hello   squad', sendTag } });
  assert.equal(retry.body.message.id, first.id);
  assert.equal(retry.body.message.seq, first.seq);
  const ownPage = await api('GET', `/api/channels/${general}/messages`, { token: ana.token });
  const otherPage = await api('GET', `/api/channels/${general}/messages`, { token: ben.token });
  assert.equal(ownPage.body.retrySafe, true);
  assert.equal(ownPage.body.messages.length, 1);
  assert.equal(ownPage.body.messages.find(m => m.id === first.id).sendTag, sendTag);
  assert.equal(otherPage.body.messages.find(m => m.id === first.id).sendTag, undefined);

  // Ben sees it as unread, in the group and in the group list.
  let benGroup = (await api('GET', `/api/groups/${group.id}`, { token: ben.token })).body.group;
  assert.equal(benGroup.channels.find(c => c.id === general).unread, 1);
  assert.equal((await api('GET', '/api/groups', { token: ben.token })).body.groups[0].unread, true);

  // The page says how far you had read, so the app can show where the new messages start.
  assert.equal((await api('GET', `/api/channels/${general}/messages`, { token: ben.token })).body.readSeq, 0);

  // A held request (with the mark) waits until Ben replies, then shows the reply at once.
  const opened = (await api('GET', `/api/channels/${general}/messages`, { token: ana.token })).body;
  assert.deepEqual(opened.reads, []);
  const started = Date.now();
  const waiting = api('GET', `/api/channels/${general}/messages?mark=${opened.mark}`, { token: ana.token });
  await new Promise(resolve => setTimeout(resolve, 150));
  const reply = (await api('POST', `/api/channels/${general}/messages`, { token: ben.token, body: { text: 'yo', replyTo: first.id } })).body.message;
  const woke = (await waiting).body;
  assert.ok(Date.now() - started < 5000);
  assert.deepEqual(woke.messages.map(m => m.text), ['hello   squad', 'yo']);
  assert.equal(woke.messages[1].replyTo.text, 'hello   squad');
  // Sending also counts as reading, so Ben has seen Ana's message.
  assert.deepEqual(woke.reads.map(r => [shownName(r.username), r.seq]), [['ben', reply.seq]]);
  benGroup = (await api('GET', `/api/groups/${group.id}`, { token: ben.token })).body.group;
  assert.equal(benGroup.channels.find(c => c.id === general).unread, 0);
  assert.equal((await api('GET', `/api/channels/${general}/messages`, { token: ben.token })).body.readSeq, reply.seq);
  await api('POST', `/api/channels/${general}/read`, { token: ana.token, body: { seq: first.seq } });
  assert.equal((await api('GET', `/api/channels/${general}/messages`, { token: ana.token })).body.readSeq, first.seq);

  // Typing shows for the others, not yourself, and stops when told.
  await api('POST', `/api/channels/${general}/typing`, { token: ben.token, body: { typing: true } });
  assert.deepEqual((await api('GET', `/api/channels/${general}/messages`, { token: ana.token })).body.typing.map(shownName), ['ben']);
  assert.deepEqual((await api('GET', `/api/channels/${general}/messages`, { token: ben.token })).body.typing, []);
  await api('POST', `/api/channels/${general}/typing`, { token: ben.token, body: { typing: false } });
  assert.deepEqual((await api('GET', `/api/channels/${general}/messages`, { token: ana.token })).body.typing, []);

  // Reactions: one per person; the same one again takes it off; only the six.
  assert.equal((await api('POST', `/api/messages/${first.id}/react`, { token: ben.token, body: { emoji: 'lol' } })).status, 400);
  await api('POST', `/api/messages/${first.id}/react`, { token: ben.token, body: { emoji: '❤️' } });
  await api('POST', `/api/messages/${first.id}/react`, { token: ana.token, body: { emoji: '❤️' } });
  await api('POST', `/api/messages/${first.id}/react`, { token: ben.token, body: { emoji: '😂' } });
  let page = (await api('GET', `/api/channels/${general}/messages`, { token: ana.token })).body;
  assert.deepEqual(page.messages[0].reactions.map(r => ({ ...r, users: r.users.map(shownName) })), [{ emoji: '❤️', users: ['ana'], mine: true }, { emoji: '😂', users: ['ben'], mine: false }]);
  await api('POST', `/api/messages/${first.id}/react`, { token: ben.token, body: { emoji: '😂' } });
  page = (await api('GET', `/api/channels/${general}/messages`, { token: ana.token })).body;
  assert.deepEqual(page.messages[0].reactions.map(r => r.emoji), ['❤️']);

  // Newer apps (`multi`): several reactions each, the same one again takes only that one off.
  const react = (who, emoji) => api('POST', `/api/messages/${first.id}/react`, { token: who.token, body: { emoji, multi: true } });
  assert.equal((await react(ben, '🔥')).body.reacted, '🔥');
  assert.equal((await react(ben, '❤️')).body.reacted, '❤️');
  await react(ben, '👍');
  page = (await api('GET', `/api/channels/${general}/messages`, { token: ben.token })).body;
  assert.deepEqual(page.messages[0].reactions.map(r => ({ emoji: r.emoji, users: r.users.map(shownName), mine: r.mine })), [
    { emoji: '❤️', users: ['ana', 'ben'], mine: true }, { emoji: '🔥', users: ['ben'], mine: true }, { emoji: '👍', users: ['ben'], mine: true },
  ]);
  assert.equal((await react(ben, '🔥')).body.removed, '🔥');
  assert.equal((await react(ben, '')).status, 400);
  page = (await api('GET', `/api/channels/${general}/messages`, { token: ben.token })).body;
  assert.deepEqual(page.messages[0].reactions.map(r => r.emoji), ['❤️', '👍']);
  // An app from before: picking one replaces all of yours.
  await api('POST', `/api/messages/${first.id}/react`, { token: ben.token, body: { emoji: '😮' } });
  page = (await api('GET', `/api/channels/${general}/messages`, { token: ben.token })).body;
  assert.deepEqual(page.messages[0].reactions.map(r => ({ emoji: r.emoji, users: r.users.map(shownName) })), [{ emoji: '❤️', users: ['ana'] }, { emoji: '😮', users: ['ben'] }]);
  await api('POST', `/api/messages/${first.id}/react`, { token: ben.token, body: { emoji: '' } });

  // Editing: only your own.
  assert.equal((await api('PATCH', `/api/messages/${first.id}`, { token: ben.token, body: { text: 'no' } })).status, 403);
  const edited = (await api('PATCH', `/api/messages/${first.id}`, { token: ana.token, body: { text: 'hello all' } })).body.message;
  assert.equal(edited.text, 'hello all');
  assert.ok(edited.editedAt);

  // Deleting: Ben can't delete Ana's for everyone, only for himself. Ana (the owner) can delete Ben's.
  assert.equal((await api('DELETE', `/api/messages/${first.id}`, { token: ben.token })).status, 403);
  await api('DELETE', `/api/messages/${first.id}?for=me`, { token: ben.token });
  assert.deepEqual((await api('GET', `/api/channels/${general}/messages`, { token: ben.token })).body.messages.map(m => m.text), ['yo']);
  assert.equal((await api('GET', `/api/channels/${general}/messages`, { token: ana.token })).body.messages.length, 2);
  await api('DELETE', `/api/messages/${first.id}`, { token: ana.token });
  // A message deleted for everyone is gone from the chat; a reply to it says it was deleted.
  page = (await api('GET', `/api/channels/${general}/messages`, { token: ana.token })).body;
  assert.equal(page.messages.length, 1);
  assert.ok(!page.messages.some(m => m.id === first.id));
  assert.equal(page.messages[0].replyTo.deleted, true);
  await api('DELETE', `/api/messages/${reply.id}`, { token: ana.token });
  assert.equal((await api('GET', `/api/channels/${general}/messages`, { token: ben.token })).body.messages.length, 0);

  // Blocking hides their messages.
  await api('POST', `/api/channels/${general}/messages`, { token: ben.token, body: { text: 'spam' } });
  await api('POST', `/api/blocks/${ben.id}`, { token: ana.token });
  assert.ok(!(await api('GET', `/api/channels/${general}/messages`, { token: ana.token })).body.messages.some(m => m.text === 'spam'));

  // Paging back through older messages.
  for (let i = 0; i < 55; i++) await api('POST', `/api/channels/${made.body.channel.id}/messages`, { token: ana.token, body: { text: `m${i}` } });
  const newest = (await api('GET', `/api/channels/${made.body.channel.id}/messages`, { token: ana.token })).body;
  assert.equal(newest.messages.length, 50);
  assert.equal(newest.more, true);
  const older = (await api('GET', `/api/channels/${made.body.channel.id}/messages?before=${newest.messages[0].seq}`, { token: ana.token })).body;
  assert.deepEqual(older.messages.map(m => m.text), ['m0', 'm1', 'm2', 'm3', 'm4']);
  assert.equal(older.more, false);

  // Renaming and deleting channels (a group keeps at least one).
  assert.equal((await api('PATCH', `/api/channels/${general}`, { token: ana.token, body: { name: 'Chat' } })).status, 200);
  assert.equal((await api('DELETE', `/api/channels/${made.body.channel.id}`, { token: ana.token })).status, 200);
  assert.equal((await api('DELETE', `/api/channels/${general}`, { token: ana.token })).status, 400);
  assert.deepEqual((await api('GET', `/api/groups/${group.id}`, { token: ana.token })).body.group.channels.map(c => c.name), ['chat']);
});

test('an older page has its messages, but not who has read and who is typing', async () => {
  const [ana, ben] = [await person('anaolder'), await person('benolder')];
  const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Older' } })).body.group;
  await api('POST', '/api/groups/join', { token: ben.token, body: { code: group.inviteCode } });
  const dm = (await api('POST', '/api/dms', { token: ana.token, body: { userIds: [ben.id] } })).body.dm;
  for (const id of [group.channels[0].id, dm.channelId]) {
    const path = `/api/channels/${id}/messages`;
    for (let i = 0; i < 53; i++) await api('POST', path, { token: ana.token, body: { text: `m${i}` } });
    await api('POST', `/api/channels/${id}/read`, { token: ben.token, body: {} });
    await api('POST', `/api/channels/${id}/typing`, { token: ben.token, body: { typing: true } });
    const newest = (await api('GET', path, { token: ana.token })).body;
    assert.deepEqual(newest.reads.map(r => r.userId), [ben.id]);
    assert.deepEqual(newest.typing, [ben.username]);
    const older = (await api('GET', `${path}?before=${newest.messages[0].seq}`, { token: ana.token })).body;
    assert.deepEqual(older.messages.map(m => m.text), ['m0', 'm1', 'm2']);
    // The rest is as in the newest page, and both lists are there (empty) for apps that read them.
    assert.deepEqual({ ...older, messages: 0, more: 0 }, { ...newest, messages: 0, more: 0, reads: [], typing: [] });
    // Not a message to look before: the newest page, with who has read it.
    for (const before of ['0', 'x', '']) {
      assert.deepEqual((await api('GET', `${path}?before=${before}`, { token: ana.token })).body.reads, newest.reads);
    }
  }
});

test('react with any emoji; your 5 most recently used come back for the reactions bar', async () => {
  const [dee, eve] = [await person('dee'), await person('eve')];
  const group = (await api('POST', '/api/groups', { token: dee.token, body: { name: 'Emoji' } })).body.group;
  await api('POST', '/api/groups/join', { token: eve.token, body: { code: group.inviteCode } });
  const channel = group.channels[0].id;
  const send = text => api('POST', `/api/channels/${channel}/messages`, { token: dee.token, body: { text } });
  const recent = async () => (await api('GET', '/api/me/emojis', { token: dee.token })).body.emojis;

  assert.deepEqual(await recent(), []);
  const message = (await send('hello')).body.message;

  // Any emoji works as a reaction, skin tones and flags too; words don't.
  for (const emoji of ['💩', '👍🏽', '🇳🇱']) {
    const reacted = await api('POST', `/api/messages/${message.id}/react`, { token: eve.token, body: { emoji } });
    assert.equal(reacted.status, 200);
    assert.equal(reacted.body.reacted, emoji);
  }
  for (const emoji of ['hi', '👍👍', '<b>']) {
    assert.equal((await api('POST', `/api/messages/${message.id}/react`, { token: eve.token, body: { emoji } })).status, 400);
  }

  // Reacting and emoji in sent messages both count; newest first, each once, at most 5.
  await api('POST', `/api/messages/${message.id}/react`, { token: dee.token, body: { emoji: '🔥' } });
  await new Promise(resolve => setTimeout(resolve, 5));
  await send('gg 😂 nice 🎉🎉 ok 👀');
  assert.deepEqual(await recent(), ['👀', '🎉', '😂', '🔥']);
  await new Promise(resolve => setTimeout(resolve, 5));
  await api('POST', `/api/messages/${message.id}/react`, { token: dee.token, body: { emoji: '💀' } });
  await new Promise(resolve => setTimeout(resolve, 5));
  await api('POST', `/api/messages/${message.id}/react`, { token: dee.token, body: { emoji: '😂' } });
  assert.deepEqual(await recent(), ['😂', '💀', '👀', '🎉', '🔥']);
  assert.deepEqual((await api('GET', '/api/me/emojis', { token: eve.token })).body.emojis, ['🇳🇱', '👍🏽', '💩']);
});

test('channel types: announcements and rules take messages from moderators only; the audit log lists what they do', async () => {
  const [ana, ben, cy] = [await person('ann2'), await person('ben2'), await person('cy2')];
  const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Typed' } })).body.group;
  for (const who of [ben, cy]) await api('POST', '/api/groups/join', { token: who.token, body: { code: group.inviteCode } });
  const make = (name, kind) => api('POST', `/api/groups/${group.id}/channels`, { token: ana.token, body: { name, kind } });
  assert.equal((await make('x', 'nonsense')).status, 400);
  const log = (await make('mod-log', 'audit')).body.channel.id;
  const news = (await make('news', 'announcement')).body.channel.id;
  const rules = (await make('rules', 'rules')).body.channel.id;
  const send = (who, channel, text) => api('POST', `/api/channels/${channel}/messages`, { token: who.token, body: { text } });
  const channels = async who => (await api('GET', `/api/groups/${group.id}`, { token: who.token })).body.group.channels;

  // Ben (no permissions) reads announcements and rules but can't write in them, and doesn't see the audit log.
  const seen = await channels(ben);
  assert.deepEqual(seen.map(c => [c.name, c.kind, c.canSend]), [['general', 'text', true], ['news', 'announcement', false], ['rules', 'rules', false]]);
  assert.equal((await send(ben, news, 'hi')).status, 403);
  assert.equal((await send(ben, rules, 'hi')).status, 403);
  assert.equal((await api('GET', `/api/channels/${log}/messages`, { token: ben.token })).status, 404);
  assert.equal((await send(ana, news, 'big news')).status, 200);

  // With Manage messages, Ben can announce (not write rules) and sees the audit log, where nobody can write.
  const role = (await api('POST', `/api/groups/${group.id}/roles`, { token: ana.token, body: { name: 'Mod', color: 1, permissions: ['manage_messages'] } })).body.group.roles.at(-1);
  await api('PUT', `/api/groups/${group.id}/members/${ben.id}/roles`, { token: ana.token, body: { roleIds: [role.id] } });
  assert.equal((await send(ben, news, 'more news')).status, 200);
  assert.equal((await send(ben, rules, 'my rules')).status, 403);
  assert.equal((await send(ana, log, 'fake')).status, 403);

  // What moderators do shows up there, and can't be deleted.
  const said = (await send(cy, group.channels[0].id, 'rude')).body.message;
  await api('DELETE', `/api/messages/${said.id}`, { token: ben.token });
  const oops = (await send(ben, group.channels[0].id, 'wrong   channel,\nsorry ' + 'x'.repeat(200))).body.message;
  await api('DELETE', `/api/messages/${oops.id}`, { token: ben.token });
  const mine = (await send(ben, group.channels[0].id, 'just for me')).body.message;
  await api('DELETE', `/api/messages/${mine.id}?for=me`, { token: ben.token });
  await api('DELETE', `/api/groups/${group.id}/members/${cy.id}?ban=1`, { token: ana.token });
  const lines = (await api('GET', `/api/channels/${log}/messages`, { token: ben.token })).body.messages;
  assert.ok(lines.every(m => m.kind === 'audit'));
  assert.deepEqual(lines.map(m => `${shownName(m.username)} ${m.text}`), [
    'ann2 made the audit log #mod-log', 'ann2 made the announcement channel #news', 'ann2 made the rules channel #rules',
    'ann2 made the role Mod', 'ann2 gave the role Mod to ben2', 'ben2 deleted a message by cy2 in #general: “rude”',
    `ben2 deleted their own message in #general: “${('wrong channel, sorry ' + 'x'.repeat(200)).slice(0, 150)}…”`, 'ann2 banned cy2',
  ]);
  assert.equal((await api('DELETE', `/api/messages/${lines[0].id}`, { token: ana.token })).status, 403);
  assert.equal((await api('POST', `/api/channels/${log}/clear`, { token: ana.token, body: { count: 5 } })).status, 403);
});

test('videos: sent like pictures, shown as a video (apps from before videos see no picture)', async () => {
  const ana = await person('vidana');
  const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Clips' } })).body.group;
  const general = group.channels[0].id;
  const upload = bytes => fetch(`${base}/api/channels/${general}/videos?width=1280&height=720`, {
    method: 'POST', headers: { authorization: 'Bearer ' + ana.token, 'content-type': 'application/octet-stream' }, body: bytes,
  });
  assert.equal((await upload(Buffer.from('not a video at all'))).status, 400);
  const mp4 = Buffer.concat([Buffer.from([0, 0, 0, 24]), Buffer.from('ftypisom'), Buffer.alloc(2048)]);
  const uploaded = await upload(mp4);
  assert.equal(uploaded.status, 200);
  const { video } = await uploaded.json();
  assert.deepEqual([video.width, video.height], [1280, 720]);
  const sent = (await api('POST', `/api/channels/${general}/messages`, { token: ana.token, body: { text: '', pictureId: video.id } })).body.message;
  assert.equal(sent.video.id, video.id);
  assert.equal(sent.picture, undefined);
  const got = await fetch(`${base}/api/pictures/${video.id}`, { headers: { authorization: 'Bearer ' + ana.token } });
  assert.equal(got.headers.get('content-type'), 'video/mp4');
  assert.equal(Buffer.from(await got.arrayBuffer()).length, mp4.length);
  // A Blob keeps Content-Length while sharing the padding. Allocating and
  // copying 251 MiB before fetch can outlast the test server's idle socket.
  const padding = new Blob([Buffer.alloc(1024 * 1024)]);
  const oversized = new Blob([mp4, ...Array(251).fill(padding)]);
  assert.equal(oversized.size, mp4.length + 251 * 1024 * 1024);
  assert.equal((await upload(oversized)).status, 413);
});

test('categories: new servers get two, channels and rooms move in and out of them, deleting one keeps what was in it', async () => {
  const [ana, ben] = [await person('catana'), await person('catben')];
  let g = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Sorted' } })).body.group;
  await api('POST', '/api/groups/join', { token: ben.token, body: { code: g.inviteCode } });
  assert.deepEqual(g.categories.map(c => c.name), ['Text channels', 'Voice rooms']);
  const [text, voice] = g.categories.map(c => c.id);
  assert.equal(g.channels[0].categoryId, text);
  assert.equal(g.rooms[0].categoryId, voice);
  assert.equal((await api('POST', `/api/groups/${g.id}/categories`, { token: ben.token, body: { name: 'Mine' } })).status, 403);
  g = (await api('POST', `/api/groups/${g.id}/categories`, { token: ana.token, body: { name: 'Games' } })).body.group;
  const games = g.categories.find(c => c.name === 'Games').id;
  // A channel made straight into a category, and one in none.
  await api('POST', `/api/groups/${g.id}/channels`, { token: ana.token, body: { name: 'clips', categoryId: games } });
  await api('POST', `/api/groups/${g.id}/channels`, { token: ana.token, body: { name: 'welcome' } });
  g = (await api('GET', `/api/groups/${g.id}`, { token: ana.token })).body.group;
  const clips = g.channels.find(c => c.name === 'clips'), welcome = g.channels.find(c => c.name === 'welcome');
  assert.equal(clips.categoryId, games);
  assert.equal(welcome.categoryId, undefined);
  // Dragged: Games first, the Lobby room into Games above #clips, #general out of any category.
  const general = g.channels.find(c => c.name === 'general'), lobby = g.rooms[0];
  g = (await api('PUT', `/api/groups/${g.id}/layout`, { token: ana.token, body: {
    categories: [games, text, voice],
    items: [{ type: 'channel', id: general.id, categoryId: null }, { type: 'channel', id: welcome.id, categoryId: null },
      { type: 'room', id: lobby.id, categoryId: games }, { type: 'channel', id: clips.id, categoryId: games }],
  } })).body.group;
  assert.deepEqual(g.categories.map(c => c.name), ['Games', 'Text channels', 'Voice rooms']);
  assert.equal(g.rooms[0].categoryId, games);
  assert.ok(g.rooms[0].position < g.channels.find(c => c.id === clips.id).position);
  assert.equal(g.channels.find(c => c.id === general.id).categoryId, undefined);
  // Deleting Games keeps its room and channel, in no category.
  g = (await api('DELETE', `/api/categories/${games}`, { token: ana.token })).body.group;
  assert.deepEqual(g.categories.map(c => c.name), ['Text channels', 'Voice rooms']);
  assert.equal(g.rooms[0].categoryId, undefined);
  assert.equal(g.channels.find(c => c.id === clips.id).categoryId, undefined);
  // A room moved back into a category, and renamed.
  g = (await api('PATCH', `/api/rooms/${lobby.id}`, { token: ana.token, body: { categoryId: voice } })).body.group;
  assert.equal(g.rooms[0].categoryId, voice);
  assert.equal(g.rooms[0].name, 'Lobby');
});

test('joining a server starts with its older messages read', async () => {
  const [poster, joiner] = [await person('oldposter'), await person('newjoiner')];
  const group = (await api('POST', '/api/groups', { token: poster.token, body: { name: 'Old Talk' } })).body.group;
  const general = group.channels[0].id;
  await api('POST', `/api/channels/${general}/messages`, { token: poster.token, body: { text: 'from before' } });
  const joined = (await api('POST', '/api/groups/join', { token: joiner.token, body: { code: group.inviteCode } })).body.group;
  assert.equal(joined.channels.find(c => c.id === general).unread, 0);
  assert.equal((await api('GET', '/api/groups', { token: joiner.token })).body.groups.find(g => g.id === group.id).unread, false);
  // What's posted after joining still lights up.
  await api('POST', `/api/channels/${general}/messages`, { token: poster.token, body: { text: 'after' } });
  const later = (await api('GET', `/api/groups/${group.id}`, { token: joiner.token })).body.group;
  assert.equal(later.channels.find(c => c.id === general).unread, 1);
});
