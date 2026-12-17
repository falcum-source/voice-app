// Puts people back in a server after it was restored from an older copy (tools/restore-account.mjs), as they'd have
// joined it: with the server's automatic roles, and its messages so far marked read. Banned people stay out.
//
//   node tools/rejoin-members.mjs <live destinova.db> <server name or id> --since 2026-12-16T10:11Z [--apply]
//     everyone whose account was made since then (for the server everyone is put in automatically, AUTO_JOIN_INVITE)
//   node tools/rejoin-members.mjs <live destinova.db> <server name or id> --from <other copy.sqlite> [--apply]
//     everyone who is a member in that copy (e.g. a newer one from Hetzner's server backups) and still has an account
//
// Without --apply it only lists them. Stop the site first and start it again afterwards (it keeps members in memory).
import { DatabaseSync } from 'node:sqlite';

const args = process.argv.slice(2);
const apply = args.includes('--apply');
const option = name => (args.includes(name) ? args[args.indexOf(name) + 1] : null);
const [livePath, serverName] = args.filter((a, i) => !a.startsWith('--') && !['--since', '--from'].includes(args[i - 1]));
const since = option('--since');
const from = option('--from');
if (!livePath || !serverName || !!since === !!from) {
  console.error('Usage: node tools/rejoin-members.mjs <live destinova.db> <server name or id> (--since <time> | --from <copy.sqlite>) [--apply]');
  process.exit(2);
}

const live = new DatabaseSync(livePath);
live.exec('PRAGMA busy_timeout = 5000');
const servers = live.prepare("SELECT id, name FROM groups WHERE kind = 'server' AND (id = ?1 OR name = ?1 COLLATE NOCASE)").all(serverName);
if (servers.length !== 1) fail(servers.length ? `Several servers are called that: ${servers.map(s => s.id).join(', ')}. Give its id.` : `No server "${serverName}".`);
const [server] = servers;

let people;
if (since) {
  const at = Date.parse(since);
  if (Number.isNaN(at)) fail(`"${since}" isn't a time (e.g. 2026-12-16T10:11Z).`);
  people = live.prepare("SELECT id, username, created_at AS at FROM users WHERE created_at >= ? AND id != 'deleted'").all(at);
} else {
  const copy = new DatabaseSync(from, { readOnly: true });
  const have = new Set(live.prepare('SELECT id FROM users').all().map(u => u.id));
  people = copy.prepare('SELECT u.id, u.username, m.joined_at AS at FROM members m JOIN users u ON u.id = m.user_id WHERE m.group_id = ?')
    .all(server.id).filter(p => have.has(p.id) && p.id !== 'deleted');
}
const member = live.prepare('SELECT 1 FROM members WHERE group_id = ? AND user_id = ?');
const banned = live.prepare('SELECT 1 FROM bans WHERE group_id = ? AND user_id = ?');
const missing = people.filter(p => !member.get(server.id, p.id) && !banned.get(server.id, p.id));

console.log(`Server: ${server.name} (${server.id}), ${live.prepare('SELECT COUNT(*) AS n FROM members WHERE group_id = ?').get(server.id).n} members now`);
console.log(`To put back: ${missing.length}`);
for (const p of missing) console.log(`  ${p.username}`);
if (!apply) {
  console.log('\nNothing written (add --apply, with the site stopped).');
  process.exit(0);
}

const autoRoles = live.prepare('SELECT id FROM roles WHERE group_id = ? AND auto = 1').all(server.id).map(r => r.id);
const insert = live.prepare('INSERT OR IGNORE INTO members (group_id, user_id, joined_at) VALUES (?, ?, ?)');
const give = live.prepare('INSERT OR IGNORE INTO member_roles (role_id, group_id, user_id) VALUES (?, ?, ?)');
const markRead = live.prepare(`INSERT INTO channel_reads (channel_id, user_id, seq, at)
  SELECT id, @me, n, @at FROM (SELECT c.id, MAX(COALESCE((SELECT MAX(seq) FROM messages m WHERE m.channel_id = c.id), 0),
    COALESCE((SELECT MAX(number) FROM tickets t WHERE t.channel_id = c.id), 0),
    COALESCE((SELECT MAX(number) FROM guess_clips g WHERE g.channel_id = c.id), 0)) AS n FROM channels c WHERE c.group_id = @group)
  WHERE n > 0
  ON CONFLICT(channel_id, user_id) DO UPDATE SET seq = MAX(seq, excluded.seq), at = excluded.at WHERE excluded.seq > seq`);
live.exec('BEGIN IMMEDIATE');
try {
  for (const p of missing) {
    insert.run(server.id, p.id, p.at ?? Date.now());
    for (const role of autoRoles) give.run(role, server.id, p.id);
    markRead.run({ group: server.id, me: p.id, at: Date.now() });
  }
  live.exec('COMMIT');
} catch (error) {
  live.exec('ROLLBACK');
  fail(`Nothing written: ${error.message}`);
}
console.log(`\nPut ${missing.length} back in ${server.name}. Start the site again (systemctl start destinova@live).`);

function fail(message) {
  console.error(message);
  process.exit(1);
}
