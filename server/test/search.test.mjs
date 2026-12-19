// Searching messages: in one channel or a whole server, by words, person and date, only where you can see, and
// never deleted, hidden, blocked or encrypted messages.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

let server, base, db;
before(async () => {
  db = openDatabase(':memory:');
  server = createApp({ db, liveKit: liveKit({}), attemptsPerMinute: 1000, messagesPer10s: 1000 }).listen(0);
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
const query = params => new URLSearchParams(params).toString();

test('searching a channel and a server: words, person, dates, paging', async () => {
  const [ana, ben, cy] = [await person('sana'), await person('sben'), await person('scy')];
  let group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Search' } })).body.group;
  await api('POST', '/api/groups/join', { token: ben.token, body: { code: group.inviteCode } });
  const general = group.channels[0].id;
  const other = (await api('POST', `/api/groups/${group.id}/channels`, { token: ana.token, body: { name: 'other' } })).body.channel.id;
  const say = async (who, channel, text) =>
    (await api('POST', `/api/channels/${channel}/messages`, { token: who.token, body: { text } })).body.message;
  await say(ana, general, 'Pizza tonight?');
  await say(ben, general, 'pizza sounds GOOD tonight');
  await say(ben, general, 'no thanks');
  await say(ana, other, 'more pizza in other');
  await say(ana, general, '100% sure, 50_50 odds');

  const find = async (where, params, who = ana) => api('GET', `${where}/search?${query(params)}`, { token: who.token });
  // All the words, any order, any case; newest first, with the channel each is in.
  let found = (await find(`/api/channels/${general}`, { q: 'TONIGHT pizza' })).body;
  assert.deepEqual(found.messages.map(m => m.text), ['pizza sounds GOOD tonight', 'Pizza tonight?']);
  assert.equal(found.messages[0].channelId, general);
  assert.equal(found.messages[0].channelName, 'general');
  assert.equal(found.messages[0].username, ben.username);
  assert.equal(found.more, false);
  assert.equal(found.encrypted, false);
  // The whole server finds the other channel's too.
  found = (await find(`/api/groups/${group.id}`, { q: 'pizza' })).body;
  assert.deepEqual(found.messages.map(m => m.channelName), ['other', 'general', 'general']);
  // % and _ are just characters.
  assert.deepEqual((await find(`/api/groups/${group.id}`, { q: '0%' })).body.messages.map(m => m.text), ['100% sure, 50_50 odds']);
  assert.equal((await find(`/api/groups/${group.id}`, { q: '0_5' })).body.messages.length, 1);
  assert.equal((await find(`/api/groups/${group.id}`, { q: 'z%a' })).body.messages.length, 0);
  // By person: their id, or their name with or without the #tag.
  for (const from of [ben.id, ben.username, ben.username.replace(/#\d{4}$/, ''), `@${ben.username.replace(/#\d{4}$/, '')}`]) {
    assert.deepEqual((await find(`/api/groups/${group.id}`, { from })).body.messages.map(m => m.text), ['no thanks', 'pizza sounds GOOD tonight']);
  }
  assert.deepEqual((await find(`/api/groups/${group.id}`, { q: 'pizza', from: ben.username })).body.messages.length, 1);
  // Nothing to search for, or a date that isn't one.
  assert.equal((await find(`/api/groups/${group.id}`, { q: '  ' })).status, 400);
  assert.equal((await find(`/api/groups/${group.id}`, { q: 'pizza', after: 'someday' })).status, 400);
  // Dates: after counts from that moment, before up to it.
  const all = (await find(`/api/groups/${group.id}`, { q: 'pizza' })).body.messages;
  const middle = all[1].at;
  assert.deepEqual((await find(`/api/groups/${group.id}`, { q: 'pizza', after: middle })).body.messages.map(m => m.id),
    all.filter(m => m.at >= middle).map(m => m.id));
  assert.deepEqual((await find(`/api/groups/${group.id}`, { q: 'pizza', before: middle })).body.messages.map(m => m.id),
    all.filter(m => m.at < middle).map(m => m.id));
  assert.equal((await find(`/api/groups/${group.id}`, { q: 'pizza', after: new Date(Date.now() + 86400e3).toISOString() })).body.messages.length, 0);

  // Not a member: not found.
  assert.equal((await find(`/api/groups/${group.id}`, { q: 'pizza' }, cy)).status, 404);
  assert.equal((await find(`/api/channels/${general}`, { q: 'pizza' }, cy)).status, 404);

  // Pages of 50, the next one older than the last found.
  for (let i = 0; i < 55; i++) await say(ana, other, `filler ${i}`);
  const first = (await find(`/api/channels/${other}`, { q: 'filler' })).body;
  assert.equal(first.messages.length, 50);
  assert.equal(first.more, true);
  const next = (await find(`/api/channels/${other}`, { q: 'filler', beforeSeq: first.messages.at(-1).seq })).body;
  assert.deepEqual(next.messages.map(m => m.text), ['filler 4', 'filler 3', 'filler 2', 'filler 1', 'filler 0']);
  assert.equal(next.more, false);
});

test('search spans recent and older ranges without lost or duplicated hits across channels', async () => {
  const owner = await person('windowsearch');
  const { token } = owner;
  const { group } = (await api('POST', '/api/groups', { token, body: { name: 'History' } })).body;
  const first = group.channels[0].id;
  const second = (await api('POST', `/api/groups/${group.id}/channels`, { token, body: { name: 'other' } })).body.channel.id;
  // Distances from newest include the exact ends of both bounded ranges.
  const distances = [0, 1023, 1024, 16383, 16384, ...Array.from({ length: 60 }, (_, i) => 16400 + i)];
  db.prepare(`WITH RECURSIVE n(i) AS (SELECT 16500 UNION ALL SELECT i - 1 FROM n WHERE i > 0)
    INSERT INTO messages(id, channel_id, user_id, text, created_at)
    SELECT 'window-' || i, CASE WHEN i % 2 = 0 THEN ? ELSE ? END, ?,
      CASE WHEN i IN (SELECT value FROM json_each(?)) THEN 'rare https://example.com' ELSE 'ordinary' END, 17000 - i
    FROM n`).run(first, second, owner.id, JSON.stringify(distances));
  db.prepare("INSERT INTO hidden_messages(user_id, message_id) VALUES (?, 'window-16401')").run(owner.id);
  db.exec("UPDATE messages SET deleted = 1 WHERE id = 'window-16402'");
  const ids = distances.filter(i => ![16401, 16402].includes(i)).map(i => 'window-' + i);
  const find = async params => {
    const result = await api('GET', `/api/groups/${group.id}/search?${query(params)}`, { token });
    assert.equal(result.status, 200);
    return result.body;
  };
  for (const params of [{ q: 'rare' }, { from: owner.username, has: 'link' }]) {
    const page = await find(params);
    assert.equal(page.more, true);
    assert.deepEqual(page.messages.map(m => m.id), ids.slice(0, 50));
    const next = await find({ ...params, beforeSeq: page.messages.at(-1).seq });
    assert.equal(next.more, false);
    assert.deepEqual(next.messages.map(m => m.id), ids.slice(50));
  }
  const none = await find({ q: 'missing' });
  assert.deepEqual(none.messages, []);
  assert.equal(none.more, false);
});

test('search leaves out what you can’t see: hidden channels, deleted, hidden-for-me, blocked, notices', async () => {
  const [ana, ben, cy] = [await person('tana'), await person('tben'), await person('tcy')];
  let group = (await api('POST', '/api/groups', { token: ana.token, body: { name: 'Private' } })).body.group;
  for (const who of [ben, cy]) await api('POST', '/api/groups/join', { token: who.token, body: { code: group.inviteCode } });
  group = (await api('POST', `/api/groups/${group.id}/roles`, { token: ana.token, body: { name: 'Crew' } })).body.group;
  const crew = group.roles.find(r => r.name === 'Crew').id;
  await api('PUT', `/api/groups/${group.id}/members/${ben.id}/roles`, { token: ana.token, body: { roleIds: [crew] } });
  const general = group.channels[0].id;
  const secret = (await api('POST', `/api/groups/${group.id}/channels`, { token: ana.token, body: { name: 'crew-only' } })).body.channel.id;
  await api('PATCH', `/api/channels/${secret}`, { token: ana.token, body: { viewRoles: [crew] } });
  const say = async (who, channel, text) =>
    (await api('POST', `/api/channels/${channel}/messages`, { token: who.token, body: { text } })).body.message;
  await say(ben, secret, 'secret apple');
  await say(ben, general, 'public apple');
  const gone = await say(ana, general, 'deleted apple');
  const mine = await say(ben, general, 'hidden apple');
  await say(cy, general, 'blocked apple');
  await api('DELETE', `/api/messages/${gone.id}`, { token: ana.token });
  await api('DELETE', `/api/messages/${mine.id}?for=me`, { token: cy.token });
  await api('POST', `/api/blocks/${ana.id}`, { token: cy.token });
  await api('POST', `/api/blocks/${cy.id}`, { token: ben.token });

  const texts = async (who, where) => (await api('GET', `${where}/search?q=apple`, { token: who.token })).body.messages.map(m => m.text);
  assert.deepEqual(await texts(ben, `/api/groups/${group.id}`), ['hidden apple', 'public apple', 'secret apple']);
  assert.deepEqual(await texts(cy, `/api/groups/${group.id}`), ['blocked apple', 'public apple']);
  assert.equal((await api('GET', `/api/channels/${secret}/search?q=apple`, { token: cy.token })).status, 404);
  // A line the server writes (someone joined) isn't a message to find.
  db.prepare("INSERT INTO messages (id, channel_id, user_id, text, created_at, kind) VALUES (?, ?, ?, 'apple joined', ?, 'join')")
    .run(randomUUID(), general, ana.id, Date.now());
  assert.deepEqual(await texts(ana, `/api/channels/${general}`), ['blocked apple', 'hidden apple', 'public apple']);
});

test('encrypted messages are skipped, and the answer says some were', async () => {
  const [dan, eve] = [await person('sdan'), await person('seve')];
  await api('POST', '/api/friends', { token: dan.token, body: { username: eve.username } });
  await api('POST', `/api/friends/${dan.id}/accept`, { token: eve.token });
  const dm = (await api('POST', '/api/dms', { token: dan.token, body: { userIds: [eve.id] } })).body.dm;
  await api('POST', `/api/channels/${dm.channelId}/messages`, { token: dan.token, body: { text: 'plain banana' } });
  let found = (await api('GET', `/api/channels/${dm.channelId}/search?q=banana`, { token: eve.token })).body;
  assert.deepEqual(found.messages.map(m => m.text), ['plain banana']);
  assert.equal(found.encrypted, false);
  // Scrambled words the server can't read (and which happen to hold "banana" as text) are never matched.
  db.prepare('INSERT INTO messages (id, channel_id, user_id, text, created_at, enc) VALUES (?, ?, ?, ?, ?, 1)')
    .run(randomUUID(), dm.channelId, dan.id, 'bananaAAAAbananaAAAAbananaAAAAbananaAAAA', Date.now());
  found = (await api('GET', `/api/channels/${dm.channelId}/search?q=banana`, { token: eve.token })).body;
  assert.deepEqual(found.messages.map(m => m.text), ['plain banana']);
  assert.equal(found.encrypted, true);
  // The whole conversation by its group id works the same.
  found = (await api('GET', `/api/groups/${dm.id}/search?q=banana`, { token: eve.token })).body;
  assert.equal(found.messages[0].channelId, dm.channelId);
});

test('DM content filters work alone, with words and sender, and across mixed albums', async () => {
  const [a, b, outsider] = [await person('filtera'), await person('filterb'), await person('filterc')];
  await api('POST', '/api/friends', { token: a.token, body: { username: b.username } });
  await api('POST', `/api/friends/${a.id}/accept`, { token: b.token });
  const { channelId } = (await api('POST', '/api/dms', { token: a.token, body: { userIds: [b.id] } })).body.dm;
  const find = (params, who = b) => api('GET', `/api/channels/${channelId}/search?${query(params)}`, { token: who.token });
  const texts = async (has, params = {}) => (await find({ has, ...params })).body.messages.map(m => m.text);
  const add = (text, picture = null, more = null) => {
    db.prepare('INSERT INTO messages (id, channel_id, user_id, text, created_at, picture_id, more_pictures) VALUES (?,?,?,?,?,?,?)')
      .run(randomUUID(), channelId, a.id, text, Date.now(), picture, more);
  };
  for (const [id, video, kind] of [['photo', 0, null], ['clip', 1, null], ['doc', 0, 'file'], ['audio', 0, 'voice']]) {
    db.prepare('INSERT INTO pictures (id, channel_id, user_id, image, type, width, height, created_at, video, kind) VALUES (?,?,?,?,?,?,?,?,?,?)')
      .run(id, channelId, a.id, Buffer.from('data'), 'image/png', 1, 1, Date.now(), video, kind);
  }
  add('Summer trip', 'photo', '["clip"]');
  add('report', 'doc');
  add('hello', 'audio');
  add('https alone');
  add('See HTTPS://example.org');
  assert.deepEqual(await texts('image'), ['Summer trip']);
  assert.deepEqual(await texts('video', { q: 'TRIP summer', from: a.id }), ['Summer trip']);
  assert.deepEqual(await texts('image', { q: 'winter' }), []);
  assert.deepEqual(await texts('file'), ['report']);
  assert.deepEqual(await texts('voice'), ['hello']);
  assert.deepEqual(await texts('link'), ['See HTTPS://example.org']);
  assert.deepEqual(await texts('link', { from: b.id }), []);
  assert.equal((await find({ has: 'link' }, outsider)).status, 404);
  assert.equal((await find({ has: 'bogus' })).status, 400);
});
