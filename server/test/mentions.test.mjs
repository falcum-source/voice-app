// In servers, new messages only light a channel up; @mentions of you and replies to you are counted.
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
  return { token: body.token, id: body.user.id, username: body.user.username };
}

test('a server counts only mentions and replies; other messages just mark the channel', async () => {
  const [ana, ben, ann] = [await person('ana'), await person('ben'), await person('ana.b')];
  const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Squad' } })).body.group;
  for (const p of [ben, ann]) await api('POST', '/api/groups/join', { token: p.token, body: { code: group.inviteCode } });
  const channelId = (await api('GET', `/api/groups/${group.id}`, { token: ana.token })).body.group.channels[0].id;
  const say = (who, text, replyTo) => api('POST', `/api/channels/${channelId}/messages`, { token: who.token, body: { text, replyTo } });
  const mine = (await say(ana, 'anyone on?')).body.message;
  await api('POST', `/api/channels/${channelId}/read`, { token: ana.token });
  const channel = async () => (await api('GET', `/api/groups/${group.id}`, { token: ana.token })).body.group.channels[0];
  const listed = async () => (await api('GET', '/api/groups', { token: ana.token })).body.groups[0];

  await say(ben, 'just a message');
  await say(ben, 'hey @ana.b'); // someone else whose name starts the same
  await say(ben, 'mail me at x@ana.com');
  assert.deepEqual([(await channel()).unread, (await channel()).mentions], [3, 0]);
  assert.deepEqual([(await listed()).unread, (await listed()).mentions], [true, 0]);

  await say(ben, '@ANA you coming?');
  assert.equal((await listed()).latest.channel, 'general');
  const reply = (await say(ben, 'yes', mine.id)).body.message;
  assert.equal((await channel()).mentions, 2);
  assert.deepEqual([(await listed()).unread, (await listed()).mentions, (await listed()).tags], [true, 2, 1]); // one @, one reply
  // The newest one, for the notification: who sent it and its words.
  assert.deepEqual((await listed()).latest, { channelId, messageId: reply.id, username: ben.username, channel: 'general', text: 'yes' });
  assert.equal((await api('GET', `/api/groups/${group.id}`, { token: ann.token })).body.group.channels[0].mentions, 1);

  // Opening the channel clears both.
  await api('POST', `/api/channels/${channelId}/read`, { token: ana.token });
  assert.deepEqual([(await channel()).unread, (await channel()).mentions], [0, 0]);
  assert.deepEqual([(await listed()).unread, (await listed()).mentions], [false, 0]);
  assert.equal((await listed()).latest, undefined);
});

test('a reply sent with its ping off does not count or show in the inbox', async () => {
  const [ana, ben] = [await person('ana2'), await person('ben2')];
  const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Quiet' } })).body.group;
  await api('POST', '/api/groups/join', { token: ben.token, body: { code: group.inviteCode } });
  const channelId = (await api('GET', `/api/groups/${group.id}`, { token: ana.token })).body.group.channels[0].id;
  const say = (who, body) => api('POST', `/api/channels/${channelId}/messages`, { token: who.token, body });
  const mine = (await say(ana, { text: 'anyone on?' })).body.message;
  await api('POST', `/api/channels/${channelId}/read`, { token: ana.token });
  const channel = async () => (await api('GET', `/api/groups/${group.id}`, { token: ana.token })).body.group.channels[0];

  const quiet = (await say(ben, { text: 'yes', replyTo: mine.id, replyPing: false })).body.message;
  assert.equal(quiet.replyPing, false);
  assert.equal(quiet.replyTo.id, mine.id);
  assert.deepEqual([(await channel()).unread, (await channel()).mentions], [1, 0]);
  assert.equal((await api('GET', '/api/me/mentions', { token: ana.token })).body.messages.length, 0);

  // Still pinged when it also @names you; and an ordinary reply pings.
  await say(ben, { text: 'right @ana2?', replyTo: mine.id, replyPing: false });
  await say(ben, { text: 'ok', replyTo: mine.id });
  assert.equal((await channel()).mentions, 2);
});

test('a mention you deleted for yourself no longer counts', async () => {
  const [ana, ben] = [await person('ana3'), await person('ben3')];
  const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Hidden' } })).body.group;
  await api('POST', '/api/groups/join', { token: ben.token, body: { code: group.inviteCode } });
  const channelId = group.channels[0].id;
  const message = (await api('POST', `/api/channels/${channelId}/messages`, { token: ben.token, body: { text: 'hi @ana3' } })).body.message;
  const channel = async () => (await api('GET', `/api/groups/${group.id}`, { token: ana.token })).body.group.channels[0];
  const listed = async () => (await api('GET', '/api/groups', { token: ana.token })).body.groups[0];
  assert.deepEqual([(await channel()).unread, (await channel()).mentions, (await listed()).mentions], [1, 1, 1]);
  await api('DELETE', `/api/messages/${message.id}?for=me`, { token: ana.token });
  assert.deepEqual([(await channel()).unread, (await channel()).mentions, (await listed()).mentions], [0, 0, 0]);
});
