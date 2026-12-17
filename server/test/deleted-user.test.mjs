// Deleting an account keeps that person's messages in servers they didn't own, shown as from "Deleted user".
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase, shownName } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

let server, base;
before(async () => {
  server = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), attemptsPerMinute: 1000, messagesPer10s: 1000, accountGraceMs: 0 }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  base = `http://127.0.0.1:${server.address().port}`;
});
after(() => { server.closeAllConnections(); server.close(); });

async function api(method, path, { token, body } = {}) {
  const response = await fetch(base + path, {
    method, headers: { 'content-type': 'application/json', ...(token && { authorization: 'Bearer ' + token }) },
    ...(body && { body: JSON.stringify(body) }),
  });
  return { status: response.status, body: await response.json().catch(() => null) };
}
async function person(username) {
  const { body } = await api('POST', '/api/signup', { body: { email: `${username}@example.com`, username, password: 'password123' } });
  return { token: body.token, id: body.user.id, username: body.user.username };
}

test('a deleted account’s messages stay, from "Deleted user", and no one can sign in as or add that', async () => {
  const [ana, ben] = [await person('xana'), await person('xben')];
  const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Stays' } })).body.group;
  await api('POST', '/api/groups/join', { token: ben.token, body: { code: group.inviteCode } });
  const channel = (await api('GET', `/api/groups/${group.id}`, { token: ana.token })).body.group.channels[0].id;
  const said = (await api('POST', `/api/channels/${channel}/messages`, { token: ben.token, body: { text: 'still here' } })).body.message;
  await api('POST', `/api/channels/${channel}/messages`, { token: ana.token, body: { text: 'reply', replyTo: said.id } });

  assert.equal((await api('DELETE', '/api/me', { token: ben.token, body: { password: 'password123' } })).status, 200);
  const messages = (await api('GET', `/api/channels/${channel}/messages`, { token: ana.token })).body.messages;
  const kept = messages.find(m => m.id === said.id);
  assert.equal(kept.text, 'still here');
  assert.equal(shownName(kept.username), 'Deleted user');
  assert.equal(kept.mine, false);

  assert.equal((await api('POST', '/api/login', { body: { login: 'Deleted user', password: '' } })).status, 401);
  assert.notEqual((await api('POST', '/api/friends', { token: ana.token, body: { username: 'Deleted user' } })).status, 200);
  // The name ben had is free again.
  assert.equal((await api('POST', '/api/signup', { body: { email: 'new@example.com', username: 'xben', password: 'password123' } })).status, 200);
});
