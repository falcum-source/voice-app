// Join as a guest: only where it's turned on (the test site), with a name and no email.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase, shownName } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

let on, off, onBase, offBase;
before(async () => {
  on = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), attemptsPerMinute: 1000, guests: true }).listen(0);
  off = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), attemptsPerMinute: 1000 }).listen(0);
  await Promise.all([on, off].map(s => new Promise(resolve => s.once('listening', resolve))));
  onBase = `http://127.0.0.1:${on.address().port}`;
  offBase = `http://127.0.0.1:${off.address().port}`;
});
after(() => { for (const s of [on, off]) { s.closeAllConnections(); s.close(); } });

async function api(base, method, path, { token, body } = {}) {
  const response = await fetch(base + path, {
    method, headers: { 'content-type': 'application/json', ...(token && { authorization: 'Bearer ' + token }) },
    ...(body && { body: JSON.stringify(body) }),
  });
  return { status: response.status, body: await response.json() };
}

test('a guest joins with only a name where guests are on', async () => {
  assert.equal((await api(onBase, 'GET', '/api/health')).body.guests, true);
  const joined = await api(onBase, 'POST', '/api/guest', { body: { username: 'Ado', password: 'random-password-1' } });
  assert.equal(joined.status, 200);
  assert.equal(shownName(joined.body.user.username), 'Ado');
  const me = await api(onBase, 'GET', '/api/me', { token: joined.body.token });
  assert.equal(me.status, 200);
  assert.match(me.body.user.email, /@guest\.test$/);
  // Two guests can have the same name.
  assert.equal((await api(onBase, 'POST', '/api/guest', { body: { username: 'Ado', password: 'random-password-2' } })).status, 200);
  assert.equal((await api(onBase, 'POST', '/api/guest', { body: { username: 'x', password: 'random-password-3' } })).status, 400);
});

test('guests are off elsewhere', async () => {
  assert.equal((await api(offBase, 'GET', '/api/health')).body.guests, false);
  assert.equal((await api(offBase, 'POST', '/api/guest', { body: { username: 'Ado', password: 'random-password-1' } })).status, 404);
});
