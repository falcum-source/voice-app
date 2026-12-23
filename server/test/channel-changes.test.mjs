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
  // How often everyone's read marks, only some people's, and a page of messages, were read from the database.
  let lists = 0, some = 0, pages = 0;
  const prepare = db.prepare.bind(db);
  db.prepare = sql => {
    const query = prepare(sql), all = query.all.bind(query), get = query.get.bind(query);
    if (sql.includes('FROM channel_reads r JOIN users u')) {
      const picks = / r\.user_id (=|IN)/.test(sql.split('WHERE')[1]);
      query.all = (...args) => { if (picks) some++; else lists++; return all(...args); };
      query.get = (...args) => { some++; return get(...args); };
    }
    if (sql.includes('WHERE m.channel_id = ? AND m.seq < ?')) query.all = (...args) => { pages++; return all(...args); };
    return query;
  };
  const server = createApp({ db, liveKit: liveKit({}), attemptsPerMinute: 1000, messagesPer10s: 1000, ...options }).listen(0, '127.0.0.1');
  t.after(() => { server.closeAllConnections(); server.close(); });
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
  return { db, server, api, signUp, ana, ben, cy, group, channel, path, lists: () => lists, some: () => some, pages: () => pages };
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

// As the app does it: keeps its last page, asks with `since`, and puts what changed into it.
function follower(api, user, path) {
  const viewer = { user, page: null, small: 0, marks: 0 };
  viewer.full = () => api(user, `${path}/messages`);
  viewer.look = async () => {
    const before = viewer.page;
    const since = before?.changes ? `?since=${encodeURIComponent(before.mark)}` : '';
    let { readsSince, ...answer } = await api(user, `${path}/messages${since}`);
    // Someone joined or left: the list of readers isn't the one the app has.
    if (readsSince && answer.members !== before.members) { answer = await viewer.full(); readsSince = false; }
    viewer.marks += answer.reads.length;
    if (readsSince) {
      const changed = new Map(answer.reads.map(r => [r.userId, r]));
      answer.reads = [...before.reads.map(r => { const now = changed.get(r.userId) ?? r; changed.delete(r.userId); return now; }), ...changed.values()];
    }
    if (!answer.same) return viewer.page = answer;
    viewer.small++;
    assert.deepEqual(Object.keys(answer).sort(), ['mark', 'members', 'readSeq', 'reads', 'retrySafe', 'same', 'typing']);
    return viewer.page = { ...before, ...answer, same: undefined };
  };
  return viewer;
}
const sorted = page => ({ ...page, same: undefined, reads: page.reads.toSorted((a, b) => (a.userId < b.userId ? -1 : 1)) });

test('someone typing or reading: an app that has the messages gets only that', async t => {
  const { api, ana, ben, cy, group, path, pages } = await setup(t);
  const viewer = follower(api, ana, path);
  const first = await viewer.look();
  assert.equal(first.changes, true);
  const small = async () => {
    const before = [viewer.small, pages()];
    const page = await viewer.look();
    assert.deepEqual([viewer.small, pages()], [before[0] + 1, before[1]]);
    assert.deepEqual(sorted(page), sorted(await viewer.full()));
    return page;
  };
  const whole = async (readers = 0) => {
    const before = [viewer.small, viewer.marks];
    const page = await viewer.look();
    // Not the marks of everyone again either.
    assert.deepEqual([viewer.small, viewer.marks], [before[0], before[1] + readers]);
    assert.deepEqual(sorted(page), sorted(await viewer.full()));
    return page;
  };
  assert.deepEqual((await small()).typing, []); // nothing new at all
  await api(ben, `${path}/typing`, { typing: true });
  assert.deepEqual((await small()).typing, [ben.username]);
  await api(ben, `${path}/typing`, { typing: false });
  assert.deepEqual((await small()).typing, []);
  // Only who read since: not everyone, and not the ones from the time before.
  await api(ben, `${path}/read`, {});
  const mark = viewer.page.mark;
  const answer = await api(ana, `${path}/messages?since=${mark}`);
  assert.deepEqual([answer.same, answer.reads.map(r => r.userId)], [true, [ben.id]]);
  await small();
  await api(cy, `${path}/read`, {});
  assert.deepEqual((await api(ana, `${path}/messages?since=${viewer.page.mark}`)).reads.map(r => r.userId), [cy.id]);
  assert.deepEqual((await api(ana, `${path}/messages?since=${mark}`)).reads.map(r => r.userId).sort(), [ben.id, cy.id].sort());
  await small();
  await api(ben, `${path}/unread`, { seq: viewer.page.messages[0].seq });
  assert.equal(seqs(await small())[ben.username], viewer.page.messages[0].seq - 1);
  // Your own reading on another device comes along too.
  const own = await api(ana, `${path}/unread`, { seq: viewer.page.messages[0].seq });
  assert.equal((await small()).readSeq, own.readSeq);
  assert.ok(!viewer.page.reads.some(r => r.userId === ana.id));

  // Anything about the messages: the whole page, for everyone with it open.
  const sent = (await api(ben, `${path}/messages`, { text: 'one' })).message;
  assert.equal((await whole(1)).messages.at(-1).text, 'one'); // and that ben, who wrote it, has seen it
  await api(ben, `messages/${sent.id}`, { text: 'two' }, 'PATCH');
  assert.equal((await whole()).messages.at(-1).text, 'two');
  await api(cy, `messages/${sent.id}/react`, { emoji: '👍', multi: true });
  assert.equal((await whole()).messages.at(-1).reactions.length, 1);
  await api(ana, `messages/${sent.id}/pin`, {});
  assert.ok((await whole()).messages.some(m => m.pinned));
  const { message: poll } = await api(ana, `${path}/polls`, { question: 'Now?', options: ['Yes', 'No'] });
  await whole();
  await api(ben, `messages/${poll.id}/vote`, { options: [0] }, 'PUT');
  await whole();
  await api(ana, path, { slowMode: 10 }, 'PATCH');
  assert.equal((await whole()).channel.slowMode, 10);
  await api(ana, path, { slowMode: 0 }, 'PATCH');
  await whole();
  await api(ana, `messages/${sent.id}?for=me`, null, 'DELETE');
  assert.ok(!(await whole()).messages.some(m => m.id === sent.id));
  await api(cy, `${path}/typing`, { typing: true });
  await small();
  await api(ana, `${path}/clear`, { count: 1 });
  await whole();
  // Someone who read and then left isn't in the list; the number of people says it's another list.
  await api(cy, `${path}/read`, {});
  await api(cy, `groups/${group.id}/leave`, {});
  const left = await api(ana, `${path}/messages?since=${viewer.page.mark}`);
  if (left.same) assert.deepEqual([left.members, left.reads], [2, []]);
  assert.deepEqual((await viewer.look()).reads.map(r => r.userId), [ben.id]);
});

test('after many read a channel, each gets exactly those who read since, from one look', async t => {
  const { api, signUp, ana, ben, cy, group, path, lists, some } = await setup(t);
  const dan = await signUp('dan'), eve = await signUp('eve'), fay = await signUp('fay');
  for (const user of [dan, eve, fay]) await api(user, 'groups/join', { code: group.inviteCode });
  const { message } = await api(ana, `${path}/messages`, { text: 'again' });
  await api(cy, `${path}/read`, { seq: message.seq - 1 });
  const { mark } = await api(ana, `${path}/messages`);
  const since = async (user, looks, from = mark) => {
    const before = [lists(), some()];
    const page = await api(user, `${path}/messages?since=${from}`);
    assert.deepEqual([lists() - before[0], some() - before[1]], [0, looks]);
    assert.ok(page.readsSince);
    return seqs(page);
  };
  assert.deepEqual(await since(ana, 0), {}); // nobody read: nothing is looked up
  await api(ana, `${path}/typing`, { typing: true });
  assert.deepEqual(await since(ben, 0), {});
  await api(ben, `${path}/read`, {});
  assert.deepEqual(await since(ben, 0), {}); // only yourself: that isn't a receipt to show you
  for (const user of [cy, dan, eve, fay]) await api(user, `${path}/read`, {});
  // Someone marking it unread moves their mark back, a new name shows, and who has left isn't in it.
  await api(dan, `${path}/unread`, { seq: message.seq });
  await api(eve, 'me/display-name', { displayName: 'Evie' }, 'PUT');
  await api(fay, `groups/${group.id}/leave`, {});
  const all = { [ben.username]: message.seq, [cy.username]: message.seq, [dan.username]: message.seq - 1, [eve.username]: message.seq };
  const without = user => Object.fromEntries(Object.entries(all).filter(([name]) => name !== user.username));
  for (const user of [ana, ben, cy, dan, eve]) assert.deepEqual(await since(user, 1), without(user));
  const page = await api(ana, `${path}/messages?since=${mark}`);
  assert.equal(page.reads.find(r => r.userId === eve.id).displayName, 'Evie');
  // Those who read before aren't in it again.
  await api(ben, `${path}/unread`, { seq: message.seq });
  assert.deepEqual(await since(ana, 1, page.mark), { [ben.username]: message.seq - 1 });
  assert.deepEqual(seqs(await api(ana, `${path}/messages`)), { ...all, [ben.username]: message.seq - 1 });
});

test('an app that can’t know its messages are still right gets the whole page', async t => {
  const dir = mkdtempSync(join(tmpdir(), 'destinova-since-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const { api, ana, ben, cy, group, channel, path } = await setup(t, { dir });
  const page = await api(ana, `${path}/messages`);
  const since = mark => api(ana, `${path}/messages?since=${encodeURIComponent(mark)}`);
  assert.equal((await since(page.mark)).same, true);
  const [boot, version] = page.mark.split('.');
  // Another start of the server, an older mark, or no mark: as if it wasn't said.
  for (const mark of [`0000.${version}`, `${boot}.${version - 1}`, boot, `${boot}.`, `${boot}.x`, `${boot}.1e9`, '', 'x']) {
    assert.ok((await since(mark)).messages.length, mark);
  }
  // Older pages are always whole.
  assert.ok((await api(ana, `${path}/messages?before=99&since=${page.mark}`)).messages.length);
  // Blocking someone takes their messages away; unblocking brings them back.
  await api(ben, `${path}/messages`, { text: 'from ben' });
  let mine = await api(ana, `${path}/messages`);
  await api(ana, `blocks/${ben.id}`, {});
  mine = await since(mine.mark);
  assert.deepEqual(mine.messages.map(m => m.text), ['hello']);
  await api(ana, `blocks/${ben.id}`, null, 'DELETE');
  mine = await since(mine.mark);
  assert.deepEqual(mine.messages.map(m => m.text), ['hello', 'from ben']);
  // A message another copy of the server wrote (this one isn't told): not kept from anyone.
  await api(cy, `${path}/typing`, { typing: true });
  mine = await since(mine.mark);
  const copy = openDatabase(dir);
  copy.prepare('INSERT INTO messages (id, channel_id, user_id, text, created_at) VALUES (?, ?, ?, ?, 5)').run('m-copy', channel, ben.id, 'from the other copy');
  copy.close();
  await api(cy, `${path}/typing`, { typing: false });
  mine = await since(mine.mark);
  assert.equal(mine.messages.at(-1).text, 'from the other copy');
  await api(cy, `${path}/typing`, { typing: true });
  mine = await since(mine.mark);
  await api(cy, `${path}/typing`, { typing: false });
  assert.equal((await since(mine.mark)).same, true);
  // Someone who may not read the channel anymore gets nothing, however they ask.
  const theirs = await api(ben, `${path}/messages`);
  await api(ana, `groups/${group.id}/members/${ben.id}`, null, 'DELETE');
  await api(ben, `${path}/messages?since=${theirs.mark}`, undefined, 'GET', 404);
});

test('in a DM: typing and "Seen" without the messages, and neither from someone who restricted you', async t => {
  const { api, ana, ben } = await setup(t);
  const dm = (await api(ana, 'dms', { userIds: [ben.id] })).dm, path = `channels/${dm.channelId}`;
  await api(ana, `${path}/messages`, { text: 'hey' });
  const viewer = follower(api, ana, path);
  await viewer.look();
  await api(ben, `${path}/typing`, { typing: true });
  assert.deepEqual((await viewer.look()).typing, [ben.username]);
  await api(ben, `${path}/read`, {});
  assert.deepEqual(seqs(await viewer.look()), { [ben.username]: viewer.page.messages[0].seq });
  assert.equal(viewer.small, 2);
  assert.deepEqual(sorted(viewer.page), sorted(await viewer.full()));
  await api(ben, `restricts/${ana.id}`, {});
  assert.deepEqual([(await viewer.look()).typing, viewer.page.reads], [[], []]);
  await api(ben, `${path}/typing`, { typing: false });
  await api(ben, `${path}/typing`, { typing: true });
  assert.deepEqual([(await viewer.look()).typing, viewer.page.reads], [[], []]);
});

test('a conversation deleted for yourself is empty on your other device too', async t => {
  const { api, ana, ben } = await setup(t);
  const dm = (await api(ana, 'dms', { userIds: [ben.id] })).dm, path = `channels/${dm.channelId}`;
  await api(ana, `${path}/messages`, { text: 'hey' });
  await api(ben, `${path}/messages`, { text: 'hello' });
  const other = follower(api, ana, path), bens = follower(api, ben, path);
  assert.deepEqual((await other.look()).messages.map(m => m.text), ['hey', 'hello']);
  await bens.look();
  await api(ana, `dms/${dm.id}/delete`, {});
  assert.deepEqual((await other.look()).messages, []);
  assert.deepEqual(sorted(other.page), sorted(await other.full()));
  // Ben keeps them, without getting them again.
  assert.deepEqual((await bens.look()).messages.map(m => m.text), ['hey', 'hello']);
  assert.equal(bens.small, 1);
  // And from then on only what changes is sent again.
  await api(ben, `${path}/typing`, { typing: true });
  assert.deepEqual([(await other.look()).typing, other.small], [[ben.username], 1]);
});

test('whatever happens, putting the changes together gives the page as the server has it', async t => {
  const { api, signUp, ana, ben, cy, group, path } = await setup(t);
  const dan = await signUp('dan');
  const people = [ana, ben, cy], viewers = people.map(user => follower(api, user, path));
  let seed = 7;
  const random = n => (seed = (seed * 48271) % 2147483647) % n;
  const typing = new Set();
  let inside = false;
  const newest = async () => (await api(ana, `${path}/messages`)).messages;
  const steps = {
    typing: async who => { const on = !typing.has(who); typing[on ? 'add' : 'delete'](who); await api(who, `${path}/typing`, { typing: on }); },
    read: who => api(who, `${path}/read`, {}),
    unread: async who => { const m = (await newest()).at(-1); if (m) await api(who, `${path}/unread`, { seq: m.seq }); },
    send: async who => { typing.delete(who); await api(who, `${path}/messages`, { text: `m${random(1000)}` }); },
    react: async who => { const m = (await newest()).filter(m => !m.kind).at(-1); if (m) await api(who, `messages/${m.id}/react`, { emoji: '😂', multi: true }); },
    hide: async who => { const m = (await newest())[0]; if (m) await api(who, `messages/${m.id}?for=me`, null, 'DELETE'); },
    joinOrLeave: async () => {
      if (inside) await api(dan, `groups/${group.id}/leave`, {}); else await api(dan, 'groups/join', { code: group.inviteCode });
      inside = !inside;
    },
    block: async () => { await api(ben, `blocks/${cy.id}`, {}); },
    unblock: async () => { await api(ben, `blocks/${cy.id}`, null, 'DELETE'); },
  };
  const names = [...Array(5).fill('typing'), ...Array(4).fill('read'), 'send', 'send', 'react', 'unread', 'hide', 'joinOrLeave', 'block', 'unblock'];
  for (let i = 0; i < 150; i++) {
    const what = names[random(names.length)];
    await steps[what](people[random(3)]);
    // Not everyone looks after every change: what was missed has to come next time.
    for (const viewer of viewers) if (random(3) > 0) {
      const kept = await viewer.look();
      assert.deepEqual(sorted(kept), sorted(await viewer.full()), `${i}: ${what}, seen by ${viewer.user.username}`);
    }
  }
  assert.ok(viewers.every(v => v.small > 20), 'most changes came small');
});
