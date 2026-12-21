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
export const isComCard = id => rewards.some(([key]) => key === id);

// Replay only when opening Missions or validating a claim. This includes older
// games outside the profile's page and excludes voids and admin reversals.
function progress(rows) {
  const values = Object.fromEntries(Object.keys(goals).map(key => [key, 0]));
  const maps = new Set(), modes = new Set();
  let streak = 0;
  for (const { summary } of rows) {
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
    values.elo = Math.max(values.elo, r.rating);
    for (const key of ['kills','assists','damage']) values[key] += r[key] ?? 0;
  }
  values.maps = maps.size;
  values.modes = modes.size;
  const missions = Object.entries(goals).map(([id, targets]) => {
    const value = values[id];
    return { id, value, targets, completed: targets.filter(n => n <= value).length };
  });
  const xp = missions.reduce((sum, m) => sum + m.completed * xpPerTier, 0);
  return { missions, xp, xpPerTier, level: rewards.filter(([, cost]) => xp >= cost).length };
}

export function createMissions({ db, q, fail, now, profileShape }) {
  // The standard permanent style entitlement works with settings, saved looks
  // and the shop. The existing unique (source, ref) index makes retries safe.
  const games = db.prepare(`SELECT summary FROM com_history WHERE user_id=? AND match_id!='legacy'
    ORDER BY ended, rowid`);
  const owned = db.prepare("SELECT item FROM shop_items WHERE user_id=? AND kind='style' AND source='com-mission'");
  const claim = db.prepare(`INSERT OR IGNORE INTO shop_items(user_id,kind,item,source,created_at,ref)
    VALUES (?,'style',?,'com-mission',?,?)`);
  return (id, body) => {
    const data = progress(games.iterate(id));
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
    const current = q.profileOf.get(id).card_style;
    return { ...data, rewards: rewards.map(([id, xp], i) => ({
      id, xp, level: i + 1, claimed: claims.has(id), equipped: current === id,
    })) };
  };
}
