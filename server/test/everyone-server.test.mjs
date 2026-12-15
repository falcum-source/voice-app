// AUTO_JOIN_INVITE: everyone already here is put in the server once, new accounts as they're made, and leaving sticks.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase, shownName } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

async function start(db, autoJoinInvite) {
  const server = createApp({ db, liveKit: liveKit({}), attemptsPerMinute: 1000, messagesPer10s: 1000, autoJoinInvite }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  const base = `http://127.0.0.1:${server.address().port}`;
  const api = async (method, path, { token, body } = {}) => {
    const response = await fetch(base + path, { method, headers: { 'content-type': 'application/json', ...(token && { authorization: 'Bearer ' + token }) },
      ...(body && { body: JSON.stringify(body) }) });
    return { status: response.status, body: await response.json().catch(() => null) };
  };
  const person = async username => (await api('POST', '/api/signup', { body: { email: `${username}@example.com`, username, password: 'password123' } })).body;
  const stop = () => { server.closeAllConnections(); server.close(); };
  return { api, person, stop };
}

test('everyone is put in the invite’s server; leaving sticks', async () => {
  const db = openDatabase(':memory:');
  let s = await start(db, null);
  const owner = await s.person('eowner');
  const old = await s.person('eold');
  const group = (await s.api('POST', '/api/groups', { token: owner.token, body: { name: 'Everyone' } })).body.group;
  s.stop();

  s = await start(db, `https://destinovacall.com/invite/${group.inviteCode}`);
  const members = async () => (await s.api('GET', `/api/groups/${group.id}`, { token: owner.token })).body.group.members.map(m => shownName(m.user?.username ?? m.username)).sort();
  assert.deepEqual(await members(), ['eold', 'eowner']);
  const log = (await s.api('POST', `/api/groups/${group.id}/channels`, { token: owner.token, body: { name: 'log', kind: 'audit' } })).body.channel.id;
  const fresh = await s.person('enew');
  assert.deepEqual(await members(), ['enew', 'eold', 'eowner']);
  // A new account put in automatically shows in the audit log.
  const lines = (await s.api('GET', `/api/channels/${log}/messages`, { token: owner.token })).body.messages.map(m => m.text);
  assert.ok(lines.includes('joined (new account, put in this server automatically)'), lines.join(' | '));
  await s.api('POST', `/api/groups/${group.id}/leave`, { token: old.token });
  await s.api('POST', `/api/groups/${group.id}/leave`, { token: fresh.token });
  s.stop();

  // Starting again doesn't put back those who left.
  s = await start(db, group.inviteCode);
  assert.deepEqual(await members(), ['eowner']);
  s.stop();
});

test('levels are turned on in the invite’s server once, and stay off if its owner turns them off', async () => {
  const db = openDatabase(':memory:');
  let s = await start(db, null);
  const owner = await s.person('lowner');
  const group = (await s.api('POST', '/api/groups', { token: owner.token, body: { name: 'Everyone' } })).body.group;
  const levelsOn = async () => (await s.api('GET', `/api/groups/${group.id}`, { token: owner.token })).body.group.settings.levelsOn;
  assert.equal(await levelsOn(), false);
  s.stop();

  s = await start(db, group.inviteCode);
  assert.equal(await levelsOn(), true);
  await s.api('PATCH', `/api/groups/${group.id}/settings`, { token: owner.token, body: { levelsOn: false } });
  s.stop();

  s = await start(db, group.inviteCode);
  assert.equal(await levelsOn(), false);
  s.stop();
});

test('changing the server’s invite link keeps putting new people in, without putting back those who left', async () => {
  const db = openDatabase(':memory:');
  let s = await start(db, null);
  const owner = await s.person('cowner');
  const left = await s.person('cleft');
  const group = (await s.api('POST', '/api/groups', { token: owner.token, body: { name: 'Everyone' } })).body.group;
  s.stop();

  // Recorded the old way (by code only), as servers did before the server itself was remembered.
  s = await start(db, group.inviteCode);
  db.prepare('UPDATE everyone_joined SET group_id = NULL').run();
  db.prepare('UPDATE everyone_levels SET group_id = NULL').run();
  await s.api('POST', `/api/groups/${group.id}/leave`, { token: left.token });
  s.stop();

  db.prepare('UPDATE groups SET invite_code = ? WHERE id = ?').run('NEWLINK', group.id);
  s = await start(db, 'https://destinovacall.com/invite/NEWLINK');
  const members = async () => (await s.api('GET', `/api/groups/${group.id}`, { token: owner.token })).body.group.members.map(m => shownName(m.user?.username ?? m.username)).sort();
  assert.deepEqual(await members(), ['cowner']);
  await s.person('cnew');
  assert.deepEqual(await members(), ['cnew', 'cowner']);
  s.stop();

  // The link changed again without the setting following: the remembered server is still used.
  db.prepare('UPDATE groups SET invite_code = ? WHERE id = ?').run('OTHERLINK', group.id);
  s = await start(db, 'NEWLINK');
  await s.person('clater');
  assert.deepEqual(await members(), ['clater', 'cnew', 'cowner']);
  s.stop();
});
