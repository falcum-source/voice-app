// A server's people are read from the database once for everyone who asks, and again as soon as anything was written.
import { test } from 'node:test';
import { once } from 'node:events';
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

test('everyone asking for a server shares its member rows, and every change to them shows at once', async t => {
  const dir = mkdtempSync(join(tmpdir(), 'destinova-members-'));
  const db = openDatabase(dir);
  let reads = 0;
  const prepare = db.prepare.bind(db);
  db.prepare = sql => {
    const query = prepare(sql), all = query.all.bind(query);
    if (sql.includes('SELECT u.id, u.username, u.status FROM members m')) query.all = (...args) => { reads++; return all(...args); };
    return query;
  };
  const server = createApp({ db, liveKit: liveKit({}), attemptsPerMinute: 1000 }).listen(0, '127.0.0.1');
  t.after(() => { server.closeAllConnections(); server.close(); rmSync(dir, { recursive: true, force: true }); });
  await once(server, 'listening');
  async function api(user, path, body, method = body ? 'POST' : 'GET') {
    const response = await fetch(`http://127.0.0.1:${server.address().port}/api/${path}`, {
      method, headers: { 'content-type': 'application/json', ...(user && { authorization: 'Bearer ' + user.token }) },
      body: body && JSON.stringify(body),
    });
    const data = await response.json();
    assert.equal(response.status, 200, `${path}: ${data.error}`);
    return data;
  }
  async function signUp(username) {
    const { user, token } = await api(null, 'signup', { username, email: username + '@example.com', password: 'password123' });
    return { id: user.id, username: user.username, token };
  }
  const [ana, ben, cy, dan] = [await signUp('ana'), await signUp('ben'), await signUp('cy'), await signUp('dan')];
  const { group } = await api(ana, 'groups', { name: 'Team' });
  const other = (await api(cy, 'groups', { name: 'Other' })).group;
  for (const user of [ben, cy]) await api(user, 'groups/join', { code: group.inviteCode });
  const path = `groups/${group.id}`;
  const look = async (who = ana) => (await api(who, path)).group;
  const member = async (id, who) => (await look(who)).members.find(m => m.id === id);

  await look();
  let before = reads;
  for (const who of [ana, ben, cy, ana]) assert.equal((await look(who)).members.length, 3);
  assert.equal(reads - before, 0, 'the same rows for everyone');
  // Another server's people are its own.
  assert.deepEqual((await api(cy, `groups/${other.id}`)).group.members.map(m => m.id), [cy.id]);
  before = reads;
  assert.equal((await look()).members.length, 3);
  assert.equal(reads - before, 0, 'kept next to another server');

  // How someone is isn't in the database: it changes with the rows still kept, and only for those who may see it.
  await api(ben, `restricts/${cy.id}`, {});
  await look();
  before = reads;
  assert.deepEqual([(await member(ben.id)).status, (await member(ben.id, cy)).status, (await member(ben.id)).status], ['online', 'offline', 'online']);
  assert.equal(reads - before, 0);

  await api(ana, `${path}/members/${ben.id}/nickname`, { nickname: 'Benny' }, 'PUT');
  assert.equal((await member(ben.id)).nickname, 'Benny');
  const role = (await api(ana, `${path}/roles`, { name: 'Pilots', color: '#ff0000' })).group.roles.find(r => r.name === 'Pilots');
  assert.deepEqual((await member(ben.id)).roleIds, []);
  await api(ana, `${path}/members/${ben.id}/roles`, { roleIds: [role.id] }, 'PUT');
  assert.deepEqual((await member(ben.id)).roleIds, [role.id]);
  await api(ana, `roles/${role.id}`, undefined, 'DELETE');
  assert.deepEqual((await member(ben.id)).roleIds, []);
  await api(ben, 'me/name', { name: 'bernard' }, 'PUT');
  assert.match((await member(ben.id)).username, /^bernard/);
  await api(ben, 'me/display-name', { displayName: 'Bernie' }, 'PUT');
  assert.equal((await member(ben.id)).displayName, 'Bernie');
  await api(ana, `${path}/members/${ben.id}/mute`, { minutes: 5 });
  assert.ok((await member(ben.id)).mutedUntil > Date.now());
  assert.equal((await member(ben.id)).level, undefined);
  await api(ana, `${path}/settings`, { levelsOn: true }, 'PATCH');
  assert.equal((await member(ben.id)).level, 0);
  db.prepare('INSERT INTO member_levels (group_id, user_id, xp, level, earned_at) VALUES (?, ?, 500, 3, 1)').run(group.id, ben.id);
  assert.equal((await member(ben.id)).level, 3);
  await api(dan, 'groups/join', { code: group.inviteCode });
  assert.equal((await look()).members.length, 4);
  await api(ana, `${path}/members/${ben.id}`, undefined, 'DELETE');
  assert.deepEqual((await look()).members.map(m => m.username.split('#')[0]), ['ana', 'cy', 'dan']);

  // Another copy of the server on the same database, as during an update.
  const copy = openDatabase(dir);
  copy.prepare('UPDATE members SET nickname = ? WHERE group_id = ? AND user_id = ?').run('From the copy', group.id, cy.id);
  assert.equal((await member(cy.id)).nickname, 'From the copy');
  copy.prepare('DELETE FROM members WHERE group_id = ? AND user_id = ?').run(group.id, dan.id);
  copy.close();
  assert.equal((await look()).members.length, 2);
});
