// Setting or correcting the result of a game that's over: one that ended without a result (a team left, the room
// failed), one that was cancelled here but played anyway, or one with a wrong result. COM admins do it from the staff
// log, which keeps every game's teams and Elo.
import { createHash } from 'node:crypto';
import { performanceElo } from './com-host.mjs';

/** The Elo a win is worth, going by how much higher the winners' average is. */
export const winValue = difference => Math.max(1, Math.round(32 / (1 + 10 ** (difference / 400))));

/** The extra Elo a win gives in someone's first ten rated games in a mode, going by how many they [played]: 30 in the
 * first, 3 less after every game, won or lost, and nothing from the eleventh on (the owner wants 30 to 40 at most,
 * Dec 22, 2026). Whoever played before the boost existed has ten too, from then on (com_boost_start). A fixed amount,
 * not a multiple of the win: at most 165 altogether, less than the climb to Vanguard, whoever they beat. */
export const eloBoost = played => Math.max(0, 30 - 3 * played);

/** How much of a result's worth someone gets on top of a win, or back from a defeat, when others of their team were gone
 * in a 5v5: half of it with one player fewer all game, less when it was for part of the game, and never more than
 * three quarters. [players] is how many fewer they were on average (com-host.mjs, shorthanded). */
export const shortShare = players => Math.min(75, Math.round(50 * players)) / 100;

/** What the game itself changes everyone's Elo by, in the order of [people]: [value] for a win, with their `boost`
 * if they have one, as much off for a defeat, and double for the team that [left]. Someone in a party with a higher Elo
 * than theirs had to play above their own, so theirs counts instead of their team's average: more for a win, less off
 * for a defeat, never the other way. Whoever played on in a team that was players `short` (shortShare) gets that part of
 * it more for a win and loses that part less for a defeat, but always something. Never anyone in a party: one of them
 * could leave on purpose for the others (the owner, Dec 22, 2026). A `leaver`, who left a 5v5 by themselves for good,
 * gets nothing for a win and loses double for a defeat, in a party or not. */
export function eloChanges(people, { winner, value, left = false }) {
  return people.map(p => {
    const win = p.team === winner;
    if (p.leaver || (left && !win)) return win ? 0 : -2 * value;
    const change = win ? value : -value, extra = win ? p.boost ?? 0 : 0;
    if (!p.party && p.short) {
      const bonus = Math.round(value * p.short);
      return win ? change + bonus + extra : Math.min(-1, change + bonus);
    }
    if (!p.party || !people.some(o => o.party === p.party && o.rating > p.rating)) return change + extra;
    const rivals = people.filter(o => o.team !== p.team);
    const above = rivals.reduce((sum, o) => sum + o.rating, 0) / rivals.length - p.rating;
    return Math.max(change, win ? winValue(-above) : -winValue(above)) + extra;
  });
}
/** With how well they played. A defeat always costs something, also one that costs a party's lower player little. */
export const withPerformance = (change, performance = 0) =>
  change < 0 ? Math.min(-1, change + performance) : change + performance;

const most = { kills: 999, deaths: 999, assists: 999, damage: 999_999 };
const statsOf = p => Object.fromEntries(Object.keys(most).map(key => [key, p?.[key] ?? null]));

export function createComResults({ db, fail, ranks, gameId, person, log, settled, forgive }) {
  const ended = db.prepare("SELECT at FROM com_log WHERE match_id=? AND kind IN ('ended','cancelled') ORDER BY id LIMIT 1");
  const latest = db.prepare("SELECT id,size,details FROM com_log WHERE match_id=? AND kind IN ('ended','cancelled','result') ORDER BY id DESC LIMIT 1");
  const history = db.prepare('SELECT user_id,ended,summary FROM com_history WHERE match_id=?');
  const store = db.prepare(`INSERT INTO com_history VALUES (?,?,?,?)
    ON CONFLICT(user_id,match_id) DO UPDATE SET summary=excluded.summary`);
  const rate = db.prepare(`INSERT INTO com_ratings VALUES (?1,?2,?3,max(0,?4),max(0,?5)) ON CONFLICT(user_id,size) DO UPDATE SET
    rating=excluded.rating, wins=max(0,wins+?4), losses=max(0,losses+?5)`);
  // As when a game is reverted (com-admin.mjs): the Elo after every later game in that queue follows, so their chart
  // and best Elo are right, and reverting this one takes back exactly what it gave.
  const own = 'SELECT ended,rowid FROM com_history WHERE user_id=?1 AND match_id=?2';
  const queue = "user_id=?1 AND match_id!='legacy' AND json_extract(summary,'$.size')=?3 AND json_type(summary,'$.rating')='integer'";
  const shift = db.prepare(`UPDATE com_history SET summary=json_set(summary,'$.rating',
    max(0,json_extract(summary,'$.rating')+CAST(?4 AS INTEGER))) WHERE ${queue} AND (ended,rowid)>(${own})`);
  const previous = db.prepare(`SELECT json_extract(summary,'$.rating') rating FROM com_history
    WHERE ${queue} AND match_id!=?2 AND ended<=?4 ORDER BY ended DESC,rowid DESC LIMIT 1`);
  const invalid = () => fail(400, 'Choose a valid COM action.');

  // The game as it stands: its latest correction, else how it ended.
  function find(matchId) {
    const row = typeof matchId === 'string' ? latest.get(matchId) : null;
    if (!row) fail(409, 'That game’s result can’t be changed.');
    return { ...JSON.parse(row.details), size: row.size, version: row.id };
  }
  // The score as [Coalition, The Breach]. The host's own order is only known with `firstTeam`.
  const sides = ({ scores, firstTeam }) => scores?.length !== 2 ? [] : firstTeam === 'B' ? scores.toReversed() : scores;

  function read(matchId) {
    const game = find(matchId);
    const outcomes = history.all(matchId).map(r => JSON.parse(r.summary).outcome);
    return { id: matchId, size: game.size, map: game.map, mode: game.mode, winner: game.winner ?? null,
      left: Boolean(game.left), scores: sides(game),
      // Whether there's anything to void, and whether that was done already (com-admin.mjs).
      rated: outcomes.some(o => o === 'win' || o === 'loss'), voided: outcomes.includes('reverted'),
      players: game.players.map(p => ({ id: null, username: null, ...person(p.id), team: p.team, ...statsOf(p) })) };
  }
  /// Whether the log still knows the game, so its result can be set.
  const known = matchId => Boolean(latest.get(matchId));
  const playedIn = (matchId, id) => find(matchId).players.some(p => p.id === id);

  function count(value, max) {
    if (value == null) return null;
    if (!Number.isInteger(value) || value < 0 || value > max) invalid();
    return value;
  }

  // Without [confirm]: what it would change. Everyone's Elo moves by the difference with what the game gave them
  // before, so a second correction never counts twice, and games played since keep what they gave.
  function correct(group, actor, { matchId, winner, left, scores, players, note, confirm }) {
    const game = find(matchId);
    if (!['A', 'B'].includes(winner) || typeof left !== 'boolean' || !Array.isArray(scores) || ![0, 2].includes(scores.length)
      || !Array.isArray(players) || players.length > 2 * game.size || (note != null && (typeof note !== 'string' || note.length > 200))) invalid();
    const score = scores.map(n => count(n, 99) ?? invalid());
    const typed = new Map(players.map(p => {
      if (typeof p?.id !== 'string' || !game.players.some(x => x.id === p.id)) invalid();
      return [p.id, Object.fromEntries(Object.entries(most).map(([key, max]) => [key, count(p[key], max)]))];
    }));
    const given = new Map(history.all(matchId).map(r => [r.user_id, { ...JSON.parse(r.summary), ended: r.ended }]));
    // Their Elo going into the game decides what it's worth, not what they have by now.
    const people = game.players.map(p => ({ ...person(p.id), team: p.team, had: given.get(p.id),
      party: p.party, boost: p.boost, short: p.short, leaver: p.leaver, start: p.rating - (p.delta ?? 0), delta: p.delta ?? 0, ...(typed.get(p.id) ?? statsOf(p)) }));
    const team = side => people.filter(p => p.team === side);
    const sum = side => side.reduce((n, p) => n + p.start, 0);
    const won = team(winner), lost = people.filter(p => p.team !== winner);
    const value = winValue((sum(won) * lost.length - sum(lost) * won.length) / (won.length * lost.length) || 0);
    // As in a game that ends by itself: how well someone played counts, except when a team walked out.
    const order = people.toSorted((a, b) => (gameId(a.id) ?? 0) - (gameId(b.id) ?? 0));
    const performance = left ? null : performanceElo(new Map(order.map((p, i) => [i, p])), value);

    const base = eloChanges(people.map(p => ({ ...p, rating: p.start })), { winner, value, left });

    const changes = [];
    for (const [index, p] of people.entries()) {
      // Whoever never showed up keeps that penalty.
      if (p.had?.outcome === 'missed') continue;
      const win = p.team === winner;
      const elo = p.leaver ? base[index] : withPerformance(base[index], performance?.get(order.indexOf(p)));
      p.delta = Math.max(0, p.start + elo) - p.start;
      if (!p.id) continue; // A deleted account.
      const rated = ['win', 'loss'].includes(p.had?.outcome);
      const before = ranks(p.id).find(r => r.size === game.size).rating;
      const without = Math.max(0, before - (rated ? p.had.delta : 0));
      const after = Math.max(0, without + elo);
      p.delta = after - without;
      changes.push({ id: p.id, username: p.username, team: p.team, before, after,
        wins: Number(win) - Number(p.had?.outcome === 'win'), losses: Number(!win) - Number(p.had?.outcome === 'loss') });
    }
    const version = createHash('sha256').update(JSON.stringify([group.id, actor, matchId, game.version, winner, left, score,
      people.map(p => [p.id, statsOf(p)]), note, changes])).digest('hex');
    if (confirm == null) return { version, changes };
    if (confirm !== version) fail(409, 'Review the updated COM action.');

    // One moment for everyone in it: a recap finds the other players by it.
    const at = given.values().next().value?.ended ?? ended.get(matchId).at;
    const same = JSON.stringify(score) === JSON.stringify(sides(game));
    const about = { map: game.map, mode: game.mode, scores: score, rounds: (same ? game.rounds : null) ?? undefined,
      firstTeam: score.length ? 'A' : undefined };
    for (const p of people) p.rating = Math.max(0, p.start + p.delta);
    for (const c of changes) {
      const p = people.find(p => p.id === c.id);
      const win = p.team === winner, had = p.had;
      rate.run(p.id, game.size, c.after, c.wins, c.losses);
      const start = Number.isInteger(had?.rating) ? had.rating - had.delta : previous.get(p.id, matchId, game.size, at)?.rating ?? p.start;
      const gave = p.delta - (['win', 'loss'].includes(had?.outcome) ? had.delta : 0);
      // The leaderboard of back then is gone, so whether it left them a Legend stays as it was. Only a better result
      // no longer costs them the rank, and a worse one no longer gives it.
      const [was, then] = had?.legend ?? [];
      const legend = had?.legend && [was, gave > 0 ? was || then : gave < 0 ? was && then : then];
      store.run(p.id, matchId, at, JSON.stringify({ size: game.size, ...about, outcome: win ? 'win' : 'loss',
        rating: Math.max(0, start + p.delta), delta: p.delta, legend, team: p.team, ...(left && { left: true }), ...(p.leaver && { leaver: true }), ...statsOf(p) }));
      if (gave) shift.run(p.id, matchId, game.size, gave);
      settled(p.id, matchId);
      // They didn't walk out after all: neither the timeout for it nor its strike stays.
      if (had?.outcome === 'loss' && had.left && !p.leaver && (win || !left)) forgive(p.id, matchId);
    }
    log('result', { match: matchId, size: game.size, actor, note: note?.trim() || undefined, ...about, winner,
      ...(left && { left: winner === 'A' ? 'B' : 'A' }),
      players: people.map(p => ({ id: p.id ?? null, team: p.team, party: p.party, boost: p.boost, short: p.short, leaver: p.leaver, rating: p.rating, delta: p.delta, ...statsOf(p) })) });
    return { applied: true };
  }
  return { read, known, playedIn, correct };
}
