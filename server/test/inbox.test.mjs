// The inbox: the messages that tagged you (an @, a role or @everyone ping, or a reply), across your servers or one.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

let server, base;
before(async () => {
  server = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), attemptsPerMinute: 1000, messagesPer10s: 1000 }).listen(0);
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

test('the inbox lists what tagged you in every server, newest first, and filters by server', async () => {
  const [ana, ben, ann] = [await person('ana'), await person('ben'), await person('ana.b')];
  const server = async name => {
    const group = (await api('POST', '/api/groups', { token: ana.token, body: { name } })).body.group;
    for (const p of [ben, ann]) await api('POST', '/api/groups/join', { token: p.token, body: { code: group.inviteCode } });
    const channelId = (await api('GET', `/api/groups/${group.id}`, { token: ana.token })).body.group.channels[0].id;
    return { id: group.id, channelId };
  };
  const [one, two] = [await server('One'), await server('Two')];
  const say = async (who, where, text, replyTo) =>
    (await api('POST', `/api/channels/${where.channelId}/messages`, { token: who.token, body: { text, replyTo } })).body.message;

  const mine = await say(ana, one, 'anyone on?');
  await say(ben, one, 'just a message');
  await say(ben, one, 'hey @ana.b'); // someone else whose name starts the same
  await say(ben, one, '@ana look');
  await say(ben, one, 'yes', mine.id);
  await say(ana, two, 'talking to myself @ana');
  await say(ben, two, 'hi @Ana!');
  await api('POST', `/api/channels/${two.channelId}/read`, { token: ana.token });

  const all = (await api('GET', '/api/me/mentions', { token: ana.token })).body;
  assert.deepEqual(all.messages.map(m => [m.text, m.groupName, m.reason, Boolean(m.unread)]), [
    ['hi @Ana!', 'Two', 'mention', false],
    ['yes', 'One', 'reply', true],
    ['@ana look', 'One', 'mention', true],
  ]);
  assert.equal(all.more, false);
  assert.equal(all.messages[0].channelId, two.channelId);
  assert.equal(all.messages[0].groupId, two.id);

  const onlyOne = (await api('GET', `/api/me/mentions?groupId=${one.id}`, { token: ana.token })).body;
  assert.deepEqual(onlyOne.messages.map(m => m.text), ['yes', '@ana look']);
  assert.equal((await api('GET', '/api/me/mentions?groupId=nope', { token: ana.token })).status, 404);
  assert.deepEqual((await api('GET', '/api/me/mentions', { token: ann.token })).body.messages.map(m => m.text), ['hey @ana.b']);
});

test('the inbox pages through older ones', async () => {
  const [cat, dan] = [await person('cat'), await person('dan')];
  const group = (await api('POST', '/api/groups', { token: cat.token, body: { name: 'Lots' } })).body.group;
  await api('POST', '/api/groups/join', { token: dan.token, body: { code: group.inviteCode } });
  const channelId = (await api('GET', `/api/groups/${group.id}`, { token: cat.token })).body.group.channels[0].id;
  for (let i = 0; i < 35; i++) {
    await api('POST', `/api/channels/${channelId}/messages`, { token: dan.token, body: { text: `@cat ${i}` } });
    await api('POST', `/api/channels/${channelId}/messages`, { token: dan.token, body: { text: `filler ${i}` } });
  }
  const first = (await api('GET', '/api/me/mentions', { token: cat.token })).body;
  assert.equal(first.messages.length, 30);
  assert.equal(first.more, true);
  const second = (await api('GET', `/api/me/mentions?beforeSeq=${first.nextBeforeSeq}`, { token: cat.token })).body;
  assert.deepEqual(second.messages.map(m => m.text), ['@cat 4', '@cat 3', '@cat 2', '@cat 1', '@cat 0']);
  assert.equal(second.more, false);
});

test('tags from before you joined a server are not in your inbox or counted', async () => {
  const [owner, late] = [await person('tagowner'), await person('latejoiner')];
  const group = (await api('POST', '/api/groups', { token: owner.token, body: { name: 'Earlier' } })).body.group;
  const channelId = group.channels[0].id;
  await api('POST', `/api/channels/${channelId}/messages`, { token: owner.token, body: { text: 'waiting for @latejoiner' } });
  const joined = (await api('POST', '/api/groups/join', { token: late.token, body: { code: group.inviteCode } })).body.group;
  assert.equal(joined.channels[0].mentions, 0);
  assert.deepEqual((await api('GET', '/api/me/mentions', { token: late.token })).body.messages, []);
  await api('POST', `/api/channels/${channelId}/messages`, { token: owner.token, body: { text: 'hi @latejoiner' } });
  const inbox = (await api('GET', '/api/me/mentions', { token: late.token })).body.messages;
  assert.deepEqual(inbox.map(m => m.text), ['hi @latejoiner']);
  assert.equal((await api('GET', `/api/groups/${group.id}`, { token: late.token })).body.group.channels[0].mentions, 1);
});

// The inbox is looked for a few thousand messages at a time. `between` runs right after each of those looks.
async function long(t, fill) {
  const db = openDatabase(':memory:');
  let between = () => {};
  const looks = [];
  const prepare = db.prepare.bind(db);
  db.prepare = sql => {
    const statement = prepare(sql);
    if (!/m\.seq >= @from AND m\.seq < @before/.test(sql)) return statement;
    const all = statement.all.bind(statement);
    statement.all = values => { const rows = all(values); looks.push([values.from, values.before, rows.length]); between(looks.length); return rows; };
    return statement;
  };
  const server = createApp({ db, liveKit: liveKit({}), attemptsPerMinute: 1000, messagesPer10s: 1000 }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  const old = base;
  base = `http://127.0.0.1:${server.address().port}`;
  t.after(() => { base = old; server.closeAllConnections(); server.close(); db.close(); });
  const people = [];
  for (const name of ['ana', 'ben', 'ana.b']) people.push(await person(name));
  const channels = [];
  for (const name of ['One', 'Two']) {
    const group = (await api('POST', '/api/groups', { token: people[0].token, body: { name } })).body.group;
    for (const p of people.slice(1)) await api('POST', '/api/groups/join', { token: p.token, body: { code: group.inviteCode } });
    channels.push((await api('POST', `/api/groups/${group.id}/channels`, { token: people[0].token, body: { name: 'more' } })).body.channel.id);
  }
  const add = db.prepare('INSERT INTO messages (id, channel_id, user_id, text, reply_to, deleted, created_at) VALUES (?, ?, ?, ?, ?, ?, ?)');
  const ping = db.prepare('INSERT INTO message_pings (message_id, user_id) VALUES (?, ?)');
  db.exec('BEGIN');
  fill({ people, channels, add: (id, channel, from, text, replyTo = null, deleted = 0) => add.run(id, channel, from.id, text, replyTo, deleted, Date.now()), ping });
  db.exec('COMMIT');
  looks.length = 0;
  return { db, people, channels, looks, between: work => { between = work; } };
}

test('every page of a long inbox is the same as going through all messages', async t => {
  let seed = 11;
  const rnd = n => ((seed = (Math.imul(seed, 1103515245) + 12345) & 0x7fffffff) >>> 12) % n;
  const { db, people, looks } = await long(t, ({ people, channels, add, ping }) => {
    for (let i = 0; i < 24_000; i++) {
      // Now and then a stretch with many that look like they're for ana but are for ana.b, more than one look returns.
      const crowded = i > 12_000 && i < 13_000;
      const text = crowded ? (rnd(20) ? '@ana.b hello' : '@ana hello') : ['hi', '@ana hello', '@ben hello', 'mail@ana.b', '@everyone'][rnd(400) < 4 ? 1 + rnd(4) : 0];
      add(`m${i}`, channels[rnd(2)], people[rnd(2)], text, i > 50 && rnd(200) === 0 ? `m${i - 1 - rnd(50)}` : null, rnd(50) ? 0 : 1);
      if (text === '@everyone' && rnd(2)) ping.run(`m${i}`, people[0].id);
    }
  });
  const rows = db.prepare('SELECT m.*, r.user_id AS answers FROM messages m LEFT JOIN messages r ON r.id = m.reply_to ORDER BY m.seq DESC').all();
  const pinged = new Set(db.prepare('SELECT message_id FROM message_pings').all().map(p => p.message_id));
  const [ana, , anab] = people;
  for (const [who, name] of [[ana, /(^|\s)@ana(\s|$)/], [anab, /(^|\s)@ana\.b/]]) {
    const expected = rows.filter(m => !m.deleted && m.user_id !== who.id && (name.test(m.text) || m.answers === who.id || (who === ana && pinged.has(m.id))));
    const seen = [];
    let next;
    do {
      const { body } = await api('GET', `/api/me/mentions${next ? `?beforeSeq=${next}` : ''}`, { token: who.token });
      seen.push(...body.messages);
      assert.equal(body.messages.length, Math.min(30, expected.length - seen.length + body.messages.length));
      assert.equal(body.more, seen.length < expected.length);
      next = body.nextBeforeSeq;
      assert.equal(next === undefined, !body.more);
    } while (next);
    assert.deepEqual(seen.map(m => m.id), expected.map(m => m.id));
    assert.deepEqual(seen.map(m => m.reason === 'reply'), expected.map(m => !name.test(m.text) && !pinged.has(m.id)));
  }
  assert.ok(looks.some(look => look[2] === 300)); // a look that wasn't finished in one go
  assert.ok(looks.every(([from, before]) => before - from <= 16_384));
});

test('what changes while the inbox is looked for counts', async t => {
  const { db, people: [ana, ben], channels, looks, between } = await long(t, ({ people, channels, add }) => {
    for (let i = 0; i < 9000; i++) add(`m${i}`, channels[i % 2], people[1], i < 2 || i > 8996 ? '@ana ' + i : 'hi');
    for (const i of [0, 1]) add(`b${i}`, channels[i], people[0], `@ben ${i}`);
  });
  const inbox = (who = ana) => api('GET', '/api/me/mentions', { token: who.token });
  const during = work => between(look => { if (look === 1) work(); });
  assert.deepEqual((await inbox()).body.messages.map(m => m.text), ['@ana 8999', '@ana 8998', '@ana 8997', '@ana 1', '@ana 0']);
  assert.ok(looks.length > 1);

  looks.length = 0;
  during(() => {
    db.prepare("UPDATE messages SET deleted = 1, text = '' WHERE id = 'm8999'").run();
    db.prepare("UPDATE messages SET text = 'never mind', edited_at = 1 WHERE id = 'm8998'").run();
  });
  assert.deepEqual((await inbox()).body.messages.map(m => m.text), ['@ana 8997', '@ana 1', '@ana 0']);

  looks.length = 0;
  during(() => db.prepare("UPDATE channels SET view_roles = '' WHERE id = ?").run(channels[1]));
  assert.deepEqual((await inbox(ben)).body.messages.map(m => m.text), ['@ben 0']);

  looks.length = 0;
  during(() => db.prepare('DELETE FROM channels WHERE id = ?').run(channels[1]));
  assert.deepEqual((await inbox()).body.messages.map(m => m.text), ['@ana 0']);

  looks.length = 0;
  during(() => db.prepare('DELETE FROM sessions WHERE user_id = ?').run(ana.id));
  assert.equal((await inbox()).status, 401);
});
