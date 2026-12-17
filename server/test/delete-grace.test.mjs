// Deleting an account closes it for 7 days first: signing in again brings it all back; after that it's gone for good.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

async function start(options = {}) {
  const server = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), attemptsPerMinute: 1000, messagesPer10s: 1000, ...options }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  const base = `http://127.0.0.1:${server.address().port}`;
  const api = async (method, path, { token, body } = {}) => {
    const response = await fetch(base + path, {
      method, headers: { 'content-type': 'application/json', ...(token && { authorization: 'Bearer ' + token }) },
      ...(body && { body: JSON.stringify(body) }),
    });
    return { status: response.status, body: await response.json().catch(() => null) };
  };
  const person = async username => {
    const { body } = await api('POST', '/api/signup', { body: { email: `${username}@example.com`, username, password: 'password123' } });
    return { token: body.token, id: body.user.id };
  };
  return { api, person, stop: () => { server.closeAllConnections(); server.close(); } };
}

test('a deleted account is closed for 7 days, and signing in brings it back with its server', async () => {
  const { api, person, stop } = await start();
  try {
    const [ana, ben] = [await person('gana'), await person('gben')];
    const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Kept' } })).body.group;
    await api('POST', '/api/groups/join', { token: ben.token, body: { code: group.inviteCode } });

    const before = Date.now();
    const deleted = await api('DELETE', '/api/me', { token: ana.token, body: { password: 'password123' } });
    assert.equal(deleted.status, 200);
    const days = (deleted.body.deleteAt - before) / 86400e3;
    assert.ok(days > 6.99 && days < 7.01, String(days));

    // Closed: signed out, but the server is still there for everyone in it, and the name and email stay taken.
    assert.equal((await api('GET', '/api/me', { token: ana.token })).status, 401);
    assert.equal((await api('GET', `/api/groups/${group.id}`, { token: ben.token })).status, 200);
    assert.notEqual((await api('POST', '/api/signup', { body: { email: 'gana@example.com', username: 'other', password: 'password123' } })).status, 200);

    // The test site checking a live password leaves it closed.
    assert.equal((await api('POST', '/api/login', { body: { login: 'gana@example.com', password: 'password123', keepClosed: true } })).status, 401);
    assert.equal((await api('GET', `/api/groups/${group.id}`, { token: ben.token })).status, 200);
    const back = await api('POST', '/api/login', { body: { login: 'gana@example.com', password: 'password123' } });
    assert.equal(back.status, 200);
    assert.equal(back.body.deletionCancelled, true);
    const again = (await api('GET', `/api/groups/${group.id}`, { token: back.body.token })).body.group;
    assert.equal(again.isOwner, true);
    assert.equal(again.members.length, 2);
    // A normal sign-in later says nothing about it.
    assert.equal((await api('POST', '/api/login', { body: { login: 'gana@example.com', password: 'password123' } })).body.deletionCancelled, undefined);
  } finally {
    stop();
  }
});

test('once the time is up the account and its servers are deleted for good', async () => {
  const { api, person, stop } = await start({ accountGraceMs: 100, deletionCheckMs: 50 });
  try {
    const [ana, ben] = [await person('hana'), await person('hben')];
    const group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Goes' } })).body.group;
    await api('POST', '/api/groups/join', { token: ben.token, body: { code: group.inviteCode } });
    assert.equal((await api('DELETE', '/api/me', { token: ana.token, body: { password: 'password123' } })).status, 200);
    await new Promise(resolve => setTimeout(resolve, 400));
    assert.equal((await api('POST', '/api/login', { body: { login: 'hana@example.com', password: 'password123' } })).status, 401);
    assert.equal((await api('GET', `/api/groups/${group.id}`, { token: ben.token })).status, 404);
    // The name and email are free again.
    assert.equal((await api('POST', '/api/signup', { body: { email: 'hana@example.com', username: 'hana', password: 'password123' } })).status, 200);
  } finally {
    stop();
  }
});
