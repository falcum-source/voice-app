// What everyone with a channel open gets when something small changes in it: someone typing, or reading it.
import { test } from 'node:test';
import { once } from 'node:events';
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

async function setup(t, { dir = ':memory:', ...options } = {}) {
  const db = openDatabase(dir);
  let lists = 0, pages = 0; // how often everyone's read marks, and a page of messages, were read from the database
  const prepare = db.prepare.bind(db);
  db.prepare = sql => {
    const query = prepare(sql), all = query.all.bind(query);
    if (sql.includes('FROM channel_reads r JOIN users u') && !sql.includes('r.user_id = ?')) query.all = (...args) => { lists++; return all(...args); };
    if (sql.includes('WHERE m.channel_id = ? AND m.seq < ?')) query.all = (...args) => { pages++; return all(...args); };
    return query;
  };
  const server = createApp({ db, liveKit: liveKit({}), attemptsPerMinute: 1000, messagesPer10s: 1000, ...options }).listen(0, '127.0.0.1');
  t.after(() => { server.closeAllConnections(); server.close(); db.close(); });
  await once(server, 'listening');
  async function api(user, path, body, method = body ? 'POST' : 'GET', status = 200) {
    const response = await fetch(`http://127.0.0.1:${server.address().port}/api/${path}`, {
      method, headers: { 'content-type': 'application/json', 'x-e2ee': '1', ...(user && { authorization: 'Bearer ' + user.token }) },
      body: body && JSON.stringify(body),
    });
    const data = await response.json();
    assert.equal(response.status, status, `${path}: ${data.error}`);
    return data;
  }
  async function signUp(username) {
    const { user, token } = await api(null, 'signup', { username, email: username + '@example.com', password: 'password123' });
    return { id: user.id, username: user.username, token };
  }
  const [ana, ben, cy] = [await signUp('ana'), await signUp('ben'), await signUp('cy')];
  const { group } = await api(ana, 'groups', { name: 'Team' });
  for (const user of [ben, cy]) await api(user, 'groups/join', { code: group.inviteCode });
  const channel = group.channels[0].id, path = `channels/${channel}`;
  await api(ana, `${path}/messages`, { text: 'hello' });
  return { db, server, api, signUp, ana, ben, cy, group, channel, path, lists: () => lists, pages: () => pages };
}
const seqs = page => Object.fromEntries(page.reads.map(r => [r.username, r.seq]));

test('people looking at a channel share one look at who has read it, never an old one', async t => {
  const dir = mkdtempSync(join(tmpdir(), 'destinova-reads-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const { db, api, ana, ben, cy, group, channel, path, lists } = await setup(t, { dir });
  const page = user => api(user, `${path}/messages`);
  await api(ben, `${path}/read`, {});
  const before = lists();
  const [a, b, c] = [await page(ana), await page(ben), await page(cy)];
  assert.equal(lists() - before, 1);
  // Each without themself.
  assert.deepEqual([a, b, c].map(p => p.reads.map(r => r.userId).sort()),
    [[ben.id], [ana.id], [ana.id, ben.id].sort()]);

  // Everything that changes the list shows at once: reading, a new name, leaving, and what another copy of the server writes.
  const { message } = await api(ana, `${path}/messages`, { text: 'again' });
  await api(ben, `${path}/read`, { seq: message.seq });
  assert.equal(seqs(await page(ana))[ben.username], message.seq);
  await api(ben, `${path}/unread`, { seq: message.seq });
  assert.equal(seqs(await page(ana))[ben.username], message.seq - 1);
  await api(ben, 'me/display-name', { displayName: 'Benny' }, 'PUT');
  assert.equal((await page(ana)).reads[0].displayName, 'Benny');
  assert.equal((await page(cy)).reads.find(r => r.userId === ben.id).displayName, 'Benny');
  await api(ben, 'me/display-name', {}, 'PUT');
  assert.deepEqual((await page(ana)).reads.map(r => r.displayName), [undefined]);
  const copy = openDatabase(dir);
  copy.prepare('INSERT INTO channel_reads (channel_id, user_id, seq, at) VALUES (?, ?, ?, 5)').run(channel, cy.id, message.seq);
  copy.close();
  assert.equal(seqs(await page(ana))[cy.username], message.seq);
  await api(cy, `groups/${group.id}/leave`, {});
  assert.deepEqual((await page(ana)).reads.map(r => r.userId), [ben.id]);
  // Undone: as if it never happened.
  db.exec('BEGIN');
  db.prepare('DELETE FROM channel_reads').run();
  db.exec('ROLLBACK');
  assert.deepEqual((await page(ana)).reads.map(r => r.userId), [ben.id]);
  // Someone blocked in a server is still in the list, as before.
  await api(ana, `blocks/${ben.id}`, {});
  assert.deepEqual((await page(ana)).reads.map(r => r.userId), [ben.id]);
});
