// One game API worker per test server, independent of how many clients are polling.
// No API token, room password or raw player history is returned outside the match.
import { randomInt } from 'node:crypto';
import { hostSettings } from './com-ready.mjs';
import { copsName } from './cops.mjs';

const validId = n => Number.isSafeInteger(n) && n > 0;
const count = n => Number.isSafeInteger(n) && n >= 0 ? n : null;
const tallyOf = row => ({ kills: count(row.kills), deaths: count(row.deaths),
  assists: count(row.assists), damage: count(row.damage_dealt) });
// The host can return zero- or one-based team numbers.
const firstSide = sides => sides.get(sides.has(0) && sides.has(1) ? 0 : sides.has(1) && sides.has(2) ? 1 : null);

// A whole team gone from the room this long has walked out. Until then a crash
// or a lost connection can still be repaired by joining again.
export const walkoutGrace = 120_000;

// Game team numbers can be assigned either way. Map them by the actual game IDs,
// never from a captain's claim, display name, score order or the starting faction.
export function readResult(result, players) {
  const actual = result?.players;
  if (!Array.isArray(actual) || actual.length !== players.length || !result.ended_at) return null;
  const sides = new Map(), stats = new Map();
  for (const p of players) {
    const row = actual.find(r => r?.user_id === p.game_id);
    if (!row || !Number.isInteger(row.team) || stats.has(p.game_id)) return null;
    if (sides.has(row.team) && sides.get(row.team) !== p.team) return null;
    sides.set(row.team, p.team);
    stats.set(p.game_id, tallyOf(row));
  }
  const winner = sides.get(result.winning_team);
  if (!winner || sides.size !== 2 || new Set(sides.values()).size !== 2) return null;
  const scores = Array.isArray(result.scores) && result.scores.length === 2 ? result.scores.map(count) : [];
  // Preserve its raw score order for history and identify the first side for the recap.
  return { winner, stats, rounds: count(result.rounds_played), scores: scores.includes(null) ? [] : scores, firstTeam: firstSide(sides) };
}

// Being removed by the game or a room owner isn't leaving.
const wasRemoved = row => ['Kicked', 'Banned', 'PingLimit'].includes(row?.leave_reason);

// Going by a finished match, whose list keeps the players who left it: the team that was
// gone at the end ('A' or 'B'), 'both', or null while each side still had someone.
export function teamGone(result, players) {
  const rows = new Map((Array.isArray(result?.players) ? result.players : []).map(r => [r?.user_id, r]));
  const left = team => players.filter(p => p.team === team).every(p => rows.get(p.game_id)?.left_match === true);
  const a = left('A'), b = left('B');
  if (!a && !b) return null;
  const removed = players.some(p => (p.team === 'A' ? a : b) && wasRemoved(rows.get(p.game_id)));
  return removed ? null : a && b ? 'both' : a ? 'A' : 'B';
}

// Only verified host stats count. Compare within this match so the length
// of the game doesn't reward farming. Never turn a win into a loss or
// give out more points than we take away through the adjustment.
export function performanceElo(stats, base) {
  const players = [...stats.values()];
  if (!players.length || players.some(p => p.kills == null || p.deaths == null)) return null;
  const limit = Math.min(4, base - 1);
  const changes = [...stats.keys()].map(id => ({ id, raw: 0 }));
  let weight = 0;
  for (const [field, points] of [['damage', 35], ['kills', 30], ['assists', 15], ['deaths', -20]]) {
    const values = players.map(p => p[field]);
    if (values.some(n => n == null)) continue;
    const mean = values.reduce((a,b) => a+b, 0) / values.length;
    if (!mean) continue;
    const scale = Math.max(mean, Math.max(...values) - mean);
    weight += Math.abs(points);
    changes.forEach((c, i) => { c.raw += points * (values[i] - mean) / scale; });
  }
  // Round the whole lobby together. Use the same tie-break regardless of
  // which order the host lists players in.
  let remainder = 0;
  for (const c of changes) {
    c.raw = weight ? c.raw * limit / weight : 0;
    c.value = Math.floor(c.raw);
    remainder -= c.value;
    c.fraction = c.raw - c.value;
  }
  changes.sort((a,b) => b.fraction - a.fraction || a.id - b.id);
  return new Map(changes.map((c,i) => [c.id, c.value + Number(i < remainder)]));
}

// How long everyone has to be in the room together before the game counts, and how long someone who was in it can be
// gone when the time to join runs out without being a no-show.
const togetherFor = 30_000, dropGrace = 60_000;

// Critical Ops accounts under a month old can't play. Apps match these words and show their own.
export const accountTooNew = 'Critical Ops accounts have to be at least a month old to play COM.';

export function createHosts({ db, cops, now, fail, transaction, complete, canClose, onStart = () => {} }) {
  const api = cops.hosting;
  db.exec(`
    CREATE TABLE IF NOT EXISTS com_accounts (
      user_id TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
      game_id INTEGER NOT NULL, name TEXT NOT NULL
    );
    CREATE INDEX IF NOT EXISTS com_game_account ON com_accounts(game_id);
    -- Whether that account was under a month old when last asked. Goes with it when another name is entered.
    CREATE TABLE IF NOT EXISTS com_account_ages (
      user_id TEXT PRIMARY KEY REFERENCES com_accounts(user_id) ON DELETE CASCADE,
      checked INTEGER NOT NULL, young INTEGER NOT NULL
    );
    CREATE TABLE IF NOT EXISTS com_hosts (
      match_id TEXT PRIMARY KEY REFERENCES com_matches(id) ON DELETE CASCADE,
      host_id INTEGER UNIQUE, requested INTEGER, started INTEGER, last_poll INTEGER, scores TEXT
    );
    CREATE TABLE IF NOT EXISTS com_attendance (
      match_id TEXT PRIMARY KEY REFERENCES com_matches(id) ON DELETE CASCADE,
      deadline INTEGER NOT NULL, seen TEXT NOT NULL, present TEXT, last_good INTEGER,
      unreliable INTEGER NOT NULL, full INTEGER NOT NULL
    );
    CREATE INDEX IF NOT EXISTS com_attendance_due ON com_attendance(deadline) WHERE full=0;
    CREATE INDEX IF NOT EXISTS com_host_poll ON com_hosts(last_poll) WHERE host_id IS NOT NULL;
    CREATE TABLE IF NOT EXISTS com_close (
      host_id INTEGER PRIMARY KEY, expires INTEGER NOT NULL
    );
    CREATE TABLE IF NOT EXISTS com_owners (
      match_id TEXT NOT NULL REFERENCES com_matches(id) ON DELETE CASCADE,
      game_id INTEGER NOT NULL, tries INTEGER NOT NULL DEFAULT 0, PRIMARY KEY(match_id, game_id)
    );
    -- Before the game counts: when each player was last in the room, and since when everyone has been in it together.
    CREATE TABLE IF NOT EXISTS com_arrivals (
      match_id TEXT PRIMARY KEY REFERENCES com_matches(id) ON DELETE CASCADE,
      last TEXT NOT NULL, together INTEGER
    );
    -- Who is still in a game everyone joined: the latest stats seen of each player, as the
    -- host forgets whoever leaves, and the team that's gone while the other one stayed.
    CREATE TABLE IF NOT EXISTS com_walkouts (
      match_id TEXT PRIMARY KEY REFERENCES com_matches(id) ON DELETE CASCADE,
      stats TEXT NOT NULL, team TEXT, since INTEGER, last INTEGER
    );
    -- How long a 5v5 has been played, how long each team was how many players short of the other (added up per
    -- missing player), and how long each player was gone, all in milliseconds.
    CREATE TABLE IF NOT EXISTS com_shorthanded (
      match_id TEXT PRIMARY KEY REFERENCES com_matches(id) ON DELETE CASCADE,
      last INTEGER NOT NULL, played INTEGER NOT NULL, a INTEGER NOT NULL, b INTEGER NOT NULL, away TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS com_results (
      user_id TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE, summary TEXT NOT NULL
    );
  `);
  const account = db.prepare('SELECT * FROM com_accounts WHERE user_id=?');
  const saveAge = db.prepare('INSERT OR REPLACE INTO com_account_ages VALUES (?,?,?)');
  const young = db.prepare('SELECT 1 FROM com_account_ages WHERE user_id=? AND young=1');
  // Old enough stays old enough; too new is asked again after an hour.
  const unsure = db.prepare(`SELECT a.user_id, a.game_id FROM com_accounts a LEFT JOIN com_account_ages g ON g.user_id=a.user_id
    WHERE a.user_id=? AND (g.user_id IS NULL OR (g.young=1 AND g.checked<=?))`);
  const used = db.prepare('SELECT 1 FROM com_players p JOIN com_accounts a ON a.user_id=p.user_id WHERE a.game_id=?');
  const last = db.prepare('SELECT * FROM com_results WHERE user_id=?');
  const forget = db.prepare('DELETE FROM com_results WHERE user_id=?');
  const add = db.prepare('INSERT INTO com_hosts(match_id) VALUES (?)');
  const find = db.prepare('SELECT * FROM com_hosts WHERE match_id=?');
  const pending = db.prepare('SELECT * FROM com_hosts WHERE host_id IS NULL ORDER BY rowid LIMIT 5');
  const claim = db.prepare('UPDATE com_hosts SET requested=? WHERE match_id=? AND requested IS NULL');
  const batch = db.prepare('SELECT * FROM com_hosts WHERE host_id IS NOT NULL AND (last_poll IS NULL OR last_poll<=?) ORDER BY last_poll LIMIT 10');
  const schedule = db.prepare('INSERT OR IGNORE INTO com_close VALUES (?,?)');
  const save = db.prepare('INSERT OR REPLACE INTO com_results VALUES (?,?)');
  const dismiss = db.prepare("DELETE FROM com_results WHERE user_id=? AND json_extract(summary,'$.matchId')=?");

  const game = db.prepare('SELECT size,lobby FROM com_matches WHERE id=?');
  const expected = db.prepare(`SELECT a.game_id, p.team FROM com_players p JOIN com_accounts a ON a.user_id=p.user_id
    WHERE p.match_id=?`);
  // Squad games: one owner per team, the captains, still to be made owners of their room.
  const wantOwners = db.prepare(`INSERT OR IGNORE INTO com_owners(match_id, game_id)
    SELECT p.match_id, a.game_id FROM com_players p JOIN com_accounts a ON a.user_id=p.user_id
    JOIN com_matches m ON m.id=p.match_id WHERE m.id=? AND m.size>1 AND p.captain=1`);
  const owners = db.prepare(`SELECT o.match_id, o.game_id, h.host_id FROM com_owners o JOIN com_hosts h ON h.match_id=o.match_id
    JOIN com_matches m ON m.id=o.match_id WHERE m.lobby IS NOT NULL AND o.tries<10 ORDER BY o.tries, o.rowid LIMIT 4`);
  const ownerAdded = db.prepare('DELETE FROM com_owners WHERE match_id=? AND game_id=?');
  const ownerFailed = db.prepare('UPDATE com_owners SET tries=tries+1 WHERE match_id=? AND game_id=?');
  const attendanceRow = db.prepare('SELECT * FROM com_attendance WHERE match_id=?');
  const storeAttendance = db.prepare('INSERT OR REPLACE INTO com_attendance VALUES (?,?,?,?,?,?,?)');
  const arrivalsRow = db.prepare('SELECT * FROM com_arrivals WHERE match_id=?');
  const storeArrivals = db.prepare('INSERT OR REPLACE INTO com_arrivals VALUES (?,?,?)');
  const overdue = db.prepare('SELECT match_id FROM com_attendance WHERE full=0 AND deadline<=?');
  function attendance(id) {
    const row = attendanceRow.get(id);
    const present = JSON.parse(row?.present ?? 'null');
    const fresh = row && row.last_good >= now() - 30_000;
    return {
      full: Boolean(row?.full),
      seconds: row && !row.full ? Math.max(0, Math.ceil((row.deadline - now()) / 1000)) : null,
      joined: gameId => present && fresh ? present.includes(gameId) : null,
    };
  }
  const walkoutRow = db.prepare('SELECT * FROM com_walkouts WHERE match_id=?');
  const storeWalkout = db.prepare('INSERT OR REPLACE INTO com_walkouts(match_id,stats,team,since,last) VALUES (?,?,?,?,?)');
  // Returns true once a whole team has been gone for the full grace while someone of the other one stayed.
  function follow(id, players, room) {
    const time = now(), row = walkoutRow.get(id);
    const stats = JSON.parse(row?.stats ?? '{}');
    const here = new Set();
    for (const p of room) {
      const side = !p.left_match && players.find(x => x.game_id === p.user_id)?.team;
      if (!side) continue;
      here.add(side);
      stats[p.user_id] = { side: p.team, ...tallyOf(p) };
    }
    let { team = null, since = null, last = null } = row ?? {};
    if (here.size === 2) team = since = last = null;
    else if (here.size === 1) {
      const gone = here.has('A') ? 'B' : 'A';
      // They may have been back while the host couldn't be reached.
      if (team !== gone || time - last > 30_000) [team, since] = [gone, time];
      last = time;
    }
    storeWalkout.run(id, JSON.stringify(stats), team, since, last);
    return here.size === 1 && time - since >= walkoutGrace;
  }
  const shortRow = db.prepare('SELECT * FROM com_shorthanded WHERE match_id=?');
  const storeShort = db.prepare('INSERT OR REPLACE INTO com_shorthanded VALUES (?,?,?,?,?,?)');
  // Adds up who was missing since the last look at the room. A stretch without a good look counts for nobody.
  function followShort(id, players, present) {
    const time = now(), row = shortRow.get(id);
    const step = row && time - row.last <= 30_000 ? time - row.last : 0;
    const away = JSON.parse(row?.away ?? '{}'), gone = { A: 0, B: 0 };
    for (const p of players) {
      if (present.includes(p.game_id)) continue;
      gone[p.team]++;
      away[p.game_id] = (away[p.game_id] ?? 0) + step;
    }
    const short = gone.A - gone.B;
    storeShort.run(id, time, (row?.played ?? 0) + step, (row?.a ?? 0) + Math.max(0, short) * step,
      (row?.b ?? 0) + Math.max(0, -short) * step, JSON.stringify(away));
  }
  // How many players short of the other team this player's was, on average over the whole game. Nothing for whoever
  // was gone themselves for longer than it takes to join again.
  function shorthanded(id, { game_id, team }) {
    const row = shortRow.get(id);
    if (!row?.played || (JSON.parse(row.away)[game_id] ?? 0) > walkoutGrace) return 0;
    return (team === 'A' ? row.a : row.b) / row.played;
  }
  // Who left a finished 5v5 and wasn't back at the end, gone for longer than the grace altogether. Without Critical
  // Ops' own list of the game nobody is: they could have been removed.
  function leavers(id, final, players) {
    const away = JSON.parse(shortRow.get(id)?.away ?? '{}');
    const rows = new Map((Array.isArray(final?.players) ? final.players : []).map(r => [r?.user_id, r]));
    return new Set(players.filter(({ game_id }) => rows.get(game_id)?.left_match === true
      && !wasRemoved(rows.get(game_id)) && away[game_id] > walkoutGrace).map(p => p.id));
  }
  // The team that walked out of a match that's over, or null. The room closes when everyone
  // leaves: whoever stayed longest needn't sit out the grace, but one sighting alone could be
  // everyone losing the connection at once.
  function walkedOut(id, final, players) {
    const gone = final ? teamGone(final, players) : 'both';
    if (gone !== 'both') return gone;
    const row = walkoutRow.get(id);
    return row?.team && row.last > row.since ? row.team : null;
  }
  // The game so far, from what was last seen of everyone, for a match that ended without a result.
  function tally(id, players) {
    const seen = JSON.parse(walkoutRow.get(id)?.stats ?? '{}');
    const sides = new Map(), stats = new Map();
    for (const p of players) {
      const { side, ...row } = seen[p.game_id] ?? {};
      sides.set(side, p.team);
      stats.set(p.game_id, row);
    }
    return { stats, rounds: null, scores: JSON.parse(find.get(id)?.scores ?? '[]'), firstTeam: firstSide(sides) };
  }
  // The score of a game everyone has joined, `team`'s own rounds first. Null while it isn't known whose is whose.
  function score(id, team) {
    if (!attendanceRow.get(id)?.full) return null;
    const { scores, firstTeam } = tally(id, expected.all(id));
    if (scores.length !== 2 || !firstTeam) return null;
    return firstTeam === team ? scores : scores.toReversed();
  }
  // Start only once the host actually gives us a room. Persist sightings across restarts.
  // The game counts (`full`, for good) once everyone has been in the room together for a while. Critical Ops plays
  // rounds before that too, so its own clock and score don't tell. Whoever joins and leaves again before then is as
  // missing at the deadline as someone who never came, unless they only just dropped out.
  function observe(id, host) {
    const room = game.get(id);
    if (!room?.lobby) return;
    const time = now(), row = attendanceRow.get(id);
    const deadline = row?.deadline ?? time + 300_000;
    const seen = new Set(JSON.parse(row?.seen ?? '[]'));
    const roster = host.players;
    const reliable = Array.isArray(roster) && roster.every(p => validId(p?.user_id)) &&
      new Set(roster.map(p => p.user_id)).size === roster.length &&
      (host.player_count == null || host.player_count === roster.filter(p => !p.left_match).length);
    const players = expected.all(id), ids = players.map(p => p.game_id);
    const present = [];
    if (reliable) {
      for (const p of roster) {
        if (!ids.includes(p.user_id)) continue;
        seen.add(p.user_id);
        if (!p.left_match) present.push(p.user_id);
      }
    }
    const lastGood = row?.last_good ?? deadline - 300_000;
    // Ignore malformed snapshots for display. If a valid game ID occurs in one,
    // don't penalise that player for an inconsistent count or duplicate row.
    const unsafe = row?.unreliable || time - lastGood > 30_000 ||
      (!reliable && Array.isArray(roster) && roster.some(p => ids.includes(p?.user_id)));
    const arrivals = arrivalsRow.get(id), lastHere = JSON.parse(arrivals?.last ?? '{}');
    let together = arrivals?.together ?? null;
    if (reliable) {
      for (const n of present) lastHere[n] = time;
      if (ids.length !== 2 * room.size || !ids.every(n => present.includes(n))) together = null;
      // Someone may have been gone while the host couldn't be reached.
      else if (together == null || time - lastGood > 30_000) together = time;
      if (!row?.full) storeArrivals.run(id, JSON.stringify(lastHere), together);
    }
    const full = ids.length === 2 * room.size && Boolean(row?.full ||
      (reliable && together != null && (time - together >= togetherFor || time >= deadline)));
    storeAttendance.run(id, deadline, JSON.stringify([...seen]), reliable ? JSON.stringify(present) : null,
      reliable ? time : row?.last_good ?? null, Number(unsafe), Number(full));
    if (full && !row?.full) onStart(id);
    if (full && reliable && room.size === 5 && find.get(id).started) followShort(id, players, present);
    if (full && reliable && follow(id, players, roster)) return complete(id, null);
    // Count the latest roster before acting on votes. While everyone is in the room no
    // vote closes it, and once the game counts a later disconnect must never reopen voting.
    if (!full && reliable && together == null && canClose(id)) return complete(id, null);
    if (!full && time >= deadline) {
      const missing = reliable && !unsafe && ids.length === 2 * room.size
        ? new Set(ids.filter(n => !seen.has(n) || time - (lastHere[n] ?? time) > dropGrace)) : null;
      complete(id, null, false, missing);
    }
  }

  async function identify(id, input, check) {
    const name = copsName(input);
    if (!api || !name) fail(400, 'Enter your Critical Ops name.');
    let profile;
    try { profile = await cops.lookUp(name); }
    catch { fail(503, 'Critical Ops is unavailable. Try again shortly.'); }
    if (!validId(profile?.id) || !profile.name) fail(404, 'Critical Ops player not found.');
    check(); // Membership and queue state can change during the lookup.
    if (profile.underAMonth) fail(403, accountTooNew);
    transaction(() => {
      db.prepare('INSERT OR REPLACE INTO com_accounts VALUES (?,?,?)').run(id, profile.id, profile.name);
      saveAge.run(id, now(), 0);
    });
  }

  // Before a search: asks Critical Ops about the accounts linked before their age mattered, and those that were too
  // new. Returns whether it had to ask.
  async function checkAges(ids) {
    const rows = api?.underAMonth ? [...new Set(ids)].flatMap(id => unsure.get(id, now() - 3600_000) ?? []) : [];
    if (!rows.length) return false;
    let found;
    try { found = await api.underAMonth([...new Set(rows.map(r => r.game_id))]); }
    catch (e) {
      if (e.status === 404) fail(404, 'Critical Ops player not found.');
      fail(503, 'Critical Ops is unavailable. Try again shortly.');
    }
    for (const r of rows) {
      // Someone may have entered another name meanwhile.
      if (account.get(r.user_id)?.game_id === r.game_id) saveAge.run(r.user_id, now(), Number(found.includes(r.game_id)));
    }
    return true;
  }

  function joining(id, username) {
    if (api) {
      const p = account.get(id);
      if (!p) fail(409, 'Every party member needs a Critical Ops name.');
      if (used.get(p.game_id)) fail(409, 'That Critical Ops player is already playing.', { players: username ? [username] : [] });
    }
    forget.run(id);
  }

  // A room that closed without a winner: Critical Ops may have banned someone in it for hacking. A banned player
  // can't join one, so whoever was seen there was banned since. Without an answer it ends as any other.
  async function settle(id, final, failed) {
    const players = expected.all(id), seen = JSON.parse(attendanceRow.get(id)?.seen ?? '[]');
    let cheater = null;
    if (api.hackers && seen.length && !readResult(final, players) && !walkedOut(id, final, players)) {
      try {
        const banned = await api.hackers(seen);
        cheater = seen.find(n => banned.includes(n)) ?? null;
      } catch (e) { console.warn('COM ban check failed', e.status ?? (e.busy ? 'rate limited' : 'unavailable')); }
      if (db.isOpen === false) return;
    }
    complete(id, final, failed, null, cheater);
  }

  async function update(id, host) {
    const active = find.get(id);
    if (!host || !active || host.id !== active.host_id) return;
    const final = host.results?.find(r => r?.ended_at);
    if (final) return settle(id, final, false);
    const failed = host.rejection_reason || ['rejected','failed','expired','closed','ended'].includes(host.status);
    if (failed) return settle(id, null, true);
    // Critical Ops can start its round clock while the lobby is still empty.
    const started = active.started || host.match_started_at || host.round > 0 || host.scores?.some?.(n => n > 0);
    if (host.status === 'pending') {
      if (!started && canClose(id)) complete(id, null);
      return;
    }
    if (host.room?.has_password === false) return complete(id, null, true);
    const room = host.room?.code || host.room?.name;
    if (room) {
      db.prepare('UPDATE com_matches SET lobby=? WHERE id=?').run(String(room), id);
    }
    const scores = Array.isArray(host.scores) && host.scores.length === 2 ? host.scores.map(count) : [];
    db.prepare('UPDATE com_hosts SET started=coalesce(started,?), scores=? WHERE match_id=?')
      .run(started ? now() : null, JSON.stringify(scores.includes(null) ? [] : scores), id);
    observe(id, host);
  }

  async function create(id) {
    // Persist the claim before the outbound request. A restart must not create a second room.
    if (!claim.run(now(), id).changes) return;
    const password = String(randomInt(100000, 1000000));
    let host;
    try {
      const chosen = db.prepare('SELECT chosen FROM com_ready WHERE match_id=?').get(id)?.chosen;
      host = await api.createRoom({ room_name: 'COM-' + id.slice(0, 8), password,
        ...(chosen ? hostSettings(game.get(id).size, chosen) : {}), // Pre-upgrade jobs keep their original defaults.
      });
      if (!validId(host?.id)) throw new Error('Missing host');
    } catch (e) {
      // Keep failure diagnostics free of credentials, player data and room passwords.
      console.warn('COM auto-host creation failed', e.status ?? (e.busy ? 'rate limited' : 'unavailable'));
      if (db.isOpen !== false) complete(id, null, true);
      return;
    }
    if (db.isOpen === false) return;
    if (!find.get(id)) return schedule.run(host.id, now() + 10 * 60_000);
    transaction(() => {
      db.prepare('UPDATE com_hosts SET host_id=? WHERE match_id=?').run(host.id, id);
      db.prepare('UPDATE com_matches SET password=? WHERE id=?').run(password, id);
      wantOwners.run(id);
    });
    await update(id, host);
  }

  // Critical Ops refuses this until the room is open, which can be just after its name
  // appears here, so a refusal is tried again on the next ticks. Never fails the match.
  async function addOwner({ match_id, game_id, host_id }) {
    try {
      await api.addOwner(host_id, game_id);
      if (db.isOpen !== false) ownerAdded.run(match_id, game_id);
    } catch (e) {
      if (e.busy || db.isOpen === false) return; // Over the request limit: nothing was sent.
      ownerFailed.run(match_id, game_id);
      console.warn('COM room owner not added', e.status ?? 'unavailable');
    }
  }

  const polled = db.prepare('UPDATE com_hosts SET last_poll=? WHERE match_id=?');
  const expired = db.prepare('DELETE FROM com_close WHERE expires<=?');
  const closing = db.prepare('SELECT host_id FROM com_close LIMIT 10');
  const closed = db.prepare('DELETE FROM com_close WHERE host_id=?');
  let running = false;
  async function tick() {
    if (running || !api || db.isOpen === false) return;
    running = true;
    try {
      for (const row of pending.all()) {
        if (row.requested == null) await create(row.match_id);
        else if (row.requested < now() - 30_000) complete(row.match_id, null, true);
        if (db.isOpen === false) return;
      }
      const rows = batch.all(now() - 5000);
      if (rows.length) {
        transaction(() => {
          for (const row of rows) polled.run(now(), row.match_id);
        });
        // A transient poll failure must not block cleanup of other rooms.
        let hosts;
        try { hosts = await api.poll(rows.map(r => r.host_id)); }
        catch (e) { console.warn('COM auto-host poll failed', e.status ?? 'unavailable'); }
        if (db.isOpen === false) return;
        if (Array.isArray(hosts)) {
          await Promise.all(rows.map(row => update(row.match_id, hosts.find(h => h.id === row.host_id))));
          if (db.isOpen === false) return;
        }
      }
      await Promise.all(owners.all().map(addOwner));
      if (db.isOpen === false) return;
      // An unavailable or stale API cannot keep a lobby open indefinitely or
      // justify penalising players. Allow one polling interval for the last sample.
      for (const { match_id } of overdue.all(now() - 5000)) complete(match_id, null);
      expired.run(now());
      for (const row of closing.all()) {
        try { await api.close(row.host_id); } catch (e) { if (e.status !== 404) continue; }
        if (db.isOpen === false) return;
        closed.run(row.host_id);
      }
    } catch (e) {
      if (db.isOpen !== false) console.warn('COM auto-host update failed', e.status ?? 'unavailable');
    } finally { running = false; }
  }
  if (api) {
    const timer = setInterval(() => db.isOpen === false ? clearInterval(timer) : void tick(), 5000);
    timer.unref();
  }
  return {
    identify, checkAges, joining, tick, attendance, walkedOut, tally, score, shorthanded, leavers,
    // Linked to a Critical Ops account under a month old, as far as is known.
    tooNew: id => Boolean(young.get(id)),
    // The team that's gone right now, and how long it has to come back.
    walkout(id) {
      const row = walkoutRow.get(id);
      return row?.team && row.last >= now() - 30_000
        ? { team: row.team, seconds: Math.max(0, Math.ceil((row.since + walkoutGrace - now()) / 1000)) } : null;
    },
    scheduleClose: hostId => schedule.run(hostId, now() + 10 * 60_000),
    record: (id, result) => save.run(id, JSON.stringify(result)),
    dismiss: (id, matchId) => dismiss.run(id, matchId),
    roomFilled: id => Boolean(attendanceRow.get(id)?.full),
    begin: id => { if (api) add.run(id); },
    host: id => find.get(id),
    account: id => account.get(id),
    status: id => ({ autoHost: Boolean(api), gameName: account.get(id)?.name ?? null,
      result: JSON.parse(last.get(id)?.summary ?? 'null') }),
  };
}
