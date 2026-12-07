// Friends: requests by username, accepting, declining, unfriending, blocking, and adding a friend to a group.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase, shownName } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

let server, base;
before(async () => {
  server = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), attemptsPerMinute: 1000 }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  base = `http://127.0.0.1:${server.address().port}`;
});
after(() => server.close());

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
const names = list => list.map(u => shownName(u.username));

test('request, accept, add to a group, unfriend', async () => {
  const [ana, ben, cy] = [await person('ana'), await person('ben'), await person('cy')];

  assert.equal((await api('POST', '/api/friends', { token: ana.token, body: { username: 'nobody#1234' } })).status, 404);
  assert.equal((await api('POST', '/api/friends', { token: ana.token, body: { username: ana.username } })).status, 400);
  // Only the name isn't enough: the # number is needed.
  assert.equal((await api('POST', '/api/friends', { token: ana.token, body: { username: 'ben' } })).status, 400);

  const sent = await api('POST', '/api/friends', { token: ana.token, body: { username: ben.username.toUpperCase() } });
  assert.equal(sent.status, 200);
  assert.deepEqual(names(sent.body.outgoing), ['ben']);
  assert.deepEqual(names((await api('GET', '/api/friends', { token: ben.token })).body.incoming), ['ana']);

  // Ben accepts: both see each other as friends and the request is gone.
  const accepted = await api('POST', `/api/friends/${ana.id}/accept`, { token: ben.token });
  assert.deepEqual(names(accepted.body.friends), ['ana']);
  assert.deepEqual(accepted.body.incoming, []);
  const anaList = (await api('GET', '/api/friends', { token: ana.token })).body;
  assert.deepEqual(names(anaList.friends), ['ben']);
  assert.deepEqual(anaList.outgoing, []);

  // Asking someone who already asked you makes you friends at once.
  await api('POST', '/api/friends', { token: cy.token, body: { username: ana.username } });
  const mutual = await api('POST', '/api/friends', { token: ana.token, body: { username: cy.username } });
  assert.match(mutual.body.message, /now friends/);
  assert.deepEqual(names(mutual.body.friends), ['ben', 'cy']);

  // Ana adds Ben to her group; Cy (not Ben's friend) can't be added by Ben.
  const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Squad' } })).body.group;
  const added = await api('POST', `/api/groups/${group.id}/members`, { token: ana.token, body: { userId: ben.id } });
  assert.equal(added.status, 200);
  assert.deepEqual(names(added.body.group.members), ['ana', 'ben']);
  assert.equal((await api('POST', `/api/groups/${group.id}/members`, { token: ana.token, body: { userId: ben.id } })).status, 400);
  assert.equal((await api('POST', `/api/groups/${group.id}/members`, { token: ben.token, body: { userId: cy.id } })).status, 404);
  assert.equal((await api('GET', `/api/groups/${group.id}`, { token: ben.token })).status, 200);

  // A banned person can't be added back.
  await api('DELETE', `/api/groups/${group.id}/members/${ben.id}?ban=1`, { token: ana.token });
  assert.equal((await api('POST', `/api/groups/${group.id}/members`, { token: ana.token, body: { userId: ben.id } })).status, 403);

  // Unfriending works from either side.
  await api('DELETE', `/api/friends/${ana.id}`, { token: ben.token });
  assert.deepEqual(names((await api('GET', '/api/friends', { token: ana.token })).body.friends), ['cy']);
});

test('declining, cancelling and blocking', async () => {
  const [dee, eli] = [await person('dee'), await person('eli')];
  await api('POST', '/api/friends', { token: dee.token, body: { username: eli.username } });
  await api('DELETE', `/api/friends/${dee.id}`, { token: eli.token });
  assert.deepEqual((await api('GET', '/api/friends', { token: dee.token })).body.outgoing, [], 'declined');

  // Blocking ends a friendship, and the blocked person's requests never arrive.
  await api('POST', '/api/friends', { token: dee.token, body: { username: eli.username } });
  await api('POST', `/api/friends/${dee.id}/accept`, { token: eli.token });
  await api('POST', `/api/blocks/${dee.id}`, { token: eli.token });
  assert.deepEqual((await api('GET', '/api/friends', { token: dee.token })).body.friends, []);
  const again = await api('POST', '/api/friends', { token: dee.token, body: { username: eli.username } });
  assert.equal(again.status, 200);
  assert.deepEqual((await api('GET', '/api/friends', { token: eli.token })).body.incoming, []);
  // And Eli has to unblock before asking Dee.
  assert.equal((await api('POST', '/api/friends', { token: eli.token, body: { username: dee.username } })).status, 400);
});
