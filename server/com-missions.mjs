// Each milestone pays once. Levels are independent of rank and server chat XP.
const goals = {
  games: [1, 10, 50, 150],
  wins: [1, 5, 25, 75],
  streak: [2, 3, 5, 8],
  best: [5, 10, 20, 30],
  kills: [10, 100, 500, 2000],
  assists: [3, 20, 75, 300],
  damage: [1000, 10000, 50000, 200000],
  elo: [1050, 1150, 1300],
  maps: [2, 5, 10],
  modes: [1, 2, 3],
};
// Never raise a price that is out: someone may have reached it and not claimed yet.
const rewards = [
  ['com-tide', 200], ['com-dune', 400], ['com-ascent', 600], ['com-temple', 900], ['com-neon', 1200],
  ['com-storm', 1600], ['com-frost', 2000], ['com-orbit', 2500], ['com-eclipse', 3000], ['com-glass', 3500],
];
// Apps from before the divisions only have these. Any other id shows as a plain card there.
const firstRewards = new Set(['com-tide', 'com-ascent', 'com-neon', 'com-frost', 'com-eclipse']);

// The Elo divisions, lowest first: a rank's title, the Elo it starts at and
// the card for reaching it. Everyone starts at 1000, so the two below have none.
// Each rank above it is a longer climb than the last, up to Elite at 1800. Legend is a place, not an Elo:
// the `top` 100 of a queue's leaderboard (both the owner, Dec 22, 2026). It takes Elite's Elo too, or everyone
// would be a Legend while a queue has fewer than 100 ranked players.
export const divisions = [
  { title: 'Recruit', elo: 0 },
  { title: 'Scout', elo: 800 },
  { title: 'Striker', elo: 1000, card: 'com-striker' },
  { title: 'Vanguard', elo: 1225, card: 'com-vanguard' },
  { title: 'Ace', elo: 1500, card: 'com-ace' },
  { title: 'Elite', elo: 1800, card: 'com-elite' },
  { title: 'Legend', elo: 1800, top: 100, card: 'com-legend' },
];
export const legend = divisions.at(-1);
/** [place]: theirs on that queue's leaderboard. It only matters from Legend's Elo on. */
export const divisionOf = (rating, place = Infinity) =>
  divisions.findLast(d => rating >= d.elo && place <= (d.top ?? Infinity)) ?? divisions[0];
const divisionCards = divisions.filter(d => d.card);
const xpPerTier = 100;
const batchSize = 512;
/** A card that stands for an Elo division: only ever earned in rated games. */
export const isDivisionCard = id => divisionCards.some(d => d.card === id);
export const isComCard = id => isDivisionCard(id) || rewards.some(([key]) => key === id);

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
    // Reverting an earlier game can lower this one's Elo afterwards.
    if (r.legend?.[1] && r.rating >= legend.elo) values.legend = true;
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

// The best rank after a rated game counts, so a later loss keeps its card within reach.
const attained = (values, division) => division.top ? values.legend === true : values.elo >= division.elo;

function track(values, prizes) {
  // Keep the thresholds and XP out of the checkpoint. They are cheap to
  // recompute and changing a goal must not change previously earned styles.
  const missions = Object.entries(goals).map(([id, targets]) => {
    const value = values[id];
    return { id, value, targets, completed: targets.filter(n => n <= value).length };
  });
  const xp = missions.reduce((sum, m) => sum + m.completed * xpPerTier, 0);
  return { missions, xp, xpPerTier, level: prizes.filter(([, cost]) => xp >= cost).length };
}

export function createMissions({ db, q, fail, now, profileShape, comCard, setLook, lookOf }) {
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
  // [full]: the app knows the second set of cards and the divisions.
  function read(id, body, full = true) {
    const values = advance(id);
    if (!values) return null;
    const prizes = full ? rewards : rewards.filter(([key]) => firstRewards.has(key));
    const data = track(values, prizes);
    const claims = new Set(owned.all(id).map(row => row.item));
    if (body !== undefined) {
      const key = body?.reward;
      const division = divisionCards.find(d => d.card === key);
      const reward = rewards.find(([card]) => card === key);
      if (!division && !reward) fail(400, 'Unknown card style.');
      const reached = division ? attained(values, division) : data.xp >= reward[1];
      if (body.action === 'claim') {
        if (!reached && !claims.has(key)) fail(409, 'Card style locked.');
        claim.run(id, key, now(), id + '/' + key);
        claims.add(key);
      } else if (body.action === 'equip') {
        if (!claims.has(key)) fail(403, 'Claim this style first.');
        // With a separate COM card the profile's own card stays as it is.
        if (lookOf.get(id)) setLook.run(id, key, null);
        else q.setCardStyle.run(key, null, id);
        data.profile = profileShape(id);
        data.comCard = comCard(id);
      } else fail(400, 'Unknown card action.');
    }
    const current = (lookOf.get(id) ?? style.get(id)).card_style;
    const state = id => ({ id, claimed: claims.has(id), equipped: current === id });
    return { ...data, rewards: prizes.map(([id, xp], i) => ({ ...state(id), xp, level: i + 1 })),
      ...(full && { peak: values.elo,
        divisions: divisions.map(d => ({ ...(d.card && state(d.card)), title: d.title, elo: d.elo, top: d.top,
          reached: attained(values, d) })) }) };
  }
  return { read, record };
}
