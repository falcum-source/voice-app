// The inbox: the messages that tagged you (an @, a role or @everyone ping, or a reply), across your servers or one.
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

test('the inbox lists what tagged you in every server, newest first, and filters by server', async () => {
  const [ana, ben, ann] = [await person('ana'), await person('ben'), await person('ana.b')];
  const server = async name => {
    const group = (await api('POST', '/api/groups', { token: ana.token, body: { name } })).body.group;
    for (const p of [ben, ann]) await api('POST', '/api/groups/join', { token: p.token, body: { code: group.inviteCode } });
    const channelId = (await api('GET', `/api/groups/${group.id}`, { token: ana.token })).body.group.channels[0].id;
    return { id: group.id, channelId };
  };
  const [one, two] = [await server('One'), await server('Two')];
  const say = async (who, where, text, replyTo) =>
    (await api('POST', `/api/channels/${where.channelId}/messages`, { token: who.token, body: { text, replyTo } })).body.message;

  const mine = await say(ana, one, 'anyone on?');
  await say(ben, one, 'just a message');
  await say(ben, one, 'hey @ana.b'); // someone else whose name starts the same
  await say(ben, one, '@ana look');
  await say(ben, one, 'yes', mine.id);
  await say(ana, two, 'talking to myself @ana');
  await say(ben, two, 'hi @Ana!');
  await api('POST', `/api/channels/${two.channelId}/read`, { token: ana.token });

  const all = (await api('GET', '/api/me/mentions', { token: ana.token })).body;
  assert.deepEqual(all.messages.map(m => [m.text, m.groupName, m.reason, Boolean(m.unread)]), [
    ['hi @Ana!', 'Two', 'mention', false],
    ['yes', 'One', 'reply', true],
    ['@ana look', 'One', 'mention', true],
  ]);
  assert.equal(all.more, false);
  assert.equal(all.messages[0].channelId, two.channelId);
  assert.equal(all.messages[0].groupId, two.id);

  const onlyOne = (await api('GET', `/api/me/mentions?groupId=${one.id}`, { token: ana.token })).body;
  assert.deepEqual(onlyOne.messages.map(m => m.text), ['yes', '@ana look']);
  assert.equal((await api('GET', '/api/me/mentions?groupId=nope', { token: ana.token })).status, 404);
  assert.deepEqual((await api('GET', '/api/me/mentions', { token: ann.token })).body.messages.map(m => m.text), ['hey @ana.b']);
});

test('the inbox pages through older ones', async () => {
  const [cat, dan] = [await person('cat'), await person('dan')];
  const group = (await api('POST', '/api/groups', { token: cat.token, body: { name: 'Lots' } })).body.group;
  await api('POST', '/api/groups/join', { token: dan.token, body: { code: group.inviteCode } });
  const channelId = (await api('GET', `/api/groups/${group.id}`, { token: cat.token })).body.group.channels[0].id;
  for (let i = 0; i < 35; i++) {
    await api('POST', `/api/channels/${channelId}/messages`, { token: dan.token, body: { text: `@cat ${i}` } });
    await api('POST', `/api/channels/${channelId}/messages`, { token: dan.token, body: { text: `filler ${i}` } });
  }
  const first = (await api('GET', '/api/me/mentions', { token: cat.token })).body;
  assert.equal(first.messages.length, 30);
  assert.equal(first.more, true);
  const second = (await api('GET', `/api/me/mentions?beforeSeq=${first.nextBeforeSeq}`, { token: cat.token })).body;
  assert.deepEqual(second.messages.map(m => m.text), ['@cat 4', '@cat 3', '@cat 2', '@cat 1', '@cat 0']);
  assert.equal(second.more, false);
});

test('tags from before you joined a server are not in your inbox or counted', async () => {
  const [owner, late] = [await person('tagowner'), await person('latejoiner')];
  const group = (await api('POST', '/api/groups', { token: owner.token, body: { name: 'Earlier' } })).body.group;
  const channelId = group.channels[0].id;
  await api('POST', `/api/channels/${channelId}/messages`, { token: owner.token, body: { text: 'waiting for @latejoiner' } });
  const joined = (await api('POST', '/api/groups/join', { token: late.token, body: { code: group.inviteCode } })).body.group;
  assert.equal(joined.channels[0].mentions, 0);
  assert.deepEqual((await api('GET', '/api/me/mentions', { token: late.token })).body.messages, []);
  await api('POST', `/api/channels/${channelId}/messages`, { token: owner.token, body: { text: 'hi @latejoiner' } });
  const inbox = (await api('GET', '/api/me/mentions', { token: late.token })).body.messages;
  assert.deepEqual(inbox.map(m => m.text), ['hi @latejoiner']);
  assert.equal((await api('GET', `/api/groups/${group.id}`, { token: late.token })).body.group.channels[0].mentions, 1);
});
