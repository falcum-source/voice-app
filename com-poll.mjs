import { inviteLifetime, partyLease } from './com-party.mjs';

// Share aggregate counts, deadlines and failed searches across lobby polls.
// Never cache a player's response or access check. TEMP keeps invalidations
// transactional, including membership cascades outside the COM routes.
export function createComPoll({ db, queueLease, searchLimit, gameLifetime, lobbyLifetime }) {
  db.exec(`
    CREATE TEMP TABLE IF NOT EXISTS com_poll (
      slot TEXT PRIMARY KEY, deadline INTEGER, value TEXT
    ) WITHOUT ROWID;
    CREATE TEMP TABLE IF NOT EXISTS com_former (
      user_id TEXT PRIMARY KEY
    ) WITHOUT ROWID;
    DELETE FROM com_poll;
  `);
  const lobby = "WHERE slot IN ('sweep','counts','1','2','5','fill1','fill2','fill5')";
  function invalidate(table, change, condition = '', slots = lobby) {
    const name = table + '_' + change.split(' ')[0];
    db.exec(`CREATE TEMP TRIGGER IF NOT EXISTS ${name}_poll AFTER ${change} ON main.${table}
      ${condition} BEGIN DELETE FROM com_poll ${slots}; END`);
  }
  for (const change of ['INSERT', 'DELETE', 'UPDATE']) {
    // A normal heartbeat can only postpone cleanup. It doesn't change
    // the number, order, size or rating of the available tickets.
    invalidate('com_players', change, change === 'UPDATE' ? `WHEN
      NEW.seen<OLD.seen OR NEW.match_id IS NOT OLD.match_id OR NEW.size!=OLD.size
      OR NEW.leader!=OLD.leader OR NEW.started!=OLD.started OR NEW.party_size!=OLD.party_size
      OR NEW.user_id!=OLD.user_id OR NEW.group_id!=OLD.group_id` : '');
    // An ordinary Elo update doesn't change who has a rating. A new
    // rating may also belong to a former player receiving a refund.
    const roster = change === 'UPDATE' ? " OR (slot='former' AND NEW.user_id!=OLD.user_id)" : " OR slot='former'";
    invalidate('com_ratings', change, '', "WHERE slot IN ('1','2','5','fill1','fill2','fill5','bands')" + roster);
    invalidate('com_history', change, '', "WHERE slot='games'");
    const membership = change === 'UPDATE' ? 'UPDATE OF group_id,user_id' : change;
    const groups = change === 'UPDATE' ? 'OLD.group_id,NEW.group_id' : change === 'DELETE' ? 'OLD.group_id' : 'NEW.group_id';
    invalidate('members', membership, '', `WHERE slot IN ('former','bands')
      AND (SELECT group_id FROM com_setup) IN (${groups})`);
    invalidate('com_matches', change === 'UPDATE' ? 'UPDATE OF created,size,group_id,lobby' : change);
    invalidate('com_ready', change);
  }
  const sweep = "WHERE slot='sweep'";
  invalidate('com_invites', 'INSERT', '', sweep);
  invalidate('com_invites', 'UPDATE OF sent', '', sweep);
  invalidate('com_party', 'INSERT', '', sweep);
  invalidate('com_party', 'UPDATE OF seen', 'WHEN NEW.seen<OLD.seen', sweep);
  invalidate('com_hosts', 'INSERT', '', sweep);
  invalidate('com_hosts', 'UPDATE OF started', 'WHEN NEW.started IS NULL AND OLD.started IS NOT NULL', sweep);

  const version = db.prepare('PRAGMA data_version');
  const clear = db.prepare('DELETE FROM com_poll');
  const get = db.prepare('SELECT deadline,value FROM com_poll WHERE slot=?');
  const save = db.prepare('INSERT OR REPLACE INTO com_poll VALUES (?,?,?)');
  // Ratings survive departure. For aggregate rank counts, identify the
  // exceptions once instead of looking up every opponent on every profile.
  const reset = db.prepare('DELETE FROM com_former');
  const former = db.prepare(`INSERT INTO com_former SELECT user_id FROM (SELECT DISTINCT user_id FROM com_ratings) r
    WHERE NOT EXISTS (SELECT 1 FROM members m WHERE m.group_id=? AND m.user_id=r.user_id)`);
  let lastVersion = version.get().data_version;
  // TEMP triggers see this connection only. A commit by a second process
  // (e.g. during a rolling update) must also discard every cached answer.
  function sync() {
    const next = version.get().data_version;
    if (next !== lastVersion) {
      clear.run();
      lastVersion = next;
    }
  }

  const earliest = db.prepare(`SELECT min(due) deadline FROM (
    SELECT max(seen)+${queueLease} due FROM com_players WHERE match_id IS NULL GROUP BY leader
    UNION ALL SELECT min(started)+${searchLimit} FROM com_players WHERE match_id IS NULL
    UNION ALL SELECT min(sent)+${inviteLifetime} FROM com_invites
    UNION ALL SELECT max(seen)+${partyLease} FROM com_party GROUP BY leader
    UNION ALL SELECT min(deadline) FROM com_ready WHERE chosen IS NULL
    UNION ALL SELECT min(created)+${gameLifetime} FROM com_matches
    UNION ALL SELECT min(m.created)+${lobbyLifetime} FROM com_matches m JOIN com_hosts h ON h.match_id=m.id
      WHERE h.started IS NULL AND m.lobby IS NULL
  )`);
  return {
    due(at) {
      sync();
      return !(get.get('sweep')?.deadline > at);
    },
    swept(at) {
      save.run('sweep', Math.min(earliest.get().deadline ?? Infinity, at + 30_000), null);
    },
    prepareRanks(group) {
      sync();
      if (get.get('former')?.value === group) return;
      reset.run();
      former.run(group);
      save.run('former', null, group);
    },
    aggregate(slot, read, from = null) {
      sync();
      const cached = get.get(slot);
      if (cached?.deadline === from) return JSON.parse(cached.value);
      const result = read();
      save.run(slot, from, JSON.stringify(result));
      return result;
    },
    // Good until the queue changes or a search widens, whichever comes first.
    fill(size, at, read) {
      sync();
      const cached = get.get('fill' + size);
      if (cached?.deadline > at) return JSON.parse(cached.value);
      const { until, value } = read();
      save.run('fill' + size, until, JSON.stringify(value));
      return value;
    },
    searched: (size, at) => get.get(String(size))?.deadline > at,
    noMatch: (size, until) => save.run(String(size), until, null),
  };
}
