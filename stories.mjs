import { mkdirSync, readFileSync, existsSync, readdirSync, renameSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { randomBytes, randomUUID } from 'node:crypto';

/** How long a story's video can be, in seconds. */
export const STORY_SECONDS = 30;

// Keep large files outside SQLite so expiration returns their space to the filesystem.
//
// A story is <id> (its picture, or its video as it was sent) with, next to it: <id>.layers (what's on top of it), and
// for a video <id>.poster (its first frame, which apps from before video stories show as a picture story) and
// <id>.small (the copy that plays everywhere, once it's made; the one sent is then let go).
const FILE = /^[a-f0-9-]{36}(?:\.(?:layers|poster|small|[a-f0-9]{8}\.part))?$/;
const SENT_KEPT_MS = 10 * 60e3; // for players part way through the one sent when its smaller copy was made

export function storyStore(db, dir, { server = false } = {}) {
  mkdirSync(dir, { recursive: true, mode: 0o700 });
  const table = server ? 'server_stories' : 'stories';
  const views = server ? 'server_story_views' : 'story_views';
  const purge = db.prepare(`DELETE FROM ${table} WHERE expires <= ?`);
  const ids = db.prepare(`SELECT id FROM ${table}`);
  const has = db.prepare(`SELECT 1 FROM ${table} WHERE id = ?`);
  const drop = db.prepare(`DELETE FROM ${table} WHERE id = ? AND author = ?`);
  const videos = db.prepare(`SELECT id FROM ${table} WHERE type LIKE 'video/%' AND expires > ? ORDER BY expires DESC`);
  const insert = db.prepare(`INSERT INTO ${table} (id, author, expires, type, ${server ? 'group_id' : 'official'}) VALUES (?, ?, ?, ?, ?)`);
  const mark = db.prepare(`INSERT OR IGNORE INTO ${views} (story, viewer) VALUES (?, ?)`);
  const watched = db.prepare(`SELECT u.username FROM ${views} v JOIN users u ON u.id = v.viewer
    WHERE v.story = ? AND v.viewer <> ? ORDER BY u.username COLLATE NOCASE`);
  const view = (id, viewer) => mark.run(id, viewer);
  const viewers = (id, me) => watched.all(id, me).map(v => v.username);
  const path = id => join(dir, id);
  function sweep() {
    purge.run(Date.now());
    // Also recover from interrupted uploads, deleted accounts and failed file removals.
    const active = new Set(ids.all().map(row => row.id));
    for (const name of readdirSync(dir)) {
      if (!FILE.test(name) || (active.has(name.slice(0, 36)) && !replaced(name))) continue;
      try { rmSync(path(name), { force: true }); }
      catch (error) { console.error('Story removal failed:', error.message); }
    }
  }
  // Whether `name` is a video as it was sent, whose smaller copy has been there a while.
  function replaced(name) {
    const small = name.length === 36 && statSync(path(name) + '.small', { throwIfNoEntry: false });
    return Boolean(small) && Date.now() - small.mtimeMs > SENT_KEPT_MS;
  }
  function save(author, type, bytes, layers, { official = false, groupId } = {}) {
    const id = randomUUID();
    writeFileSync(path(id), bytes, { flag: 'wx', mode: 0o600 });
    if (layers) writeFileSync(path(id) + '.layers', layers, { flag: 'wx', mode: 0o600 });
    insert.run(id, author, Date.now() + 86400000, type, server ? groupId : Number(official));
    return id;
  }
  // The same for a video received as the file `from`, which moves here; `poster`: its first frame, if there is one.
  function saveVideo(author, type, from, poster, layers, { official = false, groupId } = {}) {
    const id = randomUUID();
    renameSync(from, path(id));
    if (poster) writeFileSync(path(id) + '.poster', poster, { flag: 'wx', mode: 0o600 });
    if (layers) writeFileSync(path(id) + '.layers', layers, { flag: 'wx', mode: 0o600 });
    insert.run(id, author, Date.now() + 86400000, type, server ? groupId : Number(official));
    return id;
  }
  // Takes `author`'s own story down before its day is over; false if it isn't theirs (or is gone already).
  function remove(id, author) {
    if (!drop.run(id, author).changes) return false;
    for (const kind of ['', '.layers', '.poster', '.small']) {
      try { rmSync(path(id) + kind, { force: true }); }
      catch (error) { console.error('Story removal failed:', error.message); } // the next sweep tries again
    }
    return true;
  }
  // Makes video `id`'s smaller copy with `make(input, output, seconds)` (media.mjs), then plays that one.
  async function shrink(id, make) {
    // Its own name: during an update the old and the new server can both be at it.
    const part = `${path(id)}.${randomBytes(4).toString('hex')}.part`;
    try {
      if (await make(path(id), part, STORY_SECONDS + 1) && !small(id) && has.get(id)) renameSync(part, path(id) + '.small');
    } finally {
      rmSync(part, { force: true });
    }
  }
  const small = id => existsSync(path(id) + '.small');
  // Videos still without one (the server stopped before it was made).
  const unshrunk = () => videos.all(Date.now()).map(row => row.id).filter(id => !small(id));
  const poster = id => (existsSync(path(id) + '.poster') ? path(id) + '.poster' : null);
  function layers(id) {
    const file = path(id) + '.layers';
    return existsSync(file) ? readFileSync(file, 'ascii') : null;
  }
  return { sweep, save, saveVideo, remove, view, viewers, shrink, small, unshrunk, poster, path, layers };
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
      // A link can have its own wording (one line) in place of its site's name.
      if (l.label !== undefined && (typeof l.label !== 'string' || l.label.length > 160 ||
          /[\u0000-\u001f\u202a-\u202e\u2066-\u2069]/.test(l.label))) return false;
      const url = new URL(l.text);
      return l.text.length <= 512 && /^https?:\/\/[^\s\\]+$/i.test(l.text) &&
        ['https:', 'http:'].includes(url.protocol) && !!url.hostname && !url.username && !url.password;
    });
  } catch { return false; }
}
