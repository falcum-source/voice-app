// Text channels: making them, sending, replies, reactions, "Seen by", typing, editing, deleting and live updates.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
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
  return { token: body.token, id: body.user.id, username };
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

  const first = (await api('POST', `/api/channels/${general}/messages`, { token: ana.token, body: { text: '  hello   squad ' } })).body.message;
  assert.equal(first.text, 'hello   squad');
  assert.equal(first.mine, true);

  // Ben sees it as unread, in the group and in the group list.
  let benGroup = (await api('GET', `/api/groups/${group.id}`, { token: ben.token })).body.group;
  assert.equal(benGroup.channels.find(c => c.id === general).unread, 1);
  assert.equal((await api('GET', '/api/groups', { token: ben.token })).body.groups[0].unread, true);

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
  assert.deepEqual(woke.reads.map(r => [r.username, r.seq]), [['ben', reply.seq]]);
  benGroup = (await api('GET', `/api/groups/${group.id}`, { token: ben.token })).body.group;
  assert.equal(benGroup.channels.find(c => c.id === general).unread, 0);

  // Typing shows for the others, not yourself, and stops when told.
  await api('POST', `/api/channels/${general}/typing`, { token: ben.token, body: { typing: true } });
  assert.deepEqual((await api('GET', `/api/channels/${general}/messages`, { token: ana.token })).body.typing, ['ben']);
  assert.deepEqual((await api('GET', `/api/channels/${general}/messages`, { token: ben.token })).body.typing, []);
  await api('POST', `/api/channels/${general}/typing`, { token: ben.token, body: { typing: false } });
  assert.deepEqual((await api('GET', `/api/channels/${general}/messages`, { token: ana.token })).body.typing, []);

  // Reactions: one per person; the same one again takes it off; only the six.
  assert.equal((await api('POST', `/api/messages/${first.id}/react`, { token: ben.token, body: { emoji: 'lol' } })).status, 400);
  await api('POST', `/api/messages/${first.id}/react`, { token: ben.token, body: { emoji: '❤️' } });
  await api('POST', `/api/messages/${first.id}/react`, { token: ana.token, body: { emoji: '❤️' } });
  await api('POST', `/api/messages/${first.id}/react`, { token: ben.token, body: { emoji: '😂' } });
  let page = (await api('GET', `/api/channels/${general}/messages`, { token: ana.token })).body;
  assert.deepEqual(page.messages[0].reactions, [{ emoji: '❤️', users: ['ana'], mine: true }, { emoji: '😂', users: ['ben'], mine: false }]);
  await api('POST', `/api/messages/${first.id}/react`, { token: ben.token, body: { emoji: '😂' } });
  page = (await api('GET', `/api/channels/${general}/messages`, { token: ana.token })).body;
  assert.deepEqual(page.messages[0].reactions.map(r => r.emoji), ['❤️']);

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
  page = (await api('GET', `/api/channels/${general}/messages`, { token: ana.token })).body;
  assert.equal(page.messages[0].deleted, true);
  assert.equal(page.messages[0].text, '');
  assert.deepEqual(page.messages[0].reactions, []);
  assert.equal(page.messages[1].replyTo.deleted, true);
  await api('DELETE', `/api/messages/${reply.id}`, { token: ana.token });
  assert.equal((await api('GET', `/api/channels/${general}/messages`, { token: ben.token })).body.messages[0].deleted, true);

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
