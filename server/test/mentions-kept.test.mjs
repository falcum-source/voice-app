// The unread mentions kept between polls (mentions.mjs) must always be what reading everything again would find,
// whatever changes in between, also through another connection (the other server of a live update).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { openDatabase } from '../db.mjs';
import { createMentions } from '../mentions.mjs';

const named = name => new RegExp(`(?<![\\w@])@${name}(?![A-Za-z0-9_])`, 'i');
// The names overlap on purpose: "@anabel" isn't for ana.
const people = ['ana', 'anabel', 'ben', 'cy'];
const channels = { g: ['g1', 'g2', 'g3'], h: ['h1'] };

function filled(dir) {
  const db = openDatabase(dir);
  for (const id of [...people, 'deleted']) db.prepare("INSERT OR IGNORE INTO users (id, email, username, password, created_at) VALUES (?, ?, ?, 'x', 1)").run(id, `${id}@example.com`, id);
  for (const [group, ids] of Object.entries(channels)) {
    db.prepare("INSERT INTO groups (id, name, owner_id, invite_code, created_at, kind) VALUES (?, ?, 'ana', ?, 1, 'server')").run(group, group, group);
    for (const id of ids) db.prepare('INSERT INTO channels (id, group_id, name, created_at) VALUES (?, ?, ?, 1)').run(id, group, id);
  }
  return db;
}
// Counts how often everything was read again.
function counting(db) {
  const reads = { all: 0 };
  const prepare = db.prepare.bind(db);
  db.prepare = sql => {
    const statement = prepare(sql);
    if (/INDEXED BY messages_by_mention/.test(sql) && !/@after/.test(sql)) {
      const all = statement.all.bind(statement);
      statement.all = (...args) => { reads.all++; return all(...args); };
    }
    return statement;
  };
  return reads;
}

test('kept mentions stay right through any change, from either server', () => {
  const dir = mkdtempSync(join(tmpdir(), 'mentions-'));
  try {
    const db = filled(dir), other = openDatabase(dir);
    const reads = counting(db);
    const mentions = createMentions({ db });
    // Always the same numbers, so a failure can be repeated.
    let seed = 7;
    const rnd = n => ((seed = (Math.imul(seed, 1103515245) + 12345) & 0x7fffffff) >>> 12) % n;
    const one = list => list[rnd(list.length)];
    const all = Object.values(channels).flat();
    let next = 0;
    const anyMessage = () => one(db.prepare('SELECT * FROM messages ORDER BY seq DESC LIMIT 60').all());
    const words = () => one(['hi', `@${one(people)} look`, `mail me@${one(people)}`, `@${one(people)}s`, `ok @${one(people)}, @${one(people)}`]);
    const changes = {
      send: on => on.prepare('INSERT INTO messages (id, channel_id, user_id, text, reply_to, no_reply_ping, created_at) VALUES (?, ?, ?, ?, ?, ?, 1)')
        .run(`m${next++}`, one(all), one(people), words(), rnd(3) ? null : anyMessage()?.id ?? null, rnd(4) ? 0 : 1),
      everyone: on => {
        const id = `m${next++}`;
        on.prepare("INSERT INTO messages (id, channel_id, user_id, text, created_at) VALUES (?, ?, ?, 'hi all', 1)").run(id, one(all), one(people));
        // One that names nobody is only found by the pings once it's edited, as before.
        on.prepare("UPDATE messages SET text = '@everyone' WHERE id = ?").run(id);
        for (const who of people) on.prepare('INSERT INTO message_pings (message_id, user_id) VALUES (?, ?)').run(id, who);
      },
      pingLater: on => on.prepare('INSERT OR IGNORE INTO message_pings (message_id, user_id) VALUES (?, ?)').run(anyMessage().id, one(people)),
      unping: on => on.prepare('DELETE FROM message_pings WHERE message_id = ? AND user_id = ?').run(anyMessage().id, one(people)),
      edit: on => on.prepare('UPDATE messages SET text = ?, edited_at = 1 WHERE id = ?').run(words(), anyMessage().id),
      erase: on => on.prepare("UPDATE messages SET text = '', deleted = 1, edited_at = NULL WHERE id = ?").run(anyMessage().id),
      // Gone altogether: the replies to it stay, without what they answered.
      remove: on => on.prepare('DELETE FROM messages WHERE id = ?').run(anyMessage().id),
      read: on => on.prepare(`INSERT INTO channel_reads (channel_id, user_id, seq, at) VALUES (?, ?, ?, 1)
        ON CONFLICT(channel_id, user_id) DO UPDATE SET seq = MAX(seq, excluded.seq)`).run(one(all), one(people), anyMessage().seq),
      unread: on => on.prepare(`INSERT INTO channel_reads (channel_id, user_id, seq, at) VALUES (?, ?, ?, 1)
        ON CONFLICT(channel_id, user_id) DO UPDATE SET seq = excluded.seq`).run(one(all), one(people), anyMessage().seq),
      forgetRead: on => on.prepare('DELETE FROM channel_reads WHERE channel_id = ? AND user_id = ?').run(one(all), one(people)),
      block: on => on.prepare('INSERT OR IGNORE INTO blocks (user_id, blocked_id) VALUES (?, ?)').run(one(people), one(people)),
      unblock: on => on.prepare('DELETE FROM blocks WHERE user_id = ? AND blocked_id = ?').run(one(people), one(people)),
      hide: on => on.prepare('INSERT OR IGNORE INTO hidden_messages (user_id, message_id) VALUES (?, ?)').run(one(people), anyMessage().id),
      unhide: on => on.prepare('DELETE FROM hidden_messages WHERE user_id = ? AND message_id = ?').run(one(people), anyMessage().id),
      accountGone: on => rnd(20) || on.prepare("UPDATE messages SET user_id = 'deleted' WHERE user_id = ?").run('cy'),
      undone: on => { on.exec('BEGIN'); changes.edit(on); changes.send(on); look(); on.exec('ROLLBACK'); },
    };
    const look = () => {
      for (const who of people) for (const group of ['g', 'h']) {
        const fresh = readAgain(db);
        assert.deepEqual(mentions.of(who, group, who, named(who)), fresh(who, group), `${who} in ${group}`);
      }
    };
    for (let i = 0; i < 30; i++) changes.send(db);
    look();
    reads.all = 0;
    let looks = 0;
    for (let i = 0; i < 1000; i++) {
      const name = one(Object.keys(changes));
      // Now and then the other server makes the change; never in the middle of an undone one.
      const on = name !== 'undone' && rnd(20) === 0 ? other : db;
      changes[name](on);
      if (rnd(3)) { look(); looks += 8; }
    }
    // It did keep them: most looks didn't read everything again.
    assert.ok(reads.all < looks / 2, `${reads.all} of ${looks}`);
    other.close();
    db.close();
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

// Reads everything, over a connection's own statements: what the kept answers are compared with.
const once = new WeakMap();
function readAgain(db) {
  if (!once.has(db)) {
    const all = db.prepare(`SELECT m.seq, m.channel_id AS channelId, m.text, (r.user_id = @me AND m.no_reply_ping = 0) AS reply,
        EXISTS (SELECT 1 FROM message_pings p WHERE p.message_id = m.id AND p.user_id = @me) AS pinged
      FROM messages m JOIN channels c ON c.id = m.channel_id LEFT JOIN messages r ON r.id = m.reply_to
      WHERE c.group_id = @group AND m.user_id != @me AND m.deleted = 0
        AND (instr(m.text, '@') > 0 OR m.reply_to IS NOT NULL OR m.edited_at IS NOT NULL)
        AND m.seq > COALESCE((SELECT seq FROM channel_reads cr WHERE cr.channel_id = c.id AND cr.user_id = @me), 0)
        AND ((r.user_id = @me AND m.no_reply_ping = 0) OR m.text LIKE '%@' || @me || '%' OR pinged)
        AND NOT EXISTS (SELECT 1 FROM blocks b WHERE b.user_id = @me AND b.blocked_id = m.user_id)
        AND NOT EXISTS (SELECT 1 FROM hidden_messages h WHERE h.user_id = @me AND h.message_id = m.id)
      ORDER BY m.seq DESC LIMIT 500`);
    once.set(db, (me, group) => all.all({ me, group }).map(({ seq, channelId, text, reply, pinged }) => (
      { seq, channelId, reply: reply === 1, tagged: named(me).test(text) || pinged === 1 })));
  }
  return once.get(db);
}

test('a poll with nothing new reads nothing again, and what is kept is limited', () => {
  const db = filled(':memory:');
  const reads = counting(db);
  const send = db.prepare("INSERT INTO messages (id, channel_id, user_id, text, created_at) VALUES (?, ?, 'cy', ?, 1)");
  let next = 0;
  const mentions = createMentions({ db, people: 3, messages: 20 });
  const count = (who, group) => mentions.of(who, group, who, named(who)).length;
  for (let i = 0; i < 8; i++) send.run(`m${next++}`, 'g1', 'hi @ana @ben');
  assert.equal(count('ana', 'g'), 8);
  assert.equal(reads.all, 1);
  assert.equal(count('ana', 'g'), 8);
  send.run(`m${next++}`, 'g2', '@ana');
  db.prepare("UPDATE messages SET text = 'never mind' WHERE id = 'm0'").run();
  assert.equal(count('ana', 'g'), 8);
  assert.equal(reads.all, 1);
  assert.deepEqual(mentions.size(), { people: 1, messages: 8 });
  // A new name is looked up again.
  assert.equal(mentions.of('ana', 'g', 'ben', named('ben')).length, 7);
  assert.equal(count('ana', 'g'), 8);
  assert.equal(reads.all, 3);
  // Whoever wasn't asked about for longest goes first when there's too much.
  count('ben', 'g');
  count('anabel', 'g');
  assert.deepEqual(mentions.size(), { people: 3, messages: 15 });
  for (let i = 0; i < 3; i++) send.run(`m${next++}`, 'g1', '@ana @ben');
  count('ben', 'g');
  assert.deepEqual(mentions.size(), { people: 3, messages: 18 });
  count('ana', 'g'); // 11 more would be over the 20 messages: the other two go
  assert.deepEqual(mentions.size(), { people: 1, messages: 11 });
  // With 500 of them only the newest are counted, as always, and nothing is kept.
  for (let i = 0; i < 500; i++) send.run(`m${next++}`, 'g1', '@ana');
  assert.equal(count('ana', 'g'), 500);
  assert.equal(mentions.of('ana', 'g', 'ana', named('ana'))[0].seq, next);
  assert.deepEqual(mentions.size(), { people: 0, messages: 0 });
  db.close();
});

test('newer mentions are searched from the last look on, not from the read mark', () => {
  const db = filled(':memory:');
  const plans = [];
  const prepare = db.prepare.bind(db);
  db.prepare = sql => {
    if (/AS role_ping/.test(sql)) plans.push(prepare('EXPLAIN QUERY PLAN ' + sql).all().map(row => row.detail).join(' | '));
    return prepare(sql);
  };
  createMentions({ db });
  assert.equal(plans.length, 3);
  assert.match(plans[0], /SEARCH m USING INDEX messages_by_mention \(channel_id=\? AND seq>\?\)/);
  assert.match(plans[1], /SEARCH m USING INDEX messages_by_mention \(channel_id=\? AND seq>\?\)/);
  assert.match(plans[2], /SEARCH m USING INTEGER PRIMARY KEY/);
  db.close();
});
