// Badges on the profile card: Destinova's admins and the app's testers (marked by an admin) can turn one on.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

let server, base;
const call = async (method, path, token, body) => {
  const response = await fetch(base + path, {
    method,
    headers: { 'content-type': 'application/json', ...(token && { authorization: `Bearer ${token}` }) },
    ...(body && { body: JSON.stringify(body) }),
  });
  return { status: response.status, body: await response.json().catch(() => null) };
};
before(async () => {
  server = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), attemptsPerMinute: 1000, adminEmails: ['boss@example.com'],
    testersBefore: 0 }).listen(0); // as after Destinova goes public: only marked testers
  await new Promise(resolve => server.once('listening', resolve));
  base = `http://127.0.0.1:${server.address().port}`;
});
after(() => { server.closeAllConnections(); server.close(); });

test('admins and testers can show a badge on their profile card', async () => {
  const signUp = async (email, username) =>
    (await call('POST', '/api/signup', null, { email, username, password: 'hunter2hunter2', acceptedTerms: true })).body;
  const boss = await signUp('boss@example.com', 'boss');
  const tess = await signUp('t@example.com', 'tess');
  const other = await signUp('o@example.com', 'other');
  // All in one server, so they can open each other's cards.
  const group = (await call('POST', '/api/groups', boss.token, { name: 'Team' })).body.group;
  for (const who of [tess, other]) await call('POST', '/api/groups/join', who.token, { code: group.inviteCode });
  const card = async (who, of) => (await call('GET', `/api/users/${of.user.id}`, who.token)).body.user.badges;

  // Nothing shows until they turn it on, and nobody can turn on a badge they don't hold.
  assert.deepEqual((await call('GET', '/api/me', boss.token)).body.badges, { available: ['admin'], shown: [] });
  assert.equal(await card(other, boss), undefined);
  assert.deepEqual((await call('PUT', '/api/me/badges', other.token, { badges: ['admin', 'tester'] })).body.badges,
    { available: [], shown: [] });
  assert.equal(await card(boss, other), undefined);

  assert.deepEqual((await call('PUT', '/api/me/badges', boss.token, { badges: ['admin'] })).body.badges.shown, ['admin']);
  assert.deepEqual(await card(other, boss), ['admin']);

  // Only an admin marks testers.
  assert.equal((await call('POST', '/api/admin/testers', other.token, { name: 'tess' })).status, 403);
  const marked = await call('POST', '/api/admin/testers', boss.token, { name: 'tess' });
  assert.equal(marked.status, 200);
  assert.match(marked.body.testers[0].username, /^tess#/);
  assert.deepEqual((await call('GET', '/api/me', tess.token)).body.badges.available, ['tester']);
  await call('PUT', '/api/me/badges', tess.token, { badges: ['tester'] });
  assert.deepEqual(await card(other, tess), ['tester']);

  // No longer a tester: the badge goes.
  await call('DELETE', `/api/admin/testers/${tess.user.id}`, boss.token);
  assert.equal(await card(other, tess), undefined);
  assert.equal((await call('GET', '/api/admin/admins', boss.token)).body.testers.length, 0);
});

test('until Destinova goes public every account is a tester, until an admin takes it off', async () => {
  const early = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), attemptsPerMinute: 1000,
    adminEmails: ['boss@example.com'] }).listen(0);
  await new Promise(resolve => early.once('listening', resolve));
  const at = base;
  base = `http://127.0.0.1:${early.address().port}`;
  try {
    const signUp = async (email, username) =>
      (await call('POST', '/api/signup', null, { email, username, password: 'hunter2hunter2', acceptedTerms: true })).body;
    const boss = await signUp('boss@example.com', 'boss');
    const ola = await signUp('ola@example.com', 'ola');
    assert.deepEqual((await call('GET', '/api/me', ola.token)).body.badges.available, ['tester']);
    assert.ok((await call('GET', '/api/admin/admins', boss.token)).body.testers.some(t => t.id === ola.user.id));
    // The review account isn't one.
    assert.ok(!(await call('GET', '/api/admin/admins', boss.token)).body.testers.some(t => /review/.test(t.username)));

    await call('DELETE', `/api/admin/testers/${ola.user.id}`, boss.token);
    assert.deepEqual((await call('GET', '/api/me', ola.token)).body.badges.available, []);
    assert.ok(!(await call('GET', '/api/admin/admins', boss.token)).body.testers.some(t => t.id === ola.user.id));
    await call('POST', '/api/admin/testers', boss.token, { name: 'ola' });
    assert.deepEqual((await call('GET', '/api/me', ola.token)).body.badges.available, ['tester']);
  } finally {
    base = at;
    early.closeAllConnections();
    early.close();
  }
});
