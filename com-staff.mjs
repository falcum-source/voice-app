// COM's staff log: which games were found, played, closed or cancelled, and what staff did about them.
// Rows hold account ids, never names, so a deleted account also disappears from old entries.
// Match chat stays private to its players until a staff member openly joins: the chat says so and it's logged.
const keepFor = 90 * 86400_000;
const topics = {
  game: ['found', 'opened', 'started', 'ended', 'cancelled', 'result'],
  staff: ['watch', 'unwatch', 'close', 'result', 'pause', 'resume', 'boost', 'endBoost', 'timeout', 'lift', 'elo', 'ban', 'revert', 'grant', 'staff', 'revoke', 'reportClosed'],
  player: ['report', 'account', 'missed'],
};
const list = kinds => kinds.map(kind => `'${kind}'`).join(',');

export function createComStaff({ db, now }) {
  const isNew = !db.prepare("SELECT 1 FROM sqlite_master WHERE type='table' AND name='com_log'").get();
  db.exec(`
    CREATE TABLE IF NOT EXISTS com_log (
      id INTEGER PRIMARY KEY AUTOINCREMENT, at INTEGER NOT NULL, kind TEXT NOT NULL, match_id TEXT, size INTEGER,
      actor TEXT REFERENCES users(id) ON DELETE SET NULL, target TEXT REFERENCES users(id) ON DELETE CASCADE,
      details TEXT NOT NULL
    );
    CREATE INDEX IF NOT EXISTS com_log_at ON com_log(at);
    CREATE INDEX IF NOT EXISTS com_log_match ON com_log(match_id);
    CREATE INDEX IF NOT EXISTS com_log_actor ON com_log(actor);
    CREATE INDEX IF NOT EXISTS com_log_target ON com_log(target);
    CREATE TABLE IF NOT EXISTS com_log_people (
      user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      log_id INTEGER NOT NULL REFERENCES com_log(id) ON DELETE CASCADE, PRIMARY KEY(user_id, log_id)
    ) WITHOUT ROWID;
    CREATE INDEX IF NOT EXISTS com_log_people_row ON com_log_people(log_id);
    CREATE TABLE IF NOT EXISTS com_watchers (
      match_id TEXT NOT NULL REFERENCES com_matches(id) ON DELETE CASCADE,
      user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE, PRIMARY KEY(match_id, user_id)
    );
  `);
  const insert = db.prepare('INSERT INTO com_log(at,kind,match_id,size,actor,target,details) VALUES (?,?,?,?,?,?,?)');
  const involve = db.prepare('INSERT OR IGNORE INTO com_log_people VALUES (?,?)');
  const known = db.prepare('SELECT u.id, u.username, a.name AS gameName FROM users u LEFT JOIN com_accounts a ON a.user_id=u.id WHERE u.id=?');

  function write(kind, { match = null, size = null, actor = null, target = null, at = now(), people = [], ...details } = {}) {
    const row = insert.run(at, kind, match, size, actor, target, JSON.stringify(details)).lastInsertRowid;
    for (const id of new Set([...people, ...(details.players ?? []).map(p => p.id), actor, target])) if (id) involve.run(id, row);
  }
  // What a COM admin did to a member (com-admin.mjs), without the names it keeps for its own review.
  function action(kind, actor, target, reason, details, at = now()) {
    const { games = [], changes = [], minutes, offence, size, rating, role } = details;
    write(kind, { actor, target, at, reason, minutes, offence, size, rating, role, games: games.length,
      match: games.length === 1 ? games[0] : null, people: changes.map(c => c.id),
      changes: changes.map(({ id, size, before, after }) => ({ id, size, before, after })) });
  }
  // The log starts with the admin actions from before it existed, once.
  if (isNew) for (const a of db.prepare(`SELECT * FROM com_actions WHERE at>? AND actor IN (SELECT id FROM users)
      AND target IN (SELECT id FROM users) ORDER BY at,rowid`).all(now() - keepFor)) {
    const details = JSON.parse(a.details);
    details.changes = details.changes?.filter(c => known.get(c.id));
    action(a.action, a.actor, a.target, a.reason, details, a.at);
  }

  // Someone never sees that they were reported, or by whom, as in #tickets.
  const page = db.prepare(`SELECT * FROM com_log l WHERE id<@before
    AND (@topic='all' OR (@topic='game' AND kind IN (${list(topics.game)})) OR (@topic='staff' AND kind IN (${list(topics.staff)}))
      OR (@topic='player' AND kind IN (${list(topics.player)})))
    AND NOT (kind IN ('report','reportClosed') AND target=@viewer)
    AND (@match IS NULL OR match_id=@match)
    AND (@search IS NULL OR match_id LIKE @prefix ESCAPE '\\' OR id IN (SELECT p.log_id FROM com_log_people p JOIN users u ON u.id=p.user_id
      LEFT JOIN com_accounts a ON a.user_id=u.id WHERE u.username LIKE @search ESCAPE '\\' OR a.name LIKE @search ESCAPE '\\'))
    ORDER BY id DESC LIMIT 51`);
  // A game someone took back (com-admin.mjs): its result in the log no longer counts.
  const voided = db.prepare("SELECT 1 FROM com_history WHERE match_id=? AND json_extract(summary,'$.outcome')='reverted'");
  function read(viewer, { before, topic, search, match }) {
    const like = search && search.replace(/[\\%_]/g, '\\$&');
    const rows = page.all({ before: before ?? Number.MAX_SAFE_INTEGER, topic: topic ?? 'all', viewer, match: match ?? null,
      search: like ? `%${like}%` : null, prefix: like ? `${like}%` : null });
    const names = new Map();
    const person = id => {
      if (!id) return null;
      if (!names.has(id)) names.set(id, known.get(id) ?? null);
      return names.get(id);
    };
    const named = people => people?.map(p => ({ ...p, ...(person(p.id) ?? { id: null, username: null }) }));
    return { more: rows.length > 50, events: rows.slice(0, 50).map(r => {
      const { players, changes, waiting, ...details } = JSON.parse(r.details);
      return { ...details, id: r.id, at: r.at, kind: r.kind, matchId: r.match_id, size: r.size,
        actor: person(r.actor), target: person(r.target), ...(players && { players: named(players) }),
        ...(details.winner && r.match_id && voided.get(r.match_id) && { voided: true }),
        ...(changes && { changes: named(changes.slice(0, 20)) }),
        ...(waiting && { waiting: waiting.map(person).filter(Boolean) }) };
    }) };
  }
  const recent = db.prepare(`SELECT kind, count(*) n FROM com_log WHERE at>? AND kind IN ('found','ended','cancelled') GROUP BY kind`);
  function day() {
    const rows = recent.all(now() - 86400_000);
    const n = kind => rows.find(r => r.kind === kind)?.n ?? 0;
    return { found: n('found'), ended: n('ended'), cancelled: n('cancelled') };
  }

  const watch = db.prepare('INSERT OR IGNORE INTO com_watchers VALUES (?,?)');
  const unwatch = db.prepare('DELETE FROM com_watchers WHERE match_id=? AND user_id=?');
  const watching = db.prepare('SELECT 1 FROM com_watchers WHERE match_id=? AND user_id=?');
  const watchers = db.prepare('SELECT u.id, u.username FROM com_watchers w JOIN users u ON u.id=w.user_id WHERE w.match_id=? ORDER BY w.rowid');
  const watched = db.prepare('SELECT m.* FROM com_watchers w JOIN com_matches m ON m.id=w.match_id WHERE w.user_id=?');
  const prune = db.prepare('DELETE FROM com_log WHERE at<=?');
  return {
    write, action, read, day,
    person: id => known.get(id ?? null),
    watch: (match, id) => watch.run(match, id).changes > 0,
    unwatch: (match, id) => unwatch.run(match, id).changes > 0,
    watching: (match, id) => Boolean(watching.get(match, id)),
    watchers: match => watchers.all(match),
    watched: id => watched.all(id),
    prune: () => prune.run(now() - keepFor),
  };
}
