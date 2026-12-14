// Owners (ADMIN_EMAILS) can make other people admins from the app, and take it away again.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

let server, base;
const call = (method, path, token, body) => fetch(base + path, {
  method,
  headers: { 'content-type': 'application/json', ...(token && { authorization: `Bearer ${token}` }) },
  ...(body && { body: JSON.stringify(body) }),
});
before(async () => {
  server = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), attemptsPerMinute: 1000, mail: { ready: false, trustTestOwners: true }, adminEmails: ['boss@example.com'] }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  base = `http://127.0.0.1:${server.address().port}`;
});
after(() => { server.closeAllConnections(); server.close(); });

test('owners make and remove admins, who can then see the admin pages', async () => {
  const signUp = async (email, username) =>
    (await (await call('POST', '/api/signup', null, { email, username, password: 'hunter2hunter2', acceptedTerms: true })).json()).token;
  const boss = await signUp('boss@example.com', 'boss');
  const helper = await signUp('h@example.com', 'helper');
  const other = await signUp('o@example.com', 'other');

  assert.equal((await call('GET', '/api/admin/stats', helper)).status, 403);
  assert.equal((await call('POST', '/api/admin/admins', helper, { name: 'other' })).status, 403);
  assert.equal((await call('POST', '/api/admin/admins', boss, { name: 'nobody' })).status, 404);

  const made = await (await call('POST', '/api/admin/admins', boss, { name: 'helper' })).json();
  assert.equal(made.admins.length, 1);
  assert.match(made.admins[0].username, /^helper#\d{4}$/);
  assert.match(made.owners[0], /^boss#/);

  const me = await (await call('GET', '/api/me', helper)).json();
  assert.equal(me.admin, true);
  assert.equal(me.owner, false);
  assert.equal((await call('GET', '/api/admin/stats', helper)).status, 200);
  assert.equal((await call('GET', '/api/admin/crash-reports', helper)).status, 200);
  assert.equal((await call('GET', '/api/admin/reports', helper)).status, 200);
  assert.equal((await call('GET', '/api/admin/admins', helper)).status, 200);
  // An admin who isn't an owner can't make more admins.
  assert.equal((await call('POST', '/api/admin/admins', helper, { name: 'other' })).status, 403);
  assert.equal((await call('GET', '/api/admin/stats', other)).status, 403);

  const removed = await (await call('DELETE', `/api/admin/admins/${made.admins[0].id}`, boss)).json();
  assert.equal(removed.admins.length, 0);
  assert.equal((await call('GET', '/api/admin/stats', helper)).status, 403);
  assert.equal((await (await call('GET', '/api/me', boss)).json()).owner, true);
});
