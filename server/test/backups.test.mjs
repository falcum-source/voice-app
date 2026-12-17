// The day's database copy is made once and never replaced by a later restart the same day.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { openDatabase, startBackups } from '../db.mjs';

test('a restart the same day keeps the copy already made', () => {
  const dir = mkdtempSync(join(tmpdir(), 'backups-'));
  try {
    const db = openDatabase(dir);
    const backUp = startBackups(db, dir, { delayMs: 1e9 });
    backUp();
    const folder = join(dir, 'backups');
    const [name] = readdirSync(folder);
    assert.match(name, /^destinova-\d{4}-\d{2}-\d{2}\.sqlite$/);
    writeFileSync(join(folder, name), 'the morning copy');
    startBackups(db, dir, { delayMs: 1e9 })();
    assert.equal(readFileSync(join(folder, name), 'utf8'), 'the morning copy');
    assert.deepEqual(readdirSync(folder), [name]);
    db.close();
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
