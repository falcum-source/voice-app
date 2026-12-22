import { randomUUID } from 'node:crypto';

// Invitations stay inside COM's matchmaking channel. Only accepted players
// can be queued by a leader. A member leaving cancels the search; one whose app goes quiet doesn't.
export const inviteLifetime = 120_000;
// Apps only report in while COM is open on screen, so being away is normal: people
// play Critical Ops on the same phone. A party only ends by itself once nobody in
// it has been seen for this long.
export const partyLease = 12 * 3600_000;
// Seen this recently: there to accept a match.
const presence = 60_000;

// Each party's voice room is named after its chat, so it follows the party through leadership changes too.
export const partyRoom = chatId => 'com-party-' + chatId;

export function createParties({ db, now, fail, player, canInvite, addRoom, dropRoom }) {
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
    CREATE INDEX IF NOT EXISTS com_inbox ON com_invites(recipient,sent DESC);
    CREATE TABLE IF NOT EXISTS com_invite_receipts (
      sender TEXT NOT NULL, recipient TEXT NOT NULL, sent INTEGER NOT NULL, seen INTEGER NOT NULL,
      PRIMARY KEY(sender,recipient),
      FOREIGN KEY(sender,recipient) REFERENCES com_invites(sender,recipient) ON DELETE CASCADE
    );
  `);
  if (!db.prepare('PRAGMA table_info(com_party)').all().some(c => c.name === 'chat_id')) {
    db.exec('ALTER TABLE com_party ADD COLUMN chat_id TEXT');
  }
  // The channel follows the party through leadership changes. Also clean it
  // up on expiry and foreign-key cascades, not just explicit departures.
  db.exec(`
    CREATE INDEX IF NOT EXISTS com_party_chat ON com_party(chat_id);
    CREATE TRIGGER IF NOT EXISTS com_party_drop_chat AFTER DELETE ON com_party
    WHEN NOT EXISTS (SELECT 1 FROM com_party WHERE chat_id=OLD.chat_id)
    BEGIN
      DELETE FROM channels WHERE id=OLD.chat_id AND kind='com-chat-party';
    END;
  `);
  const createChat = db.prepare(`INSERT INTO channels(id,group_id,name,created_at,kind,view_roles)
    VALUES (?,?,'party',?,'com-chat-party','')`);
  function newChat(groupId) {
    const id = randomUUID();
    createChat.run(id, groupId, now());
    return id;
  }
  const assignChat = db.prepare('UPDATE com_party SET chat_id=? WHERE leader=?');
  for (const p of db.prepare('SELECT DISTINCT group_id,leader FROM com_party WHERE chat_id IS NULL').all()) {
    assignChat.run(newChat(p.group_id), p.leader);
  }
  // Parties also end through expiry and foreign-key cascades, so rooms are matched to the parties there are.
  const roomless = db.prepare(`SELECT DISTINCT group_id,chat_id FROM com_party p
    WHERE NOT EXISTS (SELECT 1 FROM rooms WHERE id='com-party-'||p.chat_id)`);
  const abandoned = db.prepare(`SELECT id FROM rooms WHERE group_id=? AND id LIKE 'com-party-%'
    AND NOT EXISTS (SELECT 1 FROM com_party WHERE chat_id=substr(rooms.id,11))`);
  const membership = db.prepare('SELECT leader,chat_id,seen FROM com_party WHERE user_id=?');
  const members = db.prepare(`SELECT u.id, u.username FROM com_party p JOIN users u ON u.id=p.user_id
    WHERE p.leader=? ORDER BY p.user_id=p.leader DESC, p.rowid`);
  const inbox = db.prepare(`SELECT u.id,u.username,i.sent,r.sent IS NOT NULL AS shown,coalesce(r.seen,0) AS seen
    FROM com_invites i JOIN users u ON u.id=i.sender
    LEFT JOIN com_invite_receipts r ON i.sender=r.sender AND i.recipient=r.recipient AND i.sent=r.sent
    WHERE i.recipient=? ORDER BY i.sent DESC`);
  // Showing the ten-second toast is separate from opening Notifications. A
  // stale request cannot clear a later invitation from the same sender.
  const receipt = db.prepare(`INSERT INTO com_invite_receipts
    SELECT sender,recipient,sent,? FROM com_invites WHERE recipient=? AND sender=? AND sent=?
    ON CONFLICT(sender,recipient) DO UPDATE SET seen=max(seen,excluded.seen)`);
  function acknowledge(id, invites, read) {
    if (!Array.isArray(invites) || invites.length>100) fail(400, 'Choose a valid COM action.');
    for (const invite of invites) {
      if (typeof invite?.id !== 'string' || !Number.isSafeInteger(invite.sent)) fail(400, 'Choose a valid COM action.');
      receipt.run(Number(read), id, invite.id, invite.sent);
    }
  }
  const pending = db.prepare('SELECT u.id, u.username FROM com_invites i JOIN users u ON u.id=i.recipient WHERE sender=? ORDER BY i.sent,i.rowid');
  const clear = db.prepare('DELETE FROM com_invites WHERE recipient=? OR sender=?');
  const remove = db.prepare('DELETE FROM com_invites WHERE sender=? AND recipient=?');
  const disband = db.prepare('DELETE FROM com_party WHERE leader=?');
  const drop = db.prepare('DELETE FROM com_party WHERE user_id=?');
  const add = db.prepare('INSERT INTO com_party(group_id,leader,user_id,seen,chat_id) VALUES (?, ?, ?, ?, ?)');
  const pulse = db.prepare('UPDATE com_party SET seen=? WHERE user_id=?');
  const expired = db.prepare('DELETE FROM com_invites WHERE sent<=?');
  const stale = db.prepare(`DELETE FROM com_party WHERE leader IN (
    SELECT leader FROM com_party GROUP BY leader HAVING max(seen)<=?)`);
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
    if (action === 'kick' || action === 'transfer') {
      if (lead !== id) fail(403, 'Only the party leader can do that.');
      if (membership.get(other)?.leader !== id || player.get(other)) fail(409, 'That player isn’t available for a party.');
      if (action === 'kick') {
        if (members.all(id).length === 2) disband.run(id);
        else drop.run(other);
      } else {
        // Invitations identify the sender. They must not be accepted as a
        // new party under the old leader after the handoff.
        clear.run(id, id);
        db.prepare('UPDATE com_party SET leader=? WHERE leader=?').run(other, id);
      }
      return;
    }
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
    // The leader can still have a party of one: their last member left the server.
    const party = membership.get(from), chatId = party?.chat_id ?? newChat(group.id);
    if (!party) {
      db.prepare('DELETE FROM com_invites WHERE recipient=?').run(from);
      add.run(group.id, from, from, now(), chatId);
    }
    add.run(group.id, from, to, now(), chatId);
  }
  return {
    chatId: id => membership.get(id)?.chat_id,
    roomId(id) {
      const chatId = membership.get(id)?.chat_id;
      return chatId && partyRoom(chatId);
    },
    /** Gives every party its voice room. Returns the rooms of parties that ended, already deleted: close their calls. */
    syncRooms(groupId) {
      for (const p of roomless.all()) addRoom(partyRoom(p.chat_id), p.group_id);
      const ended = abandoned.all(groupId).map(r => r.id);
      for (const id of ended) dropRoom(id);
      return ended;
    },
    act, leader, acknowledge, members: id => members.all(id),
    status(id) {
      const lead = leader(id), at = now();
      return { party: members.all(lead), pending: pending.all(lead), invites: inbox.all(id).map(invite =>
        ({ ...invite, remainingMs: Math.max(0, invite.sent + inviteLifetime - at) })) };
    },
    clear: id => clear.run(id, id),
    pulse: id => pulse.run(now(), id),
    away: id => membership.get(id)?.seen <= now() - presence,
    clean() {
      expired.run(now() - inviteLifetime);
      stale.run(now() - partyLease);
    },
  };
}
