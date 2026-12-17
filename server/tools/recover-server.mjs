// Recovers a deleted server's newest members, channels and messages from the database files' unused space, after the
// server was brought back from an older copy (tools/restore-account.mjs).
//
//   cp /var/lib/destinova/live/destinova.db /root/scan.db; cp /var/lib/destinova/live/destinova.db-wal /root/scan.db-wal
//   node tools/recover-server.mjs <live destinova.db> <server name or id> --since 2026-12-16T10:00Z \
//     --scan /root/scan.db --scan /root/scan.db-wal [--apply]
//
// SQLite doesn't wipe what it deletes: a deleted row stays in the file (in a freed page, in the free space of a page
// still in use, or in an older page image in the -wal file) until something is written over it. This reads the
// files' raw bytes, finds rows that name the server (its id, or one of its channels'), and reads them back as SQLite
// stores them. Only rows made since --since and not in the live database are taken. A message any copy shows as
// deleted stays deleted; of an edited one the newest copy is taken. Pictures, roles and reactions aren't recovered
// (pictures are too big to be kept whole there). Stop the site before --apply.
import { readFileSync } from 'node:fs';
import { DatabaseSync } from 'node:sqlite';

const args = process.argv.slice(2);
const apply = args.includes('--apply');
const values = name => args.flatMap((a, i) => (a === name ? [args[i + 1]] : []));
const [livePath, serverName] = args.filter((a, i) => !a.startsWith('--') && !['--since', '--scan'].includes(args[i - 1]));
const since = Date.parse(values('--since')[0] ?? '');
const scans = values('--scan');
if (!livePath || !serverName || Number.isNaN(since) || !scans.length) {
  console.error('Usage: node tools/recover-server.mjs <live destinova.db> <server name or id> --since <time> --scan <file> [--scan <file>] [--apply]');
  process.exit(2);
}

const live = new DatabaseSync(livePath);
live.exec('PRAGMA busy_timeout = 5000');
const quote = name => `"${name.replaceAll('"', '""')}"`;
const servers = live.prepare("SELECT id, name FROM groups WHERE kind = 'server' AND (id = ?1 OR name = ?1 COLLATE NOCASE)").all(serverName);
if (servers.length !== 1) fail(servers.length ? `Several servers are called that: ${servers.map(s => s.id).join(', ')}.` : `No server "${serverName}".`);
const [server] = servers;
const pageSize = live.prepare('PRAGMA page_size').get().page_size;
const maxLocal = pageSize - 35; // a table row longer than this goes on in overflow pages: not recovered

const schema = name => live.prepare(`PRAGMA table_info(${quote(name)})`).all();
const files = scans.map(path => ({ path, bytes: readFileSync(path) }));

// ---------- Reading SQLite's row format ----------
function varint(buf, at) {
  let value = 0n;
  for (let i = 0; i < 9; i++) {
    const byte = buf[at + i];
    if (byte === undefined) return null;
    if (i === 8) return { value: (value << 8n) | BigInt(byte), length: 9 };
    value = (value << 7n) | BigInt(byte & 0x7f);
    if (!(byte & 0x80)) return { value, length: i + 1 };
  }
  return null;
}
const sizeOf = type => (type === 0 || type === 8 || type === 9 ? 0 : type <= 4 ? type : type === 5 ? 6 : type <= 7 ? 8
  : type >= 12 ? Math.floor((type - 12) / 2) : -1);
function decode(buf, at, type) {
  if (type === 0) return null;
  if (type === 8) return 0;
  if (type === 9) return 1;
  if (type >= 1 && type <= 6) {
    const n = sizeOf(type);
    let v = 0n;
    for (let i = 0; i < n; i++) v = (v << 8n) | BigInt(buf[at + i]);
    if (buf[at] & 0x80) v -= 1n << BigInt(8 * n);
    return Number(v);
  }
  if (type === 7) return buf.readDoubleBE(at);
  if (type >= 13 && type % 2) return buf.toString('utf8', at, at + sizeOf(type));
  return Uint8Array.from(buf.subarray(at, at + sizeOf(type)));
}
const fits = (value, column) => {
  if (value === null) return !column.notnull || (column.pk && /^INTEGER$/i.test(column.type));
  if (/INT/i.test(column.type)) return typeof value === 'number';
  if (/TEXT/i.test(column.type)) return typeof value === 'string' && !value.includes('\uFFFD');
  if (/BLOB/i.test(column.type)) return value instanceof Uint8Array;
  return true;
};
const defaultOf = column => {
  const d = column.dflt_value;
  if (d == null || /^NULL$/i.test(d)) return null;
  if (/^-?\d+$/.test(d)) return Number(d);
  return d.replace(/^'(.*)'$/s, '$1');
};

// Every row of `table` in the scanned bytes whose column `anchorColumn` is `anchor`: found by the anchor's bytes,
// then by the record header just before it (a header that, read from there, puts that column exactly at the anchor).
function carve(table, anchorColumn, anchor) {
  const columns = schema(table);
  const k = columns.findIndex(c => c.name === anchorColumn);
  const needle = Buffer.from(anchor, 'utf8');
  const anchorType = 13 + 2 * needle.length;
  const rows = [];
  let overflowed = 0;
  for (const { bytes } of files) {
    for (let o = bytes.indexOf(needle); o !== -1; o = bytes.indexOf(needle, o + 1)) {
      for (let p = Math.max(0, o - 400); p < o; p++) {
        const head = varint(bytes, p);
        if (!head || head.value < 2n || head.value > 120n) continue;
        const headerLength = Number(head.value);
        const dataStart = p + headerLength;
        if (dataStart > o) continue;
        const types = [];
        let at = p + head.length;
        let bad = false;
        while (at < dataStart) {
          const t = varint(bytes, at);
          if (!t || t.value > 100000n || sizeOf(Number(t.value)) < 0) { bad = true; break; }
          types.push(Number(t.value));
          at += t.length;
        }
        if (bad || at !== dataStart || types.length <= k || types.length > columns.length || types[k] !== anchorType) continue;
        let offset = dataStart;
        for (let i = 0; i < k; i++) offset += sizeOf(types[i]);
        if (offset !== o) continue;
        const payload = headerLength + types.reduce((n, t) => n + sizeOf(t), 0);
        if (payload > maxLocal) { overflowed++; continue; }
        if (dataStart + payload - headerLength > bytes.length) continue;
        const row = {};
        let pos = dataStart;
        let ok = true;
        columns.forEach((column, i) => {
          const value = i < types.length ? decode(bytes, pos, types[i]) : defaultOf(column);
          if (i < types.length) pos += sizeOf(types[i]);
          if (!(column.pk && /^INTEGER$/i.test(column.type)) && !fits(value, column)) ok = false;
          row[column.name] = value;
        });
        if (!ok) continue;
        // The row id comes just before the header, after the payload length, unless the space was reused for SQLite's
        // own bookkeeping (a freed cell loses its first 4 bytes).
        const rowidColumn = columns.find(c => c.pk && /^INTEGER$/i.test(c.type));
        if (rowidColumn) {
          row[rowidColumn.name] = null;
          for (let length = 1; length <= 9 && p - length >= 1; length++) {
            const id = varint(bytes, p - length);
            if (!id || id.length !== length || id.value <= 0n) continue;
            for (let n = 1; n <= 9 && p - length - n >= 0; n++) {
              const size = varint(bytes, p - length - n);
              if (size && size.length === n && size.value === BigInt(payload)) { row[rowidColumn.name] = Number(id.value); break; }
            }
            if (row[rowidColumn.name] != null) break;
          }
        }
        rows.push(row);
        break;
      }
    }
  }
  return { rows, overflowed };
}

// ---------- What belongs to the server ----------
const recent = value => Number(value) >= since && Number(value) <= Date.now() + 3600e3;
const exists = (table, column, value) => !!live.prepare(`SELECT 1 FROM ${quote(table)} WHERE ${quote(column)} = ?`).get(value);
const userExists = id => exists('users', 'id', id);
const banned = live.prepare('SELECT 1 FROM bans WHERE group_id = ? AND user_id = ?');
const same = (a, b) => JSON.stringify(a) === JSON.stringify(b);
function newest(copies, time) {
  return copies.sort((a, b) => Number(b[time] ?? 0) - Number(a[time] ?? 0))[0];
}
function byKey(rows, key) {
  const map = new Map();
  for (const row of rows) {
    const k = key(row);
    if (!map.has(k)) map.set(k, []);
    map.get(k).push(row);
  }
  return map;
}

let overflowed = 0;
const channelRows = carve('channels', 'group_id', server.id);
overflowed += channelRows.overflowed;
const channels = [];
for (const copies of byKey(channelRows.rows.filter(c => recent(c.created_at)), c => c.id).values()) {
  if (exists('channels', 'id', copies[0].id) || !copies.every(c => same(c, copies[0]))) continue;
  const c = { ...copies[0] };
  if (c.category_id != null && !exists('categories', 'id', c.category_id)) c.category_id = null;
  channels.push(c);
}
const channelIds = [...live.prepare('SELECT id FROM channels WHERE group_id = ?').all(server.id).map(c => c.id), ...channels.map(c => c.id)];

const memberRows = carve('members', 'group_id', server.id);
overflowed += memberRows.overflowed;
const members = [];
for (const copies of byKey(memberRows.rows.filter(m => recent(m.joined_at)), m => m.user_id).values()) {
  const m = newest(copies, 'joined_at');
  if (!userExists(m.user_id) || banned.get(server.id, m.user_id) || live.prepare('SELECT 1 FROM members WHERE group_id = ? AND user_id = ?').get(server.id, m.user_id)) continue;
  members.push(m);
}

const messageRows = [];
for (const id of channelIds) {
  const found = carve('messages', 'channel_id', id);
  overflowed += found.overflowed;
  messageRows.push(...found.rows.filter(m => recent(m.created_at)));
}
const messages = [];
for (const copies of byKey(messageRows, m => m.id).values()) {
  // A copy showing it erased wins: nothing deleted on purpose comes back.
  if (copies.some(c => Number(c.deleted) === 1) || exists('messages', 'id', copies[0].id)) continue;
  const m = { ...newest(copies, 'edited_at') };
  m.seq = copies.map(c => c.seq).find(s => s != null && !exists('messages', 'seq', s)) ?? null;
  if (!userExists(m.user_id)) m.user_id = 'deleted';
  if (m.picture_id != null && !exists('pictures', 'id', m.picture_id)) m.picture_id = null;
  m.more_pictures = null;
  if (!m.text && m.picture_id == null) continue; // only a picture, and that's gone
  messages.push(m);
}
const ids = new Set(messages.map(m => m.id));
for (const m of messages) if (m.reply_to != null && !ids.has(m.reply_to) && !exists('messages', 'id', m.reply_to)) m.reply_to = null;
// Messages whose place (seq) wasn't readable go where their time puts them in their channel, in a free number
// between the messages before and after them.
const unplaced = messages.filter(m => m.seq == null).sort((a, b) => Number(a.created_at) - Number(b.created_at));
const taken = new Set(messages.map(m => m.seq).filter(s => s != null));
for (const m of unplaced) {
  const before = Math.max(live.prepare('SELECT MAX(seq) AS s FROM messages WHERE channel_id = ? AND created_at <= ?').get(m.channel_id, m.created_at).s ?? 0,
    ...messages.filter(o => o.seq != null && o.channel_id === m.channel_id && Number(o.created_at) <= Number(m.created_at)).map(o => o.seq));
  const after = live.prepare('SELECT MIN(seq) AS s FROM messages WHERE channel_id = ? AND created_at > ?').get(m.channel_id, m.created_at).s ?? Infinity;
  for (let s = before + 1; s < after && s < before + 100000; s++) {
    if (!taken.has(s) && !exists('messages', 'seq', s)) { m.seq = s; taken.add(s); break; }
  }
}
const placed = messages.filter(m => m.seq != null);

// Anyone who wrote one of these messages (a join notice included) was in the server then. They go back in too,
// unless what was recovered shows them leaving, kicked or banned after that.
const byName = new Map(live.prepare('SELECT id, username FROM users').all().map(u => [u.username, u.id]));
const out = new Map(); // user id → when they left
const noteOut = (id, at) => { if (id && Number(at) > (out.get(id) ?? 0)) out.set(id, Number(at)); };
for (const m of messages) {
  if (['leave', 'kick', 'ban'].includes(m.kind)) noteOut(m.user_id, m.created_at);
  if (m.kind === 'audit') {
    if (/^(left the server|was (banned|kicked)\b)/.test(m.text)) noteOut(m.user_id, m.created_at);
    const target = /^(?:banned|kicked) (.+)$/.exec(m.text)?.[1];
    if (target) {
      const id = byName.get(target) ?? [...byName].find(([n]) => n.split('#')[0] === target && [...byName.keys()].filter(o => o.split('#')[0] === target).length === 1)?.[1];
      noteOut(id, m.created_at);
    }
  }
}
const writers = new Map(); // user id → first and last message
for (const m of messages) {
  if (m.user_id === 'deleted' || ['leave', 'kick', 'ban'].includes(m.kind)) continue;
  const w = writers.get(m.user_id) ?? { first: Infinity, last: 0 };
  writers.set(m.user_id, { first: Math.min(w.first, Number(m.created_at)), last: Math.max(w.last, Number(m.created_at)) });
}
const fromMessages = [];
for (const [id, { first, last }] of writers) {
  if (members.some(m => m.user_id === id) || (out.get(id) ?? 0) >= last) continue;
  if (banned.get(server.id, id) || live.prepare('SELECT 1 FROM members WHERE group_id = ? AND user_id = ?').get(server.id, id)) continue;
  fromMessages.push({ group_id: server.id, user_id: id, joined_at: first, nickname: null });
}
members.push(...fromMessages);
// A member row found in unused space may be from someone who left since: out if what was recovered says so.
for (let i = members.length - 1; i >= 0; i--) {
  const m = members[i];
  if ((out.get(m.user_id) ?? 0) >= Math.max(Number(m.joined_at), writers.get(m.user_id)?.last ?? 0)) members.splice(i, 1);
}
const leftOut = [...out.keys()].filter(id => !members.some(m => m.user_id === id) && (writers.has(id) || memberRows.rows.some(r => r.user_id === id)));

const name = live.prepare('SELECT username FROM users WHERE id = ?');
console.log(`Server: ${server.name} (${server.id}); scanned ${files.map(f => `${f.path} (${Math.round(f.bytes.length / 1e6)} MB)`).join(', ')}`);
console.log(`  channels: ${channels.length}${channels.length ? ` (${channels.map(c => c.name).join(', ')})` : ''}`);
console.log(`  members: ${members.length}${members.length ? ` (${members.map(m => name.get(m.user_id).username).join(', ')})` : ''}`);
if (fromMessages.length) console.log(`    of them ${fromMessages.length} found by their messages: ${fromMessages.map(m => name.get(m.user_id).username).join(', ')}`);
if (leftOut.length) console.log(`    left out (left, kicked or banned): ${leftOut.map(id => name.get(id)?.username ?? id).join(', ')}`);
console.log(`  messages: ${placed.length}${messages.length > placed.length ? ` (${messages.length - placed.length} found but no place in their channel)` : ''}`);
if (placed.length) {
  const times = placed.map(m => Number(m.created_at)).sort((a, b) => a - b);
  console.log(`  from ${new Date(times[0]).toISOString()} to ${new Date(times.at(-1)).toISOString()}`);
  const per = byKey(placed, m => m.channel_id);
  const channelName = id => channels.find(c => c.id === id)?.name ?? live.prepare('SELECT name FROM channels WHERE id = ?').get(id)?.name;
  for (const [id, list] of per) console.log(`    #${channelName(id)}: ${list.length}`);
}
if (overflowed) console.log(`  (${overflowed} rows too long to read back, e.g. very long messages)`);
if (!apply) {
  console.log('\nNothing written (add --apply, with the site stopped).');
  process.exit(0);
}

live.exec('PRAGMA foreign_keys = OFF');
const brokenBefore = new Set(live.prepare('PRAGMA foreign_key_check').all().map(b => JSON.stringify(b)));
live.exec('BEGIN IMMEDIATE');
try {
  const insert = (table, row) => {
    const columns = schema(table).map(c => c.name);
    const empty = v => v instanceof Uint8Array && v.length === 0; // node:sqlite binds an empty blob as NULL
    live.prepare(`INSERT INTO ${quote(table)} (${columns.map(quote).join(', ')}) VALUES (${columns.map(c => (empty(row[c]) ? "X''" : '?')).join(', ')})`)
      .run(...columns.filter(c => !empty(row[c])).map(c => row[c] ?? null));
  };
  for (const c of channels) insert('channels', c);
  for (const m of members) insert('members', m);
  for (const m of placed) insert('messages', m);
  // Recovered members have seen what's there: none of it shows as unread to them.
  const markRead = live.prepare(`INSERT INTO channel_reads (channel_id, user_id, seq, at)
    SELECT id, @me, n, @at FROM (SELECT c.id, COALESCE((SELECT MAX(seq) FROM messages m WHERE m.channel_id = c.id), 0) AS n
      FROM channels c WHERE c.group_id = @group) WHERE n > 0
    ON CONFLICT(channel_id, user_id) DO UPDATE SET seq = MAX(seq, excluded.seq), at = excluded.at WHERE excluded.seq > seq`);
  for (const m of members) markRead.run({ group: server.id, me: m.user_id, at: Date.now() });
  const broken = live.prepare('PRAGMA foreign_key_check').all().filter(b => !brokenBefore.has(JSON.stringify(b)));
  if (broken.length) {
    console.error('Foreign keys would break:', broken.slice(0, 20));
    throw new Error(`${broken.length} broken links`);
  }
  live.exec('COMMIT');
} catch (error) {
  live.exec('ROLLBACK');
  live.exec('PRAGMA foreign_keys = ON');
  fail(`Nothing written: ${error.message}`);
}
live.exec('PRAGMA foreign_keys = ON');
console.log(`\nRecovered into ${server.name}. Start the site again (systemctl start destinova@live).`);

function fail(message) {
  console.error(message);
  process.exit(1);
}
