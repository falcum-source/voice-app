// The day's database copy is made once and never replaced by a later restart the same day.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, readdirSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { DatabaseSync } from 'node:sqlite';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { openDatabase, startBackups } from '../db.mjs';

test('a restart the same day keeps the copy already made', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'backups-'));
  try {
    const db = openDatabase(dir);
    const backUp = startBackups(db, dir, { delayMs: 1e9 });
    await backUp();
    const folder = join(dir, 'backups');
    const [name] = readdirSync(folder);
    assert.match(name, /^destinova-\d{4}-\d{2}-\d{2}\.sqlite$/);
    writeFileSync(join(folder, name), 'the morning copy');
    await startBackups(db, dir, { delayMs: 1e9 })();
    assert.equal(readFileSync(join(folder, name), 'utf8'), 'the morning copy');
    assert.deepEqual(readdirSync(folder), [name]);
    db.close();
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test('the server goes on while the copy is made, and the copy is whole and private', async () => {
  const dir = mkdtempSync(join(tmpdir(), "backup's-"));
  try {
    const db = openDatabase(dir);
    const add = db.prepare("INSERT INTO users (id, email, username, password, created_at, bio) VALUES (?, ?, ?, 'x', 1, ?)");
    db.exec('BEGIN');
    for (let i = 0; i < 2000; i++) add.run(`u${i}`, `u${i}@example.com`, `u${i}#0001`, 'x'.repeat(8000));
    db.exec('COMMIT');
    const folder = join(dir, 'backups');
    const backUp = startBackups(db, dir, { delayMs: 1e9 });
    let done = false;
    const first = backUp().then(() => { done = true; });
    // Handed to its own thread: nothing has waited for the copy, and a second call joins the one being made.
    assert.equal(done, false);
    assert.ok(readdirSync(folder).every(f => f.endsWith('.part')), readdirSync(folder).join());
    assert.equal(statSync(join(folder, readdirSync(folder)[0])).mode & 0o777, 0o600);
    const second = backUp();
    // Written while it's being copied: a write goes through.
    add.run('late', 'late@example.com', 'late#0001', '');
    assert.equal(done, false);
    await Promise.all([first, second]);
    const files = readdirSync(folder);
    assert.equal(files.length, 1);
    assert.match(files[0], /^destinova-\d{4}-\d{2}-\d{2}\.sqlite$/);
    assert.equal(statSync(join(folder, files[0])).mode & 0o777, 0o600);
    const copy = new DatabaseSync(join(folder, files[0]), { readOnly: true });
    assert.equal(copy.prepare('PRAGMA integrity_check').get().integrity_check, 'ok');
    assert.equal(copy.prepare("SELECT COUNT(*) AS n FROM users WHERE id LIKE 'u%'").get().n, 2000);
    copy.close();
    db.close();
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test('a copy that fails leaves nothing that looks like one, and the next try works', async t => {
  const dir = mkdtempSync(join(tmpdir(), 'backups-'));
  try {
    const db = openDatabase(dir);
    const folder = join(dir, 'backups');
    const backUp = startBackups(db, dir, { delayMs: 1e9 });
    // Yesterday's copies stay when today's fails.
    for (let day = 10; day < 26; day++) writeFileSync(join(folder, `destinova-2020-01-${day}.sqlite`), '');
    const errors = t.mock.method(console, 'error', () => {});
    const main = join(dir, 'destinova.db');
    const bytes = readFileSync(main);
    writeFileSync(join(dir, 'other'), 'not a database, but long enough to be read as one'.repeat(20));
    const broken = { prepare: () => ({ all: () => [{ name: 'main', file: join(dir, 'other') }] }) };
    await startBackups(broken, dir, { delayMs: 1e9 })();
    assert.equal(errors.mock.callCount(), 1);
    assert.match(errors.mock.calls[0].arguments.join(' '), /^Backup failed: /);
    assert.equal(readdirSync(folder).length, 16);
    assert.ok(!readdirSync(folder).some(f => f.endsWith('.part')));
    assert.deepEqual(readFileSync(main), bytes);
    await backUp();
    // The newest 14 are kept.
    assert.equal(readdirSync(folder).length, 14);
    assert.ok(!readdirSync(folder).includes('destinova-2020-01-12.sqlite'));
    assert.ok(readdirSync(folder).includes('destinova-2020-01-13.sqlite'));
    db.close();
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
