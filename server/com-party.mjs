// Invitations stay inside COM's matchmaking channel. Only accepted players
// can be queued by a leader. Leaving or losing a party member cancels the search.
export function createParties({ db, now, fail, player, canInvite }) {
  db.exec(`
    CREATE TABLE IF NOT EXISTS com_party (
      group_id TEXT NOT NULL, leader TEXT NOT NULL, user_id TEXT PRIMARY KEY, seen INTEGER NOT NULL,
      FOREIGN KEY (group_id, leader) REFERENCES members(group_id, user_id) ON DELETE CASCADE,
      FOREIGN KEY (group_id, user_id) REFERENCES members(group_id, user_id) ON DELETE CASCADE
    );
    CREATE INDEX IF NOT EXISTS com_party_leader ON com_party(leader);
    CREATE TABLE IF NOT EXISTS com_invites (
      group_id TEXT NOT NULL, sender TEXT NOT NULL, recipient TEXT NOT NULL, sent INTEGER NOT NULL,
      PRIMARY KEY(sender, recipient),
      FOREIGN KEY (group_id, sender) REFERENCES members(group_id, user_id) ON DELETE CASCADE,
      FOREIGN KEY (group_id, recipient) REFERENCES members(group_id, user_id) ON DELETE CASCADE
    );
  `);
  const membership = db.prepare('SELECT leader FROM com_party WHERE user_id=?');
  const members = db.prepare(`SELECT u.id, u.username FROM com_party p JOIN users u ON u.id=p.user_id
    WHERE p.leader=? ORDER BY p.user_id=p.leader DESC, p.rowid`);
  const inbox = db.prepare('SELECT u.id, u.username, i.sent FROM com_invites i JOIN users u ON u.id=i.sender WHERE recipient=? ORDER BY sent DESC');
  const pending = db.prepare('SELECT u.id, u.username FROM com_invites i JOIN users u ON u.id=i.recipient WHERE sender=?');
  const clear = db.prepare('DELETE FROM com_invites WHERE recipient=? OR sender=?');
  const remove = db.prepare('DELETE FROM com_invites WHERE sender=? AND recipient=?');
  const disband = db.prepare('DELETE FROM com_party WHERE leader=?');
  const drop = db.prepare('DELETE FROM com_party WHERE user_id=?');
  const add = db.prepare('INSERT INTO com_party VALUES (?, ?, ?, ?)');
  const pulse = db.prepare('UPDATE com_party SET seen=? WHERE user_id=?');
  const expired = db.prepare('DELETE FROM com_invites WHERE sent<=?');
  const stale = db.prepare(`DELETE FROM com_party WHERE leader IN (SELECT leader FROM com_party WHERE seen<=?
    AND user_id NOT IN (SELECT user_id FROM com_players WHERE match_id IS NOT NULL))`);
  const blocked = db.prepare(`SELECT 1 FROM blocks WHERE (user_id=? AND blocked_id=?) OR (blocked_id=? AND user_id=?)`);
  const leader = id => membership.get(id)?.leader ?? id;

  function act(group, id, action, other) {
    if (player.get(id)) fail(409, 'Leave the queue or finish the match before changing parties.');
    const lead = leader(id);
    if (action === 'depart') {
      if (lead === id || members.all(lead).length <= 2) disband.run(lead);
      else drop.run(id);
      clear.run(id, id);
      return;
    }
    if (!other || typeof other !== 'string' || id === other) fail(400, 'Choose another player.');
    if (action === 'decline') return void remove.run(other, id);
    if (action === 'revoke') return void remove.run(id, other);
    const [from, to] = action === 'invite' ? [id, other] : [other, id];
    if (leader(from) !== from || membership.get(to) || player.get(other) || blocked.get(from, to, from, to) ||
        !canInvite(group.id, other)) fail(409, 'That player isn’t available for a party.');
    const count = members.all(from).length || 1;
    if (count >= 5) fail(409, 'A party holds up to five players.');
    if (action === 'invite') {
      if (count + pending.all(id).length >= 5) fail(409, 'Cancel a pending invitation first.');
      db.prepare('INSERT OR IGNORE INTO com_invites VALUES (?,?,?,?)').run(group.id, from, to, now());
      return;
    }
    if (!remove.run(from, to).changes) fail(409, 'That invitation has expired.');
    clear.run(to, to);
    if (count === 1) {
      db.prepare('DELETE FROM com_invites WHERE recipient=?').run(from);
      add.run(group.id, from, from, now());
    }
    add.run(group.id, from, to, now());
  }
  return {
    act, leader, members: id => members.all(id),
    status: id => ({ party: members.all(leader(id)), pending: pending.all(id), invites: inbox.all(id).map(invite =>
      ({ ...invite, remainingMs: Math.max(0, invite.sent + 120_000 - now()) })) }),
    clear: id => clear.run(id, id),
    pulse: id => pulse.run(now(), id),
    clean() {
      expired.run(now() - 120_000);
      stale.run(now() - 60_000);
    },
  };
}
