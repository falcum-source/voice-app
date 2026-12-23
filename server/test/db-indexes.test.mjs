// How the database is opened, and its indexes: deleting something must not read whole tables to find what points to it,
// and opening waits for a server that is still writing to it (a live update runs two next to each other for a moment).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { once } from 'node:events';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { Worker } from 'node:worker_threads';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

const plan = (db, sql) => db.prepare('EXPLAIN QUERY PLAN ' + sql).all().map(row => row.detail);

test('deleting a message, picture or channel never reads every message or picture', () => {
  const db = openDatabase(':memory:');
  for (const table of ['messages', 'pictures', 'channels']) {
    const steps = plan(db, `DELETE FROM ${table} WHERE id = 'x'`);
    assert.deepEqual(steps.filter(step => /^SCAN (messages|hidden_messages|pictures)\b/.test(step)), [], `${table}: ${steps.join(' | ')}`);
  }
  db.close();
});

// The plan of the one query the server prepares that matches [words].
function serverPlan(words) {
  const db = openDatabase(':memory:');
  const found = [];
  const prepare = db.prepare.bind(db);
  db.prepare = sql => { if (words.test(sql)) found.push(sql); return prepare(sql); };
  createApp({ db, liveKit: liveKit({}) });
  assert.equal(found.length, 1);
  return plan({ prepare }, found[0]);
}

test('a server’s list of sounds is read without their audio', () => {
  assert.deepEqual(serverPlan(/^SELECT id, name, emoji, key.* FROM group_sounds WHERE group_id/),
    ['SEARCH group_sounds USING COVERING INDEX sounds_by_group (group_id=?)']);
});

test('a server that starts finds the calls still open without reading every message', () => {
  assert.match(serverPlan(/WHERE m.kind = 'call' AND m.text = 'started a call'/)[0], /USING INDEX messages_open_calls/);
});

test('the inbox only goes through the stretch of messages it asks for', () => {
  const look = serverPlan(/m\.seq >= @from AND m\.seq < @before/).join(' | ');
  assert.match(look, /SEARCH m USING INDEX messages_by_mention \(channel_id=\? AND seq>\? AND seq<\?\)/);
  assert.match(serverPlan(/FROM json_each\(@seqs\) j CROSS JOIN messages m ON m\.seq = j\.value JOIN users/).join(' | '), /SEARCH m USING INTEGER PRIMARY KEY/);
});

test('a reply and a message keep standing when what they point to is deleted', () => {
  const db = openDatabase(':memory:');
  db.exec(`INSERT INTO users (id, email, username, password, created_at) VALUES ('u', 'u@example.com', 'u#0001', 'x', 1);
    INSERT INTO groups (id, name, owner_id, invite_code, created_at) VALUES ('g', 'Squad', 'u', 'CODE', 1);
    INSERT INTO channels (id, group_id, name, created_at) VALUES ('c', 'g', 'general', 1), ('d', 'g', 'other', 1);
    INSERT INTO pictures (id, channel_id, user_id, image, type, width, height, created_at) VALUES ('p', 'c', 'u', X'00', 'image/png', 1, 1, 1),
      ('q', 'd', 'u', X'00', 'image/png', 1, 1, 1);
    INSERT INTO messages (id, channel_id, user_id, text, reply_to, picture_id, created_at) VALUES ('m', 'd', 'u', 'first', NULL, NULL, 1),
      ('n', 'c', 'u', 'reply', 'm', 'p', 2);
    INSERT INTO hidden_messages (user_id, message_id) VALUES ('u', 'm'), ('u', 'n')`);
  db.prepare("DELETE FROM pictures WHERE id = 'p'").run();
  assert.deepEqual({ ...db.prepare("SELECT reply_to, picture_id FROM messages WHERE id = 'n'").get() }, { reply_to: 'm', picture_id: null });
  db.prepare("DELETE FROM channels WHERE id = 'd'").run();
  assert.deepEqual({ ...db.prepare("SELECT reply_to, picture_id FROM messages WHERE id = 'n'").get() }, { reply_to: null, picture_id: null });
  assert.deepEqual(db.prepare('SELECT message_id FROM hidden_messages').all().map(row => row.message_id), ['n']);
  assert.equal(db.prepare('SELECT COUNT(*) AS n FROM pictures').get().n, 0);
  assert.deepEqual(db.prepare('PRAGMA foreign_key_check').all(), []);
  db.close();
});

test('opening the database waits for another server that is writing to it', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'opening-'));
  let writer;
  try {
    const old = openDatabase(dir);
    old.exec('DROP INDEX messages_by_reply'); // as made by a server from before this index
    old.close();
    writer = new Worker(`const { parentPort, workerData } = require('node:worker_threads');
      const db = new (require('node:sqlite').DatabaseSync)(workerData);
      db.exec('BEGIN IMMEDIATE');
      parentPort.postMessage('writing');
      Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 300);
      db.exec('COMMIT');
      db.close();`, { eval: true, workerData: join(dir, 'destinova.db') });
    await once(writer, 'message');
    const db = openDatabase(dir);
    assert.ok(db.prepare("SELECT 1 FROM sqlite_master WHERE name = 'messages_by_reply'").get());
    // Once open, a request never waits for another process.
    assert.equal(db.prepare('PRAGMA busy_timeout').get().timeout, 0);
    // The file is read through the system's file cache.
    assert.equal(db.prepare('PRAGMA mmap_size').get().mmap_size, 1073741824);
    db.close();
  } finally {
    await writer?.terminate();
    rmSync(dir, { recursive: true, force: true });
  }
});
