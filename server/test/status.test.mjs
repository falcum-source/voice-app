// Statuses: online while the app is in touch, the one you chose (do not disturb, or offline to look away), and offline
// once the app has gone quiet.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

let server, base;
before(async () => {
  server = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), attemptsPerMinute: 1000, onlineMs: 300 }).listen(0);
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

test('members show online, do not disturb or offline', async () => {
  const [ana, ben] = [await person('ana'), await person('ben')];
  const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Squad' } })).body.group;
  await api('POST', '/api/groups/join', { token: ben.token, body: { code: group.inviteCode } });
  const statusOfBen = async () =>
    (await api('GET', `/api/groups/${group.id}`, { token: ana.token })).body.group.members.find(m => m.id === ben.id).status;

  assert.equal(await statusOfBen(), 'online');
  assert.equal((await api('PUT', '/api/me/status', { token: ben.token, body: { status: 'busy' } })).status, 400);
  assert.equal((await api('PUT', '/api/me/status', { token: ben.token, body: { status: 'dnd' } })).status, 200);
  assert.equal(await statusOfBen(), 'dnd');
  assert.equal((await api('GET', '/api/me', { token: ben.token })).body.user.status, 'dnd');
  assert.equal((await api('GET', `/api/users/${ben.id}`, { token: ana.token })).body.user.status, 'dnd');

  await api('PUT', '/api/me/status', { token: ben.token, body: { status: 'offline' } });
  assert.equal(await statusOfBen(), 'offline'); // looks offline though his app is open

  await api('PUT', '/api/me/status', { token: ben.token, body: { status: 'online' } });
  assert.equal(await statusOfBen(), 'online');
  await new Promise(resolve => setTimeout(resolve, 400)); // ben's app goes quiet
  assert.equal(await statusOfBen(), 'offline');
  await api('GET', '/api/me', { token: ben.token }); // and comes back
  assert.equal(await statusOfBen(), 'online');
});
