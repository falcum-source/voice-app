// Each milestone pays once. Levels are independent of rank and server chat XP.
const goals = {
  games: [1, 10, 50],
  wins: [1, 5, 25],
  streak: [2, 3, 5],
  best: [5, 10, 20],
  kills: [10, 100, 500],
  assists: [3, 20, 75],
  damage: [1000, 10000, 50000],
  elo: [1050, 1150, 1300],
  maps: [2, 5, 10],
  modes: [1, 2, 3],
};
const rewards = [
  ['com-tide', 200], ['com-ascent', 600], ['com-neon', 1200], ['com-frost', 2000], ['com-eclipse', 3000],
];
const xpPerTier = 100;
const batchSize = 512;
export const isComCard = id => rewards.some(([key]) => key === id);

// Save the running streak as well as the record. A win in the next batch
// can extend it, and winning modes and played maps are distinct sets.
function progress(saved, rows, store) {
  const previous = saved && JSON.parse(saved.totals);
  const values = previous?.values ?? Object.fromEntries(Object.keys(goals).map(key => [key, 0]));
  const maps = new Set(previous?.maps), modes = new Set(previous?.modes);
  let streak = previous?.streak ?? 0;
  const more = rows.length > batchSize;
  let through = saved?.through, ties = saved?.ties ?? 0;
  for (let i = 0; i < Math.min(rows.length, batchSize); i++) {
    const row = rows[i];
    const [ended, summary] = Array.isArray(row) ? row : [row.ended, row.summary];
    // Keep rowid order within a timestamp, without persisting a rowid
    // across VACUUM. Only a split timestamp needs an offset next time.
    ties = ended === through ? ties + 1 : 1;
    through = ended;
    const r = JSON.parse(summary);
    if (!['win','loss'].includes(r.outcome)) continue;
    // Auto-host writes the stat fields even if an individual counter is null.
    // Pre-auto-host captain votes have no game stats and cannot award XP.
    if (!Object.hasOwn(r, 'kills')) continue;
    values.games++;
    if (r.outcome === 'win') {
      values.wins++;
      modes.add(r.size);
      values.streak = Math.max(values.streak, ++streak);
    } else streak = 0;
    if (r.map) maps.add(r.map);
    values.best = Math.max(values.best, r.kills ?? 0);
    values.elo = Math.max(values.elo, r.rating ?? 0);
    values.kills += r.kills ?? 0;
    values.assists += r.assists ?? 0;
    values.damage += r.damage ?? 0;
  }
  values.maps = maps.size;
  values.modes = modes.size;
  if (rows.length) {
    const next = rows[batchSize];
    if (through != null && (!more || (Array.isArray(next) ? next[0] : next.ended) !== through)) ties = 0;
    store(through, ties, JSON.stringify({ values, streak, maps:[...maps], modes:[...modes] }));
  }
  return more ? null : values;
}

function track(values) {
  // Keep the thresholds and XP out of the checkpoint. They are cheap to
  // recompute and changing a goal must not change previously earned styles.
  const missions = Object.entries(goals).map(([id, targets]) => {
    const value = values[id];
    return { id, value, targets, completed: targets.filter(n => n <= value).length };
  });
  const xp = missions.reduce((sum, m) => sum + m.completed * xpPerTier, 0);
  return { missions, xp, xpPerTier, level: rewards.filter(([, cost]) => xp >= cost).length };
}

export function createMissions({ db, q, fail, now, profileShape }) {
  // Append-only in normal play. Rebuild only the affected players after a
  // reversal, backfill, replacement or deletion, even across a server restart.
  // SQLite rolls these invalidations back with the history change.
  db.exec(`
    CREATE TABLE IF NOT EXISTS com_mission_progress (
      user_id TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
      through INTEGER, ties INTEGER NOT NULL, totals TEXT NOT NULL
    );
    CREATE TRIGGER IF NOT EXISTS com_mission_insert BEFORE INSERT ON com_history BEGIN
      DELETE FROM com_mission_progress WHERE user_id=NEW.user_id AND
        (NEW.ended IS NULL OR NEW.ended<=through OR EXISTS (
          SELECT 1 FROM com_history WHERE user_id=NEW.user_id AND match_id=NEW.match_id));
    END;
    CREATE TRIGGER IF NOT EXISTS com_mission_update AFTER UPDATE ON com_history BEGIN
      DELETE FROM com_mission_progress WHERE user_id IN (OLD.user_id, NEW.user_id);
    END;
    CREATE TRIGGER IF NOT EXISTS com_mission_delete AFTER DELETE ON com_history BEGIN
      DELETE FROM com_mission_progress WHERE user_id=OLD.user_id;
    END;
  `);
  const checkpoint = db.prepare('SELECT through,ties,totals FROM com_mission_progress WHERE user_id=?');
  const store = db.prepare(`INSERT INTO com_mission_progress VALUES (?,?,?,?)
    ON CONFLICT(user_id) DO UPDATE SET through=excluded.through,ties=excluded.ties,totals=excluded.totals`);
  function history(filter) {
    const stmt = db.prepare(`SELECT ended,summary FROM com_history WHERE user_id=? AND match_id!='legacy'
      ${filter} ORDER BY ended,rowid LIMIT ? OFFSET ?`);
    stmt.setReturnArrays?.(true);
    return stmt;
  }
  const first = history(''), newer = history('AND ended>?'), resume = history('AND ended>=?');
  function advance(id, single = false) {
    const saved = checkpoint.get(id);
    const limit = single ? 2 : batchSize + 1;
    const rows = saved?.through == null ? first.all(id, limit, saved?.ties ?? 0)
      : (saved.ties ? resume : newer).all(id, saved.through, limit, saved.ties);
    if (single && rows.length !== 1) return;
    return progress(saved, rows, (through, ties, totals) => store.run(id, through, ties, totals));
  }
  const save = db.prepare('INSERT INTO com_history VALUES (?,?,?,?)');
  function record(id, match, ended, summary) {
    save.run(id, match, ended, JSON.stringify(summary));
    // Keep new players caught up from game one, in the same transaction.
    // Never replay an existing backlog while other players wait for results.
    advance(id, true);
  }
  // The standard permanent style entitlement works with settings, saved looks
  // and the shop. The existing unique (source, ref) index makes retries safe.
  const style = db.prepare('SELECT card_style FROM users WHERE id=?');
  const owned = db.prepare("SELECT item FROM shop_items WHERE user_id=? AND kind='style' AND source='com-mission'");
  const claim = db.prepare(`INSERT OR IGNORE INTO shop_items(user_id,kind,item,source,created_at,ref)
    VALUES (?,'style',?,'com-mission',?,?)`);
  function read(id, body) {
    const values = advance(id);
    if (!values) return null;
    const data = track(values);
    const claims = new Set(owned.all(id).map(row => row.item));
    if (body !== undefined) {
      const reward = rewards.find(([key]) => key === body?.reward);
      if (!reward) fail(400, 'Unknown card style.');
      const [key, cost] = reward;
      if (body.action === 'claim') {
        if (data.xp < cost && !claims.has(key)) fail(409, 'Card style locked.');
        claim.run(id, key, now(), id + '/' + key);
        claims.add(key);
      } else if (body.action === 'equip') {
        if (!claims.has(key)) fail(403, 'Claim this style first.');
        q.setCardStyle.run(key, null, id);
        data.profile = profileShape(id);
      } else fail(400, 'Unknown card action.');
    }
    const current = style.get(id).card_style;
    return { ...data, rewards: rewards.map(([id, xp], i) => ({
      id, xp, level: i + 1, claimed: claims.has(id), equipped: current === id,
    })) };
  }
  return { read, record };
}
