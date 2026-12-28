// Unread messages in a server that might be for someone: naming them, pinging them through a role, @everyone or @here,
// or replying to one of theirs. Every open app asks for its servers every 15 seconds, and each look at a server asks
// again, so what was found is kept and only brought up to date: messages sent since are read, and the few that changed
// (edited, deleted, their author's account gone) are looked at again. Going through all someone hasn't read each time
// cost more the longer they stayed away.
//
// TEMP triggers say what changed, whichever part of the server changed it. Only the messages' numbers are kept, never
// their words.

const MOST = 500; // at most this many in a server count, the newest; with that many nothing is kept
const CHANGES = 1000; // how many changes are remembered: whoever asks after more starts over
const made = new WeakMap(); // one per connection: a second one would take the first one's changes

export function createMentions({ db, people = 5000, messages = 100_000 }) {
  if (made.has(db)) return made.get(db);
  // [from] drives the scan from each channel and its read mark (or from single messages): otherwise ORDER BY seq can
  // make SQLite walk history across unrelated servers. The words are the partial index's in db.mjs; edits are in it
  // because role pings outlast them. Checked exactly below (`named`): LIKE also finds longer names.
  const read = 'COALESCE((SELECT seq FROM channel_reads cr WHERE cr.channel_id = c.id AND cr.user_id = @me), 0)';
  const query = (from, after) => db.prepare(`SELECT m.seq, m.channel_id, m.text, CASE WHEN m.no_reply_ping = 0 THEN r.user_id END AS reply_user,
      EXISTS (SELECT 1 FROM message_pings p WHERE p.message_id = m.id AND p.user_id = @me) AS role_ping
    FROM ${from} LEFT JOIN messages r ON r.id = m.reply_to
    WHERE c.group_id = @group AND m.user_id != @me AND m.deleted = 0
      AND (instr(m.text, '@') > 0 OR m.reply_to IS NOT NULL OR m.edited_at IS NOT NULL)
      AND m.seq > ${after}
      AND ((r.user_id = @me AND m.no_reply_ping = 0) OR m.text LIKE '%@' || @name || '%' OR role_ping)
      AND NOT EXISTS (SELECT 1 FROM blocks b WHERE b.user_id = @me AND b.blocked_id = m.user_id)
      AND NOT EXISTS (SELECT 1 FROM hidden_messages h WHERE h.user_id = @me AND h.message_id = m.id)
    ORDER BY m.seq DESC LIMIT ${MOST}`);
  const byChannel = 'channels c CROSS JOIN messages m INDEXED BY messages_by_mention ON m.channel_id = c.id';
  const q = {
    all: query(byChannel, read),
    newer: query(byChannel, `MAX(@after, ${read})`),
    these: query('json_each(@seqs) j CROSS JOIN messages m ON m.seq = j.value CROSS JOIN channels c ON c.id = m.channel_id', read),
    newest: db.prepare('SELECT MAX(seq) AS seq FROM messages'),
    readMarks: db.prepare(`SELECT c.id, r.seq FROM channels c JOIN channel_reads r ON r.channel_id = c.id AND r.user_id = ?
      WHERE c.group_id = ?`),
    message: db.prepare(`SELECT m.id, m.text, c.name AS channel, u.username FROM messages m JOIN channels c ON c.id = m.channel_id
      JOIN users u ON u.id = m.user_id WHERE m.seq = ?`),
    version: db.prepare('PRAGMA data_version'),
  };

  // What changed, in order: a message's number, or the id of someone for whom all is read again (their blocks changed, a
  // read mark went back). A change that is undone (a transaction rolled back) is only looked at for nothing.
  const changes = [];
  let first = 0; // the number of changes[0]
  let newestKept = 0; // no answer kept is about messages after this one, so changes to those needn't be told
  db.function('mentions_changed', { deterministic: false }, what => {
    if (what === null || (typeof what === 'number' && what > newestKept)) return null;
    if (changes.push(what) > 2 * CHANGES) first += changes.splice(0, CHANGES).length;
    return null;
  });
  const tell = (name, change, what) => db.exec(`CREATE TEMP TRIGGER IF NOT EXISTS mentions_${name} AFTER ${change}
    BEGIN SELECT mentions_changed(${what}); END`);
  tell('edited', 'UPDATE OF user_id, text, reply_to, edited_at, deleted, no_reply_ping ON main.messages', 'OLD.seq');
  // Answers to messages that got another author (a deleted account's) aren't for the old one anymore.
  tell('reassigned', 'UPDATE OF user_id ON main.messages', 'OLD.user_id');
  tell('deleted', 'DELETE ON main.messages', 'OLD.seq');
  tell('pinged', 'INSERT ON main.message_pings', '(SELECT seq FROM main.messages WHERE id = NEW.message_id)');
  tell('unpinged', 'DELETE ON main.message_pings', '(SELECT seq FROM main.messages WHERE id = OLD.message_id)');
  // Deleted by someone for themselves only.
  tell('hidden', 'INSERT ON main.hidden_messages', '(SELECT seq FROM main.messages WHERE id = NEW.message_id)');
  tell('unhidden', 'DELETE ON main.hidden_messages', '(SELECT seq FROM main.messages WHERE id = OLD.message_id)');
  tell('blocked', 'INSERT ON main.blocks', 'NEW.user_id');
  tell('unblocked', 'DELETE ON main.blocks', 'OLD.user_id');
  tell('unread', 'UPDATE OF seq ON main.channel_reads WHEN NEW.seq < OLD.seq', 'NEW.user_id');
  tell('forgotten', 'DELETE ON main.channel_reads', 'OLD.user_id');

  // Someone in a server → { username, at (the number of the next change to look at), upTo (the newest message looked
  // at), rows }, the longest unused first.
  const kept = new Map();
  let keptRows = 0;
  let version = null;
  function forget(key) {
    keptRows -= kept.get(key)?.rows.length ?? 0;
    kept.delete(key);
  }
  function keep(key, entry) {
    forget(key);
    kept.set(key, entry);
    keptRows += entry.rows.length;
    newestKept = Math.max(newestKept, entry.upTo);
    while (kept.size > people || keptRows > messages) forget(kept.keys().next().value);
  }

  /// The messages for [userId] (called [username]; `named`: whether some words @name them) in a server that they
  /// haven't read, newest first: { seq, channelId, reply: to one of theirs, tagged: by name or through a role }.
  /// Also in channels they can't see.
  function of(userId, groupId, username, named) {
    const who = { me: userId, group: groupId, name: username };
    const short = rows => rows.map(row => ({ seq: row.seq, channelId: row.channel_id,
      reply: row.reply_user === userId, tagged: named.test(row.text) || row.role_ping === 1 }));
    // What isn't final yet is never kept (Node before 22.16 can't tell).
    if (db.isTransaction !== false) return short(q.all.all(who));
    // The triggers only see this connection: after a write by another one (the other server of a live update) all is
    // read again. Asked before reading, so a write in between is noticed the next time.
    const current = q.version.get().data_version;
    if (current !== version) {
      kept.clear();
      keptRows = 0;
      version = current;
    }
    const key = `${userId} ${groupId}`;
    const upTo = q.newest.get().seq ?? 0;
    const at = first + changes.length;
    const entry = kept.get(key);
    let rows;
    const since = entry && entry.username === username && entry.at >= first ? changes.slice(entry.at - first) : null;
    if (since && !since.includes(userId)) {
      rows = entry.rows;
      const again = new Set(since.filter(seq => typeof seq === 'number' && seq <= entry.upTo));
      if (again.size) {
        rows = [...rows.filter(row => !again.has(row.seq)), ...short(q.these.all({ ...who, seqs: JSON.stringify([...again]) }))]
          .sort((a, b) => b.seq - a.seq);
      }
      if (upTo > entry.upTo) rows = [...short(q.newer.all({ ...who, after: entry.upTo })), ...rows];
      if (rows.length) {
        const marks = new Map(q.readMarks.all(userId, groupId).map(row => [row.id, row.seq]));
        rows = rows.filter(row => row.seq > (marks.get(row.channelId) ?? 0));
      }
    } else {
      rows = short(q.all.all(who));
    }
    if (rows.length >= MOST) {
      forget(key);
      return rows.slice(0, MOST);
    }
    keep(key, { username, at, upTo, rows });
    return rows;
  }

  /// One of them as it is now: { id, text, channel (its name), username (who sent it) }.
  const message = seq => q.message.get(seq);

  const mentions = { of, message, size: () => ({ people: kept.size, messages: keptRows }) };
  made.set(db, mentions);
  return mentions;
}
