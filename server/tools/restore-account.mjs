// Brings back one deleted account from a daily database copy (DATA_DIR/backups), without rolling anyone else back.
//
//   node tools/restore-account.mjs <backup.sqlite> <live destinova.db> <username or email>           (look only)
//   node tools/restore-account.mjs <backup.sqlite> <live destinova.db> <username or email> --apply   (write)
//
// Stop the site first (systemctl stop destinova@live) and start it again afterwards: the server keeps names and
// presence in memory. It copies back the account row and every row that was deleted along with it (the servers it
// owned and everything in them, memberships, friends, sessions, ...), following the foreign keys from the backup.
// A row still in the live database is never changed, except that what deleting an account rewrites is put back:
// messages and pictures shown as from "Deleted user" are theirs again, a group chat handed over is theirs again, and
// a link set to NULL points at them again. Rows that are gone from the live database but whose parent is still
// there were deleted by someone later, so they stay gone. Everything runs in one transaction: if any row can't go
// back (a username, email or invite code someone took since), nothing is written.
import { DatabaseSync } from 'node:sqlite';

const [backupPath, livePath, who, flag] = process.argv.slice(2);
if (!backupPath || !livePath || !who || (flag && flag !== '--apply')) {
  console.error('Usage: node tools/restore-account.mjs <backup.sqlite> <live destinova.db> <username or email> [--apply]');
  process.exit(2);
}
const apply = flag === '--apply';
const backup = new DatabaseSync(backupPath, { readOnly: true });
const live = new DatabaseSync(livePath);
live.exec('PRAGMA busy_timeout = 5000');

const quote = name => `"${name.replaceAll('"', '""')}"`;
// A name without its #tag matches when only one account has it.
const found = backup.prepare(`SELECT * FROM users WHERE username = ?1 OR email = ?1 COLLATE NOCASE
  OR (instr(?1, '#') = 0 AND substr(username, 1, length(?1) + 1) = ?1 || '#')`).all(who);
const person = found.find(p => p.username === who || p.email.toLowerCase() === who.toLowerCase()) ?? (found.length === 1 ? found[0] : null);
if (found.length > 1 && !person) fail(`Several accounts are called that: ${found.map(p => p.username).join(', ')}. Give the full name.`);
if (!person) fail(`No account "${who}" in the backup.`);
if (person.id === 'deleted') fail('That is the "Deleted user" placeholder.');
if (live.prepare('SELECT 1 FROM users WHERE id = ?').get(person.id)) fail(`${person.username} still exists in the live database.`);
const taken = live.prepare('SELECT username FROM users WHERE username = ? OR email = ? COLLATE NOCASE').get(person.username, person.email);
if (taken) fail(`${taken.username} in the live database now has that username or email. Rename or remove it first.`);

const liveTables = new Set(live.prepare("SELECT name FROM sqlite_master WHERE type = 'table'").all().map(r => r.name));
const tables = backup.prepare("SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'").all()
  .map(r => r.name).filter(name => liveTables.has(name));
const info = new Map(tables.map(name => {
  const columns = live.prepare(`PRAGMA table_info(${quote(name)})`).all();
  const backupColumns = new Set(backup.prepare(`PRAGMA table_info(${quote(name)})`).all().map(c => c.name));
  const key = columns.filter(c => c.pk).sort((a, b) => a.pk - b.pk).map(c => c.name);
  const shared = columns.map(c => c.name).filter(c => backupColumns.has(c));
  // Foreign keys, grouped by id (a key over several columns is one entry).
  const fks = new Map();
  for (const f of live.prepare(`PRAGMA foreign_key_list(${quote(name)})`).all()) {
    if (!fks.has(f.id)) fks.set(f.id, { parent: f.table, from: [], to: [], onDelete: f.on_delete });
    fks.get(f.id).from.push(f.from);
    fks.get(f.id).to.push(f.to);
  }
  return [name, { key: key.length ? key : shared, shared, fks: [...fks.values()] }];
}));
for (const [, t] of info) for (const f of t.fks) {
  // REFERENCES parent without a column list means the parent's primary key.
  if (f.to.every(c => c == null)) f.to = info.get(f.parent)?.key ?? ['id'];
}

const keyOf = (table, row) => JSON.stringify(info.get(table).key.map(c => row[c]));
const inLive = (table, row) => {
  const { key } = info.get(table);
  return !!live.prepare(`SELECT 1 FROM ${quote(table)} WHERE ${key.map(c => `${quote(c)} IS ?`).join(' AND ')}`)
    .get(...key.map(c => row[c]));
};

// Rows to put back, per table, by key. Only rows missing from the live database are taken, and only they lead on.
const restore = new Map(tables.map(name => [name, new Map()]));
restore.get('users').set(keyOf('users', person), person);
const relink = []; // [table, row, fk]: rows still there whose link to a restored row was set to NULL or rewritten
for (let changed = true; changed;) {
  changed = false;
  for (const name of tables) {
    for (const f of info.get(name).fks) {
      const parents = restore.get(f.parent);
      if (!parents?.size) continue;
      const values = [...parents.values()].map(p => f.to.map(c => p[c]));
      const match = backup.prepare(`SELECT * FROM ${quote(name)} WHERE ${f.from.map(c => `${quote(c)} IS ?`).join(' AND ')}`);
      for (const value of values) {
        if (value.some(v => v == null)) continue;
        for (const row of match.all(...value)) {
          const k = keyOf(name, row);
          if (restore.get(name).has(k)) continue;
          if (inLive(name, row)) {
            relink.push([name, row, f]);
            continue;
          }
          restore.get(name).set(k, row);
          changed = true;
        }
      }
    }
  }
}
// Tables that name a server without a foreign key (e.g. everyone_joined): their rows for restored servers too.
const servers = new Set([...restore.get('groups').values()].map(g => g.id));
for (const name of tables) {
  if (!info.get(name).shared.includes('group_id') || info.get(name).fks.some(f => f.from.includes('group_id'))) continue;
  for (const row of backup.prepare(`SELECT * FROM ${quote(name)}`).all()) {
    if (servers.has(row.group_id) && !inLive(name, row)) restore.get(name).set(keyOf(name, row), row);
  }
}

// Rows that point at something gone from both (e.g. a member who has since deleted their own account) stay out, as
// deleting that would have removed them; a link that would have been set to NULL is NULL.
const exists = (table, columns, values) => {
  if (values.some(v => v == null)) return true;
  if ([...(restore.get(table)?.values() ?? [])].some(r => columns.every((c, i) => r[c] === values[i]))) return true;
  return !!live.prepare(`SELECT 1 FROM ${quote(table)} WHERE ${columns.map(c => `${quote(c)} IS ?`).join(' AND ')}`).get(...values);
};
let skipped = 0;
for (let changed = true; changed;) {
  changed = false;
  for (const [name, rows] of restore) {
    for (const [k, row] of rows) {
      for (const f of info.get(name).fks) {
        if (!liveTables.has(f.parent) || exists(f.parent, f.to, f.from.map(c => row[c]))) continue;
        if (f.onDelete === 'SET NULL') {
          rows.set(k, { ...row, ...Object.fromEntries(f.from.map(c => [c, null])) });
          continue;
        }
        rows.delete(k);
        skipped++;
        changed = true;
        break;
      }
    }
  }
}

// Of the rows still there, only the links pointing at the person (or at a restored row) that differ now.
const fixes = new Map();
for (const [name, row, f] of relink) {
  const { key } = info.get(name);
  const now = live.prepare(`SELECT ${f.from.map(quote).join(', ')} FROM ${quote(name)} WHERE ${key.map(c => `${quote(c)} IS ?`).join(' AND ')}`)
    .get(...key.map(c => row[c]));
  if (!now || f.from.every(c => now[c] === row[c])) continue;
  // Only undo what deleting the account did: NULLed links, "Deleted user", and group chats handed to someone else.
  const handedOver = name === 'groups' && f.from.includes('owner_id') && row.kind === 'group';
  const undoable = f.from.every(c => now[c] == null || now[c] === 'deleted') || handedOver;
  if (!undoable) continue;
  fixes.set(`${name}|${keyOf(name, row)}|${f.from.join(',')}`, { name, row, columns: f.from });
}

console.log(`Account: ${person.username} (${person.email}), id ${person.id}`);
console.log('Rows to put back:');
for (const [name, rows] of restore) if (rows.size) console.log(`  ${name}: ${rows.size}`);
const owned = [...restore.get('groups').values()].filter(g => g.kind === 'server');
if (owned.length) console.log(`Servers: ${owned.map(g => g.name).join(', ')}`);
if (skipped) console.log(`Left out: ${skipped} rows pointing at things deleted since the backup`);
const fixCount = {};
for (const { name } of fixes.values()) fixCount[name] = (fixCount[name] ?? 0) + 1;
if (fixes.size) console.log('Links given back:', Object.entries(fixCount).map(([n, c]) => `${n} ${c}`).join(', '));

if (!apply) {
  console.log('\nNothing written (add --apply, with the site stopped).');
  process.exit(0);
}

// Parents before children: the foreign keys are off while copying and checked as a whole at the end.
live.exec('PRAGMA foreign_keys = OFF');
const brokenBefore = new Set(live.prepare('PRAGMA foreign_key_check').all().map(b => JSON.stringify(b)));
live.exec('BEGIN IMMEDIATE');
try {
  for (const [name, rows] of restore) {
    if (!rows.size) continue;
    const { shared } = info.get(name);
    // node:sqlite binds an empty blob as NULL, so empty ones (videos moved out to files) are written as X''.
    const empty = v => v instanceof Uint8Array && v.length === 0;
    const statements = new Map();
    for (const row of rows.values()) {
      const shape = shared.map(c => (empty(row[c]) ? "X''" : '?')).join(', ');
      if (!statements.has(shape)) statements.set(shape, live.prepare(`INSERT INTO ${quote(name)} (${shared.map(quote).join(', ')}) VALUES (${shape})`));
      statements.get(shape).run(...shared.filter(c => !empty(row[c])).map(c => row[c]));
    }
  }
  for (const { name, row, columns } of fixes.values()) {
    const { key } = info.get(name);
    live.prepare(`UPDATE ${quote(name)} SET ${columns.map(c => `${quote(c)} = ?`).join(', ')} WHERE ${key.map(c => `${quote(c)} IS ?`).join(' AND ')}`)
      .run(...columns.map(c => row[c]), ...key.map(c => row[c]));
  }
  const broken = live.prepare('PRAGMA foreign_key_check').all();
  const ours = broken.filter(b => !brokenBefore.has(JSON.stringify(b)));
  if (ours.length) {
    console.error('Foreign keys would break:', ours.slice(0, 20));
    throw new Error(`${ours.length} broken links`);
  }
  live.exec('COMMIT');
} catch (error) {
  live.exec('ROLLBACK');
  live.exec('PRAGMA foreign_keys = ON');
  fail(`Nothing written: ${error.message}`);
}
live.exec('PRAGMA foreign_keys = ON');
console.log(`\nRestored ${person.username}. Start the site again (systemctl start destinova@live).`);

function fail(message) {
  console.error(message);
  process.exit(1);
}
