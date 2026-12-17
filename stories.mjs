import { mkdirSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { randomUUID } from 'node:crypto';

// Keep large files outside SQLite so expiration returns their space to the filesystem.
export function storyStore(db, dir) {
  mkdirSync(dir, { recursive: true, mode: 0o700 });
  const purge = db.prepare('DELETE FROM stories WHERE expires <= ?');
  const ids = db.prepare('SELECT id FROM stories');
  const insert = db.prepare('INSERT INTO stories (id, author, expires, type) VALUES (?, ?, ?, ?)');
  const path = id => join(dir, id);
  function sweep() {
    purge.run(Date.now());
    // Also recover from interrupted uploads, deleted accounts and failed file removals.
    const active = new Set(ids.all().map(row => row.id));
    for (const id of readdirSync(dir)) {
      if (!active.has(id) && /^[a-f0-9-]{36}$/.test(id)) {
        try { rmSync(path(id), { force: true }); }
        catch (error) { console.error('Story removal failed:', error.message); }
      }
    }
  }
  function save(author, type, bytes) {
    const id = randomUUID();
    writeFileSync(path(id), bytes, { flag: 'wx', mode: 0o600 });
    insert.run(id, author, Date.now() + 86400000, type);
    return id;
  }
  return { sweep, save, path };
}
