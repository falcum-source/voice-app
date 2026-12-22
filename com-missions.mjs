// Milestones: each pays once, when the player claims it. Levels are independent of rank and server chat XP.
// One game shouldn't move a level: the first goals of the running totals sit around ten
// to twenty games, then they spread out (the owner, Dec 22, 2026: one win gave level 4).
const goals = {
  games: [10, 50, 100, 200],
  wins: [10, 30, 60, 100],
  streak: [3, 5, 6, 8],
  best: [20, 25, 28, 30],
  kills: [250, 1000, 2000, 3500],
  assists: [50, 150, 300, 500],
  damage: [30000, 100000, 200000, 350000],
  elo: [1100, 1200, 1300],
  modes: [2, 3],
};
// Three of these a day, the same for everyone.
const dailies = [
  { id: 'games', goal: 3, xp: 20 }, { id: 'wins', goal: 2, xp: 25 }, { id: 'kills', goal: 40, xp: 20 },
  { id: 'assists', goal: 8, xp: 20 }, { id: 'damage', goal: 5000, xp: 20 }, { id: 'best', goal: 18, xp: 25 },
];
const dayLength = 86_400_000; // days change at midnight UTC
const trios = dailies.flatMap((a, i) => dailies.slice(i + 1).flatMap((b, j) => dailies.slice(i + j + 2).map(c => [a, b, c])));
/** The missions of a day (days since 1970). All 20 sets come by before one repeats. */
export const dailyMissions = day => trios[day * 7 % trios.length];
// Raising a price or a goal locks cards someone reached but didn't claim yet: only when the owner
// asks for it. Claimed cards always stay. With the milestones alone the last levels are out of
// reach: they take a few months of daily missions too.
const rewards = [
  ['com-tide', 200], ['com-dune', 500], ['com-ascent', 900], ['com-temple', 1400], ['com-neon', 2000],
  ['com-storm', 2700], ['com-frost', 3500], ['com-orbit', 4400], ['com-eclipse', 5400], ['com-glass', 6500],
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

// Auto-host writes the stat fields even if an individual counter is null.
// Pre-auto-host captain votes have no game stats and cannot award XP.
const counts = game => ['win','loss'].includes(game.outcome) && Object.hasOwn(game, 'kills');

// Save the running streak as well as the record. A win in the next batch
// can extend it, and the modes won are a distinct set.
function progress(saved, rows, store) {
  const previous = saved && JSON.parse(saved.totals);
  const values = previous?.values ?? Object.fromEntries(Object.keys(goals).map(key => [key, 0]));
  const modes = new Set(previous?.modes);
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
    if (!counts(r)) continue;
    values.games++;
    if (r.outcome === 'win') {
      values.wins++;
      modes.add(r.size);
      values.streak = Math.max(values.streak, ++streak);
    } else streak = 0;
    values.best = Math.max(values.best, r.kills ?? 0);
    values.elo = Math.max(values.elo, r.rating ?? 0);
    // Reverting an earlier game can lower this one's Elo afterwards.
    if (r.legend?.[1] && r.rating >= legend.elo) values.legend = true;
    values.kills += r.kills ?? 0;
    values.assists += r.assists ?? 0;
    values.damage += r.damage ?? 0;
  }
  values.modes = modes.size;
  if (rows.length) {
    const next = rows[batchSize];
    if (through != null && (!more || (Array.isArray(next) ? next[0] : next.ended) !== through)) ties = 0;
    store(through, ties, JSON.stringify({ values, streak, modes:[...modes] }));
  }
  return more ? null : values;
}

// The best rank after a rated game counts, so a later loss keeps its card within reach.
const attained = (values, division) => division.top ? values.legend === true : values.elo >= division.elo;

export function createMissions({ db, q, fail, now, profileShape, comCard, setLook, lookOf, xpBoost = () => 1 }) {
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
    CREATE TABLE IF NOT EXISTS com_mission_claims (
      user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      mission TEXT NOT NULL, tiers INTEGER NOT NULL, PRIMARY KEY (user_id, mission)
    ) WITHOUT ROWID;
    -- The goal and XP as they were, so changing the list never changes XP already claimed.
    CREATE TABLE IF NOT EXISTS com_daily_claims (
      user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      day INTEGER NOT NULL, mission TEXT NOT NULL, goal INTEGER NOT NULL, xp INTEGER NOT NULL,
      recheck INTEGER NOT NULL DEFAULT 0, PRIMARY KEY (user_id, day, mission)
    ) WITHOUT ROWID;
    -- What a milestone claimed during a boost (com-boost.mjs) paid on top of its usual XP.
    CREATE TABLE IF NOT EXISTS com_mission_bonus (
      user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      mission TEXT NOT NULL, tier INTEGER NOT NULL, xp INTEGER NOT NULL, PRIMARY KEY (user_id, mission, tier)
    ) WITHOUT ROWID;
    -- A reverted game takes back what that day only had because of it.
    CREATE TRIGGER IF NOT EXISTS com_daily_update AFTER UPDATE ON com_history BEGIN
      UPDATE com_daily_claims SET recheck=1 WHERE user_id=OLD.user_id AND day=OLD.ended/${dayLength};
    END;
    CREATE TRIGGER IF NOT EXISTS com_daily_delete AFTER DELETE ON com_history BEGIN
      UPDATE com_daily_claims SET recheck=1 WHERE user_id=OLD.user_id AND day=OLD.ended/${dayLength};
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

  const claimedTiers = db.prepare('SELECT mission,tiers FROM com_mission_claims WHERE user_id=?');
  const claimTiers = db.prepare(`INSERT INTO com_mission_claims VALUES (?,?,?)
    ON CONFLICT(user_id,mission) DO UPDATE SET tiers=max(tiers,excluded.tiers)`);
  const bonuses = db.prepare('SELECT mission,tier,xp FROM com_mission_bonus WHERE user_id=?');
  const addBonus = db.prepare('INSERT OR IGNORE INTO com_mission_bonus VALUES (?,?,?,?)');
  // Pays the milestones up to [reached], from [had] on: each at what it's worth right now, for good.
  function pay(id, mission, had, reached) {
    claimTiers.run(id, mission, reached);
    const extra = xpPerTier * (xpBoost() - 1);
    if (extra) for (let tier = had + 1; tier <= reached; tier++) addBonus.run(id, mission, tier, extra);
  }
  const played = db.prepare(`SELECT summary FROM com_history WHERE user_id=? AND match_id!='legacy' AND ended>=? AND ended<?`);
  const claimDaily = db.prepare('INSERT OR IGNORE INTO com_daily_claims(user_id,day,mission,goal,xp) VALUES (?,?,?,?,?)');
  const dailyDone = db.prepare('SELECT mission,xp FROM com_daily_claims WHERE user_id=? AND day=?');
  const dailyXp = db.prepare('SELECT coalesce(sum(xp),0) xp FROM com_daily_claims WHERE user_id=?');
  const unsure = db.prepare('SELECT day,mission,goal FROM com_daily_claims WHERE user_id=? AND recheck=1');
  const settle = db.prepare('UPDATE com_daily_claims SET recheck=0 WHERE user_id=?');
  const takeBack = db.prepare('DELETE FROM com_daily_claims WHERE user_id=? AND day=? AND mission=?');
  function dayTotals(id, day) {
    const t = { games: 0, wins: 0, kills: 0, assists: 0, damage: 0, best: 0 };
    for (const { summary } of played.all(id, day * dayLength, (day + 1) * dayLength)) {
      const r = JSON.parse(summary);
      if (!counts(r)) continue;
      t.games++;
      if (r.outcome === 'win') t.wins++;
      t.kills += r.kills ?? 0;
      t.assists += r.assists ?? 0;
      t.damage += r.damage ?? 0;
      t.best = Math.max(t.best, r.kills ?? 0);
    }
    return t;
  }
  function recheck(id) {
    const rows = unsure.all(id);
    if (!rows.length) return;
    const totals = new Map();
    for (const { day, mission, goal } of rows) {
      if (!totals.has(day)) totals.set(day, dayTotals(id, day));
      if (totals.get(day)[mission] < goal) takeBack.run(id, day, mission);
    }
    settle.run(id);
  }
  // Today's missions, and what's finished but not claimed yet from the day before: a match can end just before midnight.
  function daily(id, today) {
    return [today, today - 1].flatMap(day => {
      const totals = dayTotals(id, day), done = new Map(dailyDone.all(id, day).map(row => [row.mission, row.xp]));
      return dailyMissions(day).map(({ id: mission, goal, xp }) => ({ id: mission, day, value: totals[mission], targets: [goal],
        completed: Number(totals[mission] >= goal), claimed: Number(done.has(mission)), xp: done.get(mission) ?? xp * xpBoost() }))
        .filter(m => day === today || m.completed > m.claimed);
    });
  }
  function claimXp(id, body, values, today) {
    if (body.day === undefined) {
      if (!Object.hasOwn(goals, body.mission)) fail(400, 'Unknown mission.');
      const reached = goals[body.mission].filter(n => n <= values[body.mission]).length;
      if (!reached) fail(409, 'Mission not finished yet.');
      pay(id, body.mission, claimedTiers.all(id).find(row => row.mission === body.mission)?.tiers ?? 0, reached);
      return;
    }
    const mission = [today, today - 1].includes(body.day) && dailyMissions(body.day).find(m => m.id === body.mission);
    if (!mission) fail(400, 'Unknown mission.');
    if (dayTotals(id, body.day)[mission.id] < mission.goal) fail(409, 'Mission not finished yet.');
    claimDaily.run(id, body.day, mission.id, mission.goal, mission.xp * xpBoost());
  }

  // [version]: 2 knows the second set of cards and the divisions, 3 claims its XP and has the daily missions.
  // For the apps before 3 the milestones still pay by themselves, or they'd never get past level 0.
  function read(id, body, version = 3) {
    const values = advance(id);
    if (!values) return null;
    const full = version >= 2, today = Math.floor(now() / dayLength);
    const prizes = full ? rewards : rewards.filter(([key]) => firstRewards.has(key));
    recheck(id);
    if (body?.action === 'xp') claimXp(id, body, values, today);
    const tiers = new Map(claimedTiers.all(id).map(row => [row.mission, row.tiers]));
    const missions = Object.entries(goals).map(([key, targets]) => {
      const value = values[key], completed = targets.filter(n => n <= value).length;
      if (version < 3 && completed > (tiers.get(key) ?? 0)) {
        pay(id, key, tiers.get(key) ?? 0, completed);
        tiers.set(key, completed);
      }
      // A reverted game can leave more claimed than reached: that XP is gone until it's reached again.
      return { id: key, value, targets, completed, claimed: Math.min(completed, tiers.get(key) ?? 0), xp: xpPerTier * xpBoost() };
    });
    const claimed = new Map(missions.map(m => [m.id, m.claimed]));
    const bonus = bonuses.all(id).reduce((sum, b) => sum + (b.tier <= claimed.get(b.mission) ? b.xp : 0), 0);
    const xp = missions.reduce((sum, m) => sum + m.claimed * xpPerTier, dailyXp.get(id).xp + bonus);
    const data = { missions, xp, xpPerTier, level: prizes.filter(([, cost]) => xp >= cost).length,
      ...(version >= 3 && { daily: daily(id, today), nextDaily: Math.ceil(((today + 1) * dayLength - now()) / 1000) }) };
    const claims = new Set(owned.all(id).map(row => row.item));
    if (body !== undefined && body?.action !== 'xp') {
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
