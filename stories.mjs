import { mkdirSync, readFileSync, existsSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { randomUUID } from 'node:crypto';

// Keep large files outside SQLite so expiration returns their space to the filesystem.
export function storyStore(db, dir) {
  mkdirSync(dir, { recursive: true, mode: 0o700 });
  const purge = db.prepare('DELETE FROM stories WHERE expires <= ?');
  const ids = db.prepare('SELECT id FROM stories');
  const insert = db.prepare('INSERT INTO stories (id, author, expires, type, official) VALUES (?, ?, ?, ?, ?)');
  const path = id => join(dir, id);
  function sweep() {
    purge.run(Date.now());
    // Also recover from interrupted uploads, deleted accounts and failed file removals.
    const active = new Set(ids.all().map(row => row.id));
    for (const id of readdirSync(dir)) {
      if (!active.has(id.slice(0, 36)) && /^[a-f0-9-]{36}(?:\.layers)?$/.test(id)) {
        try { rmSync(path(id), { force: true }); }
        catch (error) { console.error('Story removal failed:', error.message); }
      }
    }
  }
  function save(author, type, bytes, layers, official = false) {
    const id = randomUUID();
    writeFileSync(path(id), bytes, { flag: 'wx', mode: 0o600 });
    if (layers) writeFileSync(path(id) + '.layers', layers, { flag: 'wx', mode: 0o600 });
    insert.run(id, author, Date.now() + 86400000, type, Number(official));
    return id;
  }
  function layers(id) {
    const file = path(id) + '.layers';
    return existsSync(file) ? readFileSync(file, 'ascii') : null;
  }
  return { sweep, save, path, layers };
}

// Bound the sidecar and validate all transforms before returning them to viewers.
export function validLayers(value) {
  if (value.length > 6000 || !/^[\w-]+={0,2}$/.test(value)) return false;
  try {
    const layers = JSON.parse(Buffer.from(value, 'base64url').toString('utf8'));
    const within = (n, min, max) => Number.isFinite(n) && n >= min && n <= max;
    return Array.isArray(layers) && layers.length <= 16 && layers.every(l => {
      if (!['text','link','sticker'].includes(l.kind) ||
          !within(l.x,0,1) || !within(l.y,0,1) || !within(l.scale,.4,3) ||
          !within(l.angle,-7,7) || !Number.isInteger(l.style) || !within(l.style,0,5) ||
          !Number.isInteger(l.color) || !within(l.color,0,7) ||
          typeof l.text !== 'string' || !l.text.trim() || /[\u0000-\u0009\u000b-\u001f\u202a-\u202e\u2066-\u2069]/.test(l.text)) return false;
      if (l.kind !== 'link') return l.text.length <= (l.kind === 'text' ? 320 : 24);
      const url = new URL(l.text);
      return l.text.length <= 512 && /^https?:\/\/[^\s\\]+$/i.test(l.text) &&
        ['https:', 'http:'].includes(url.protocol) && !!url.hostname && !url.username && !url.password;
    });
  } catch { return false; }
}
