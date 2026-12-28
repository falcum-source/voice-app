// The invite-only Critical Ops pilot. On live, the COM feature switch decides who can use it (app.mjs comLimited).
// A server with the same name or an imported channel never acquires COM access.
import { existsSync, readFileSync } from 'node:fs';
import { createHash, randomUUID } from 'node:crypto';
import { setImmediate as yieldToLoop } from 'node:timers/promises';
import { matchFill, matchTeams, nextWidening, searchLimit, spread } from './com-queue.mjs';
import { createComPoll } from './com-poll.mjs';
import { accountTooNew, createHosts, performanceElo, readResult } from './com-host.mjs';
import { createComAdmin, offences } from './com-admin.mjs';
import { createReady } from './com-ready.mjs';
import { createMissions, divisionOf, isComCard, legend } from './com-missions.mjs';
import { bannerCard, christmasBanners, comBanners, wornBanner } from './com-banners.mjs';
import { createChristmas } from './com-christmas.mjs';
import { createParties } from './com-party.mjs';
import { createComBoost } from './com-boost.mjs';
import { createComStaff } from './com-staff.mjs';
import { createComResults, eloChanges, eloBoost, shortShare, winValue, withPerformance } from './com-result.mjs';

// First TEST build with the complete ready check, map previews and party cards.
const minimumBuild = 2255;
const sizes = [5, 2, 1];
const queueLease = 60_000;
const gameLifetime = 90 * 60_000;
const lobbyLifetime = 10 * 60_000;
const initialRating = 1000;

export const comRoom = room => room?.id?.startsWith('com-') === true;

function rank(row, place) {
  const wins = row?.wins ?? 0, losses = row?.losses ?? 0;
  const rating = row?.rating ?? initialRating;
  return { wins, losses, rating, title: wins + losses ? divisionOf(rating, place).title : 'Unranked' };
}

export function createCom({ db, cops, ownerEmailHash, now, transaction, fail, text, q, chat, dashboard, inviteCode,
  groupChanged, closeRoom, leaveRooms, nameOf, maxRooms, mutedUntil, canBan, protectedMember, onComBan, profileShape, cardChoice, shownCardStyle,
  knownCardStyle, seesAllCards, ownedCardStyles, hidesFrom, withStatus,
  wake = () => {}, canPush = () => false, pushMatch = () => {} }) {
  db.exec(`
    CREATE TABLE IF NOT EXISTS com_setup (
      singleton INTEGER PRIMARY KEY CHECK(singleton = 1), group_id TEXT NOT NULL, channel_id TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS com_matches (
      id TEXT PRIMARY KEY, group_id TEXT NOT NULL REFERENCES groups(id) ON DELETE CASCADE,
      size INTEGER NOT NULL, created INTEGER NOT NULL, room_a TEXT NOT NULL, room_b TEXT NOT NULL,
      lobby TEXT, password TEXT, vote_a TEXT, vote_b TEXT
    );
    CREATE TABLE IF NOT EXISTS com_players (
      user_id TEXT PRIMARY KEY, group_id TEXT NOT NULL, size INTEGER NOT NULL, seen INTEGER NOT NULL,
      leader TEXT NOT NULL, party_size INTEGER NOT NULL, started INTEGER NOT NULL,
      match_id TEXT REFERENCES com_matches(id) ON DELETE CASCADE, team TEXT, captain INTEGER,
      FOREIGN KEY (group_id, user_id) REFERENCES members(group_id, user_id) ON DELETE CASCADE
    );
    CREATE INDEX IF NOT EXISTS com_roster ON com_players(match_id, size);
    CREATE INDEX IF NOT EXISTS com_waiting_party ON com_players(leader) WHERE match_id IS NULL;
    CREATE TABLE IF NOT EXISTS com_ratings (
      user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE, size INTEGER NOT NULL,
      rating INTEGER NOT NULL, wins INTEGER NOT NULL, losses INTEGER NOT NULL,
      PRIMARY KEY (user_id, size)
    );
    -- A separate style for the player card in COM. No row: COM shows the profile's own card.
    CREATE TABLE IF NOT EXISTS com_looks (
      user_id TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
      card_style TEXT, keep_banner_effect INTEGER NOT NULL DEFAULT 0
    );
    CREATE TABLE IF NOT EXISTS com_banners (
      user_id TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
      banner TEXT NOT NULL
    );
  `);
  if (!db.prepare('PRAGMA table_info(com_setup)').all().some(c => c.name === 'paused')) {
    db.exec('ALTER TABLE com_setup ADD COLUMN paused INTEGER NOT NULL DEFAULT 0');
  }
  // Everyone gets the Elo boost (eloBoost) for ten games, also whoever played before it existed: the games they had
  // in each mode by then, taken once, don't count towards it. Nobody's Elo changes here.
  if (!db.prepare("SELECT 1 FROM sqlite_master WHERE type='table' AND name='com_boost_start'").get()) transaction(() => {
    db.exec(`CREATE TABLE com_boost_start (
        user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE, size INTEGER NOT NULL, games INTEGER NOT NULL,
        PRIMARY KEY (user_id, size)
      );
      INSERT INTO com_boost_start SELECT user_id, size, wins + losses FROM com_ratings WHERE wins + losses > 0;`);
  });
  const setup = db.prepare('SELECT * FROM com_setup');
  const setPaused = db.prepare('UPDATE com_setup SET paused=? WHERE singleton=1');
  let config = setup.get();
  // Upgrade once in place. Keep General's history, read positions and access
  // rules by turning it into the Global conversation in the right-hand panel.
  function addChannels(groupId, playId) {
    const byKind = db.prepare('SELECT * FROM channels WHERE group_id=? AND kind=?');
    const play = byKind.get(groupId, 'com');
    if (!play || play.id !== playId) return;
    if (!byKind.get(groupId, 'com-update')) {
      // Exposed as ordinary text even to clients that predate COM.
      const id = chat.importChannel(groupId, { name: 'update-required', viewRoles: [], sendRoles: [] });
      db.prepare("UPDATE channels SET kind='com-update', position=NULL WHERE id=?").run(id);
    }
    if (byKind.get(groupId, 'com-history')) return;
    // The deploy branch places Flutter's public assets beside the server.
    const logo = ['./web/icons/com.webp', '../app/web/icons/com.webp']
      .map(path => new URL(path, import.meta.url)).find(path => existsSync(path));
    if (logo) db.prepare('INSERT OR REPLACE INTO group_icons VALUES (?,?,?,?)')
      .run(groupId, readFileSync(logo), 'image/webp', now());
    const finder = byKind.get(groupId, 'com-party'), board = byKind.get(groupId, 'com-ranks');
    const pos = Math.min(play.position ?? 0, finder?.position ?? Infinity);
    const add = (name, kind, position) => {
      const id = chat.importChannel(groupId, { name, categoryId: play.category_id });
      db.prepare('UPDATE channels SET kind=?, position=?, view_roles=?, send_roles=? WHERE id=?')
        .run(kind, position, play.view_roles, play.send_roles, id);
    };
    db.prepare('UPDATE channels SET name=?, position=? WHERE id=?')
      .run(play.name === 'matchmaking' ? 'play' : play.name, pos, playId);
    if (board) q.placeChannel.run(play.category_id, pos + 1, board.id, groupId);
    else add('rank-leaderboards', 'com-ranks', pos + 1);
    if (finder) {
      db.prepare("UPDATE channels SET name='history', kind='com-history', category_id=?, position=? WHERE id=?")
        .run(play.category_id, pos + 2, finder.id);
    } else add('history', 'com-history', pos + 2);
    const general = db.prepare(`SELECT id FROM channels WHERE group_id=? AND name='general'
      AND kind IS NULL AND category_id IS ? ORDER BY created_at LIMIT 1`).get(groupId, play.category_id);
    for (const [i, region] of ['global', 'eu', 'na', 'sa', 'tr', 'asia'].entries()) {
      if (region === 'global' && general) {
        db.prepare("UPDATE channels SET name='global', kind='com-chat-global', position=? WHERE id=?")
          .run(pos + 3, general.id);
      } else add(region, 'com-chat-' + region, pos + 3 + i);
    }
    // Only the original public lobby is retired. Match rooms and any extra rooms stay intact.
    const lobby = db.prepare(`SELECT r.id, r.category_id FROM rooms r JOIN categories c ON r.category_id=c.id
      WHERE r.group_id=? AND c.name='Voice' AND r.name='Lobby' ORDER BY r.created_at LIMIT 1`).get(groupId);
    if (lobby) {
      q.deleteRoom.run(lobby.id);
      db.prepare(`DELETE FROM categories WHERE id=? AND NOT EXISTS (SELECT 1 FROM rooms WHERE category_id=?)
        AND NOT EXISTS (SELECT 1 FROM channels WHERE category_id=?)`).run(lobby.category_id, lobby.category_id, lobby.category_id);
    }
  }
  // The staff log, for COM's staff only (chat.mjs asks isStaff). Its own step, so servers from before it get it too.
  function addLog(groupId, playId) {
    const play = db.prepare("SELECT category_id FROM channels WHERE id=? AND group_id=? AND kind='com'").get(playId, groupId);
    if (!play || db.prepare("SELECT 1 FROM channels WHERE group_id=? AND kind='com-log'").get(groupId)) return;
    const id = chat.importChannel(groupId, { name: 'staff-log', categoryId: play.category_id, viewRoles: [], sendRoles: [] });
    db.prepare(`UPDATE channels SET kind='com-log',
      position=(SELECT coalesce(max(position),0)+1 FROM channels WHERE group_id=?) WHERE id=?`).run(groupId, id);
  }
  // Players open reports here. Each open report adds its own private channel below it.
  function addTickets(groupId, playId) {
    const play = db.prepare("SELECT view_roles FROM channels WHERE id=? AND group_id=? AND kind='com'").get(playId, groupId);
    if (!play || db.prepare("SELECT 1 FROM channels WHERE group_id=? AND kind='com-ticket'").get(groupId)) return;
    const id = randomUUID();
    const { n } = db.prepare('SELECT coalesce(max(position), -1) + 1 n FROM categories WHERE group_id=?').get(groupId);
    q.insertCategory.run(id, groupId, 'Report', n, now());
    const channel = chat.importChannel(groupId, { name: 'ticket', categoryId: id });
    db.prepare("UPDATE channels SET kind='com-ticket', view_roles=? WHERE id=?").run(play.view_roles, channel);
  }
  if (config) transaction(() => {
    addChannels(config.group_id, config.channel_id);
    addLog(config.group_id, config.channel_id);
    addTickets(config.group_id, config.channel_id);
  });

  // Resolve the owner's account once. Never transfer ownership on rename or recreate a
  // deliberately deleted pilot. A first sign-in on test can supply a missing row.
  // Only the account with the owner's email (sha256 of it in lower case, kept out of the public sources).
  const target = user => typeof user?.email === 'string'
    && createHash('sha256').update(user.email.trim().toLowerCase()).digest('hex') === ownerEmailHash;
  function provision(user) {
    if (config || !user || user.delete_at != null || !target(user)) return;
    config = transaction(() => {
      const existing = setup.get();
      if (existing) return existing;
      const id = randomUUID(), games = randomUUID();
      q.insertGroup.run(id, 'COM', user.id, inviteCode(), now());
      q.insertMember.run(id, user.id, now());
      dashboard.record(id, 'join', user.id, { via: 'created' });
      q.insertCategory.run(games, id, 'Critical Ops', 0, now());
      const channel = chat.importChannel(id, { name: 'play', categoryId: games });
      db.prepare("UPDATE channels SET kind = 'com' WHERE id = ?").run(channel);
      addChannels(id, channel);
      addLog(id, channel);
      addTickets(id, channel);
      db.prepare('INSERT INTO com_setup(singleton,group_id,channel_id) VALUES (1, ?, ?)').run(id, channel);
      return setup.get();
    });
  }
  if (!config) {
    const users = db.prepare("SELECT id, username, email FROM users WHERE delete_at IS NULL AND id != 'deleted'");
    provision(users.all().find(target));
  }

  const player = db.prepare('SELECT * FROM com_players WHERE user_id = ?');
  const parties = createParties({ db, now, fail, player,
    canInvite: (groupId, id) => q.member.get(groupId, id) && chat.canView(config.channel_id, groupId, id) &&
      !mutedUntil(groupId, id),
    addRoom(room, groupId) {
      q.insertRoom.run(room, groupId, 'Party voice', now(), groupId);
      q.setRoomAccess.run('', room);
    },
    dropRoom: room => q.deleteRoom.run(room) });
  const hosts = createHosts({ db, cops, now, fail, transaction, complete, canClose: id => {
    const game = match.get(id);
    return game && closeVote(game).passed;
  }, onStart: id => staff.write('started', { match: id, size: match.get(id)?.size, players: roster.all(id).map(brief) }) });
  // One private summary per player and completed match. Pre-upgrade clients
  // only retained the last hosted result, with no timestamp or Elo delta.
  db.exec(`
    CREATE TABLE IF NOT EXISTS com_close_votes (
      match_id TEXT REFERENCES com_matches(id) ON DELETE CASCADE,
      user_id TEXT REFERENCES users(id) ON DELETE CASCADE, PRIMARY KEY(match_id,user_id)
    );
    CREATE TABLE IF NOT EXISTS com_penalties (
      user_id TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
      missed INTEGER NOT NULL, strikes INTEGER NOT NULL, until INTEGER NOT NULL
    );
    CREATE TABLE IF NOT EXISTS com_history (
      user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      match_id TEXT NOT NULL, ended INTEGER, summary TEXT NOT NULL,
      PRIMARY KEY (user_id, match_id)
    );
    -- SQLite appends rowid ASC. This one index serves Missions forward
    -- and History backward, including ties, without a temporary sort.
    CREATE INDEX IF NOT EXISTS com_history_order ON com_history(user_id, ended);
    DROP INDEX IF EXISTS com_history_recent;
    CREATE TABLE IF NOT EXISTS com_room_notices (
      user_id TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
      match_id TEXT NOT NULL, size INTEGER NOT NULL, ended INTEGER, seen INTEGER NOT NULL DEFAULT 0
    );
    INSERT OR IGNORE INTO com_room_notices(user_id, match_id, size)
      SELECT user_id, 'legacy', json_extract(summary, '$.size') FROM com_results
        WHERE json_extract(summary, '$.outcome') = 'failed';
    INSERT OR IGNORE INTO com_history(user_id, match_id, summary)
      SELECT user_id, 'legacy', summary FROM com_results r
      WHERE NOT EXISTS (SELECT 1 FROM com_history h WHERE h.user_id=r.user_id)
        AND json_extract(summary, '$.outcome') IN ('win', 'loss');
  `);
  const lookOf = db.prepare('SELECT card_style, keep_banner_effect FROM com_looks WHERE user_id=?');
  const setLook = db.prepare(`INSERT INTO com_looks VALUES (?1,?2,COALESCE(?3,0)) ON CONFLICT(user_id) DO UPDATE SET
    card_style=excluded.card_style, keep_banner_effect=COALESCE(?3,keep_banner_effect)`);
  const clearLook = db.prepare('DELETE FROM com_looks WHERE user_id=?');
  /** Their separate COM card as [viewer] may see it, or null when COM shows the profile's own card. */
  function comCard(id, viewer = null) {
    const row = lookOf.get(id);
    if (!row) return null;
    const cardStyle = shownCardStyle(id, row.card_style, viewer);
    return { ...(cardStyle && { cardStyle }), ...(row.keep_banner_effect && { keepBannerEffect: true }) };
  }
  const bannerOf = db.prepare('SELECT banner FROM com_banners WHERE user_id=?');
  const setBanner = db.prepare(`INSERT INTO com_banners VALUES (?,?)
    ON CONFLICT(user_id) DO UPDATE SET banner=excluded.banner`);
  const clearBanner = db.prepare('DELETE FROM com_banners WHERE user_id=?');
  const christmas = createChristmas({ db, now });
  /** Whether they have [banner], and [viewer] may see it: collected, or its card is really theirs. A card the owner hides
   * hides its banner too, except from the owners and Destinova's admins, who have them all. */
  function bannerShown(id, banner, viewer = null) {
    if (christmas.has(id, banner)) return true;
    const card = bannerCard(banner), all = seesAllCards(id);
    // One the owner's app hasn't told the server about yet is hidden as well.
    if (!isComCard(card) && !knownCardStyle(card)) return all && (!viewer || seesAllCards(viewer.id));
    return (all || ownedCardStyles(id).has(card)) && Boolean(shownCardStyle(id, card, viewer));
  }
  /** The banners they can put up, for their own app; the owners' and admins' apps know they have them all. */
  function bannersOf(id) {
    const cards = ownedCardStyles(id), collected = christmas.status(id)?.banners ?? [];
    return [...new Set([...collected, ...comBanners.filter(banner => cards.has(bannerCard(banner))), ...cards])];
  }
  /** The banner they picked for their COM profile, as [viewer] may see it. Null leaves the choice to the app. */
  function comBanner(id, viewer = null) {
    const banner = bannerOf.get(id)?.banner;
    return banner && bannerShown(id, banner, viewer) ? banner : null;
  }
  const boosts = createComBoost({ db, now, fail });
  const missions = createMissions({ db, q, fail, now, profileShape, comCard, setLook, lookOf, xpBoost: () => boosts.running()?.xp ?? 1 });
  const penalty = db.prepare('SELECT * FROM com_penalties WHERE user_id=?');
  const cooldown = (id, restriction = admin.active(id)) =>
    Math.max(0, Math.ceil((Math.max(penalty.get(id)?.until ?? 0, restriction?.until ?? 0) - now()) / 1000));
  // No-shows and walkouts count together. Someone who left gets an ordinary timeout with its
  // reason, so they know what it's for and staff can lift it.
  function suspend(id, ended, left = false) {
    const previous = penalty.get(id);
    const minutes = [5, 15, 30, 60, 120];
    const index = previous && ended - previous.missed < 86400000 ? Math.min(previous.strikes, minutes.length - 1) : 0;
    const until = ended + minutes[index] * 60_000;
    db.prepare('INSERT OR REPLACE INTO com_penalties VALUES (?,?,?,?)')
      .run(id, ended, index + 1, left ? Math.max(previous?.until ?? 0, ended) : until);
    if (left) admin.hold(id, until, 'left');
    return until;
  }
  // Take that back once the game someone left is reverted: the timeout it gave, and its strike towards the next one.
  function forgive(id, matchId) {
    db.prepare(`DELETE FROM com_timeouts WHERE user_id=?1 AND reason='left' AND until=(
      SELECT json_extract(details,'$.until') FROM com_log WHERE match_id=?2 AND target=?1 AND kind='missed')`).run(id, matchId);
    const missed = db.prepare(`SELECT ended FROM com_history WHERE user_id=? AND match_id!='legacy'
      AND (json_extract(summary,'$.outcome')='missed' OR (json_extract(summary,'$.outcome') IN ('win','loss') AND json_extract(summary,'$.leaver'))
        OR (json_extract(summary,'$.outcome')='loss' AND json_extract(summary,'$.left')))
      ORDER BY ended DESC LIMIT 5`).all(id).map(row => row.ended);
    if (!missed.length) return db.prepare('DELETE FROM com_penalties WHERE user_id=?').run(id);
    const fresh = missed.findIndex((at, i) => i > 0 && missed[i - 1] - at >= 86400000);
    db.prepare('UPDATE com_penalties SET missed=?,strikes=? WHERE user_id=?').run(missed[0], fresh < 0 ? missed.length : fresh, id);
  }
  const history = db.prepare('SELECT match_id, ended, summary FROM com_history WHERE user_id=? ORDER BY ended DESC, rowid DESC LIMIT 50');
  // One indexed lookup per game. Older summaries only identify winners and
  // losers, so keep those groups distinct from actual Coalition/Breach sides.
  const teammates = db.prepare(`SELECT h.user_id id,u.username,h.summary FROM com_history h
    JOIN users u ON u.id=h.user_id WHERE h.match_id=? AND h.ended=? ORDER BY h.rowid`);
  // Someone in the game who left the server or blocked the viewer isn't in it, unless it's [about] them.
  function recap(row, game, viewer, groupId, about) {
    if (row.match_id === 'legacy' || !['win','loss','void','missed'].includes(game.outcome)) return {};
    const teamOf = g => g.team ?? (g.outcome === 'win' ? 'W' : g.outcome === 'loss' ? 'L' : null);
    const team = teamOf(game);
    if (!team) return {};
    const scoreboard = [];
    for (const { id, username, summary } of teammates.all(row.match_id, row.ended)) {
      if (id !== viewer && id !== about && (!q.member.get(groupId,id) || hidesFrom(id,viewer) || hidesFrom(viewer,id))) continue;
      const player = JSON.parse(summary);
      const side = teamOf(player);
      if (!side || !Number.isInteger(player.delta)) continue;
      const { kills, deaths, assists, damage, delta } = player;
      scoreboard.push({ id, username, team:side, kills, deaths, assists, damage, delta });
    }
    if (scoreboard.length < 2) return {};
    return { team, mode:game.mode, firstTeam:game.firstTeam, scoreboard };
  }
  // Public COM results only. Never return private notices, moderation,
  // room details, parties, queue state or the linked numeric player ID.
  function publicGame(row, viewer, groupId, about) {
    const game = JSON.parse(row.summary);
    const { size, outcome, map, rating, delta, legend, scores, rounds, left, leaver, kills, deaths, assists, damage } = game;
    return { ...recap(row, game, viewer, groupId, about), size, outcome, map, rating, delta, legend, scores, rounds, left, leaver, kills, deaths, assists, damage, ended:row.ended };
  }

  // Keep the most recent room failure across requeues. A late read from one
  // device must never acknowledge a different room or another player's notice.
  const notice = db.prepare('SELECT match_id AS id, size, ended, seen FROM com_room_notices WHERE user_id=? AND seen<2');
  const saveNotice = db.prepare('INSERT OR REPLACE INTO com_room_notices(user_id, match_id, size, ended) VALUES (?,?,?,?)');
  const readNotice = db.prepare('UPDATE com_room_notices SET seen=1 WHERE user_id=? AND match_id=? AND seen=0');
  // Retain a dismissed row so the pre-upgrade failure import cannot resurrect it on restart.
  const dismissNotice = db.prepare('UPDATE com_room_notices SET seen=2 WHERE user_id=? AND match_id=?');
  const historyChannel = db.prepare("SELECT id FROM channels WHERE group_id=? AND kind='com-history'");
  const match = db.prepare('SELECT * FROM com_matches WHERE id = ?');
  const ratings = db.prepare('SELECT * FROM com_ratings WHERE user_id = ?');
  const save = db.prepare(`INSERT INTO com_ratings VALUES (?, ?, ?, ?, ?)
    ON CONFLICT(user_id, size) DO UPDATE SET rating = excluded.rating,
      wins = wins + excluded.wins, losses = losses + excluded.losses`);
  const waiting = db.prepare(`SELECT p.user_id, p.leader, p.started, coalesce(r.rating, 1000) rating FROM com_players p
    LEFT JOIN com_ratings r ON r.user_id=p.user_id AND r.size=p.size
    WHERE p.match_id IS NULL AND p.size=? ORDER BY p.started, p.rowid`);
  const roster = db.prepare(`SELECT p.user_id id, p.team, p.captain, u.username, a.game_id, a.name game_name, coalesce(r.rating, 1000) rating,
      max(0, coalesce(r.wins + r.losses, 0) - coalesce(s.games, 0)) played, CASE WHEN p.party_size>1 THEN p.leader END party
    FROM com_players p JOIN users u ON u.id=p.user_id LEFT JOIN com_accounts a ON a.user_id=p.user_id
    LEFT JOIN com_ratings r ON r.user_id=p.user_id AND r.size=p.size
    LEFT JOIN com_boost_start s ON s.user_id=p.user_id AND s.size=p.size
    WHERE p.match_id=? ORDER BY p.team, p.captain DESC, p.rowid`);
  const assigned = db.prepare(`SELECT 1 FROM com_players p JOIN com_matches m ON m.id=p.match_id
    WHERE p.user_id=? AND m.size>1 AND (CASE p.team WHEN 'A' THEN m.room_a ELSE m.room_b END)=? AND m.created>?`);
  const staleMatch = `created<=? OR
    (created<=? AND EXISTS (SELECT 1 FROM com_hosts h WHERE h.match_id=m.id AND started IS NULL AND m.lobby IS NULL)) OR
    (SELECT COUNT(*) FROM com_players WHERE match_id=m.id) != size*2`;
  const expired = db.prepare(`SELECT * FROM com_matches m WHERE ${staleMatch}`);
  // One app going quiet (a phone in a game, a lost connection, an older app off its Play page) doesn't end the
  // search for the whole party: it goes on while anyone in it still checks in.
  const dropStale = db.prepare(`DELETE FROM com_players WHERE match_id IS NULL AND leader IN (
    SELECT leader FROM com_players WHERE match_id IS NULL GROUP BY leader
    HAVING max(seen)<=? OR min(started)<=? OR count(*)!=max(party_size))`);
  const dropMatch = db.prepare('DELETE FROM com_matches WHERE id=?');
  const dropChat = db.prepare("DELETE FROM channels WHERE id=? AND kind='com-chat-match'");
  const leave = db.prepare('DELETE FROM com_players WHERE leader=? AND match_id IS NULL');
  const add = db.prepare('INSERT INTO com_players (group_id,user_id,size,seen,leader,party_size,started) VALUES (?,?,?,?,?,?,?)');
  const pulse = db.prepare('UPDATE com_players SET seen=? WHERE user_id=? AND match_id IS NULL');
  const assign = db.prepare('UPDATE com_players SET match_id=?,team=?,captain=? WHERE user_id=?');
  const counts = db.prepare('SELECT size, count(*) n FROM com_players WHERE match_id IS NULL GROUP BY size');

  // `party`: who they searched with, by its leader. `boost`: what a win in this game is worth on top (eloBoost),
  // whether they won it or not. A corrected result needs both too.
  // Someone's own boost and staff's for everyone don't add up: the higher one counts.
  const terms = p => ({ party: p.party ?? undefined, boost: Math.max(eloBoost(p.played), boosts.running()?.elo ?? 0) || undefined });
  const brief = p => ({ id: p.id, team: p.team, rating: p.rating, ...terms(p) });
  // A game that never got a room: who turned it down, or who hadn't accepted.
  function logCancelled(id, why, by) {
    const game = match.get(id);
    if (!game) return;
    staff.write('cancelled', { match: id, size: game.size, why, by, players: roster.all(id).map(brief),
      ...(why === 'expired' && { waiting: unanswered(id) }) });
  }
  function unanswered(id) {
    const answered = new Set(ready.ballots(id).map(b => b.user_id));
    return roster.all(id).map(p => p.id).filter(p => !answered.has(p));
  }
  // Only whoever declined, or let the time run out. A check the server restarted in is nobody's fault.
  const startedAt = now();
  function refused(id, why, by) {
    if (why === 'declined') return [by];
    return why === 'expired' && match.get(id).created >= startedAt ? unanswered(id) : [];
  }
  // Everyone else searches on, with the time they had already waited: solo players, and parties in which nobody
  // declined, let the time run out or was timed out or banned by staff. One that's no longer complete (someone left
  // the server) doesn't.
  const seats = db.prepare(`SELECT user_id id, leader, party_size size, started FROM com_players WHERE match_id=?`);
  const requeue = db.prepare(`UPDATE com_players SET match_id=NULL,team=NULL,captain=NULL,seen=max(seen,?)
    WHERE leader=? AND match_id=?`);
  function searchOn(id, why, by) {
    const { created } = match.get(id), at = now();
    // After the server was down for longer, nobody may be there any more.
    if (why === 'paused' || at - created >= queueLease) return;
    const out = new Set(why === 'declined' || why === 'restricted' ? [by] : why === 'expired' ? unanswered(id) : []);
    for (const [leader, party] of Map.groupBy(seats.all(id), p => p.leader)) {
      if (party.length !== party[0].size || party[0].started <= at - searchLimit || party.some(p => out.has(p.id))) continue;
      requeue.run(created, leader, id);
    }
  }
  const ready = createReady({ db, now, fail, activate, discard: (id, why, by) => {
    logCancelled(id, why, by);
    for (const p of refused(id, why, by)) admin.notAccepted(p);
    for (const p of roster.all(id)) parties.pulse(p.id);
    searchOn(id, why, by);
    dropMatch.run(id);
  } });
  const admin = createComAdmin({ db, now, q, fail, transaction, ranks, protectedMember, forgive, interrupt(id, banned, closed, reason) {
    const me = player.get(id);
    if (!me) return;
    if (!me.match_id) leave.run(me.leader);
    else if (ready.pending(me.match_id)) {
      logCancelled(me.match_id, 'restricted', id);
      for (const p of roster.all(me.match_id)) parties.pulse(p.id);
      searchOn(me.match_id, 'restricted', id);
      dropMatch.run(me.match_id);
    } else if (banned) finish(match.get(me.match_id), closed, { cause: 'banned', cheater: reason === 'cheating' ? id : null });
  }, onAction: (...a) => staff.action(...a), onVoid: details => staff.write('revert', details) });
  const staff = createComStaff({ db, now });
  // A result waiting to be looked at, or a notice that the room failed, no longer says how the game ended.
  const results = createComResults({ db, fail, ranks, gameId: id => id && hosts.account(id)?.game_id,
    person: staff.person, log: staff.write, forgive, settled(id, matchId) {
      hosts.dismiss(id, matchId);
      dismissNotice.run(id, matchId);
    } });
  const voters = db.prepare(`SELECT p.team,p.user_id FROM com_close_votes v JOIN com_players p
    ON p.user_id=v.user_id AND p.match_id=v.match_id WHERE v.match_id=?`);
  function closeVote(game,id) {
    const rows = voters.all(game.id);
    const needed = Math.floor(game.size/2)+1;
    const a = rows.filter(r=>r.team==='A').length, b = rows.length-a;
    return { a, b, needed, voted:rows.some(r=>r.user_id===id), passed:a>=needed && b>=needed };
  }
  const live = db.prepare(`SELECT count(*) n FROM com_matches m WHERE group_id=?
    AND NOT EXISTS (SELECT 1 FROM com_ready WHERE match_id=m.id AND chosen IS NULL)`);
  const poll = createComPoll({ db, queueLease, searchLimit, gameLifetime, lobbyLifetime });
  // History has a row per participant. Legacy results lack a shared match ID.
  const ratedGame = `ended IS NOT NULL AND json_extract(summary,'$.outcome') IN ('win','loss')`;
  db.exec(`CREATE INDEX IF NOT EXISTS com_dashboard_games ON com_history(match_id, ended) WHERE ${ratedGame}`);
  const played = db.prepare(`SELECT count(*) total, count(*) FILTER (WHERE ended>=?) period
    FROM (SELECT max(ended) ended FROM com_history WHERE ${ratedGame} GROUP BY match_id)`);
  // Everyone who played a rated game: also those with only a legacy result, which has no time.
  const ratedPlayer = `json_extract(summary,'$.outcome') IN ('win','loss')`;
  db.exec(`CREATE INDEX IF NOT EXISTS com_dashboard_players ON com_history(user_id, ended) WHERE ${ratedPlayer}`);
  const playedBy = db.prepare(`SELECT count(*) players, count(*) FILTER (WHERE ended>=?) playersPeriod
    FROM (SELECT max(ended) ended FROM com_history WHERE ${ratedPlayer} GROUP BY user_id)`);
  // Everyone who ever searched for a game, and when last. A search leaves nothing else behind when no game comes of it.
  // A trigger, so nobody is missed while an older server still runs during an update.
  if (!db.prepare("SELECT 1 FROM sqlite_master WHERE type='table' AND name='com_searchers'").get()) transaction(() => {
    // Known from before: whoever a match was found for (the staff log), had a game, or is searching now.
    db.exec(`
      CREATE TABLE com_searchers (
        user_id TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE, last INTEGER NOT NULL
      ) WITHOUT ROWID;
      INSERT INTO com_searchers SELECT user_id, max(at) FROM (
        SELECT p.user_id, l.at FROM com_log_people p JOIN com_log l ON l.id=p.log_id WHERE l.kind='found'
        UNION ALL SELECT user_id, coalesce(ended, 0) FROM com_history
          WHERE json_extract(summary,'$.outcome') NOT IN ('adjusted','refund')
        UNION ALL SELECT user_id, started FROM com_players
      ) GROUP BY user_id;
      CREATE TRIGGER com_searched AFTER INSERT ON com_players BEGIN
        INSERT INTO com_searchers VALUES (NEW.user_id, NEW.started)
          ON CONFLICT(user_id) DO UPDATE SET last=max(last, excluded.last);
      END;`);
  });
  const searchedBy = db.prepare('SELECT count(*) searchers, count(*) FILTER (WHERE last>=?) searchersPeriod FROM com_searchers');
  const ongoing = db.prepare(`SELECT count(*) n FROM com_matches m WHERE group_id=? AND NOT (${staleMatch})
    AND NOT EXISTS (SELECT 1 FROM com_ready WHERE match_id=m.id AND chosen IS NULL)`);
  const queued = db.prepare(`SELECT coalesce(sum(players),0) n FROM (
    SELECT count(*) players FROM com_players WHERE group_id=? AND match_id IS NULL GROUP BY leader
    HAVING max(seen)>? AND min(started)>? AND count(*)=max(party_size))`);
  const distribution = db.prepare(`SELECT r.size, (r.rating/100)*100 low, count(*) players
    FROM com_ratings r JOIN members m ON m.user_id=r.user_id
    WHERE m.group_id=? AND r.wins+r.losses>0 GROUP BY r.size, low ORDER BY low`);
  function dashboardStats(from) {
    const group = config.group_id;
    const at = now();
    const bands = poll.aggregate('bands', () => distribution.all(group));
    return { ...poll.aggregate('games', () => ({ ...played.get(from), ...playedBy.get(from) }), from),
      ...searchedBy.get(from),
      ongoing: ongoing.get(group, at - gameLifetime, at - lobbyLifetime).n,
      queued: queued.get(group, at - queueLease, at - searchLimit).n,
      modes: sizes.map(size => ({ size, bands: bands.filter(b => b.size === size) })) };
  }
  // Walk the top of the requested mode in rank order. Only ties need
  // usernames. A profile needs one place, not three entire leaderboards.
  db.exec(`CREATE INDEX IF NOT EXISTS com_standings ON com_ratings(size,rating DESC,wins DESC,user_id)
    WHERE wins+losses>0`);
  const rankedMembers = `FROM com_ratings r JOIN members m ON m.user_id=r.user_id AND m.group_id=?`;
  const eligible = 'WHERE r.size=? AND r.wins+r.losses>0';
  const board = db.prepare(`SELECT r.*,u.username ${rankedMembers} JOIN users u ON u.id=r.user_id
    ${eligible} ORDER BY r.rating DESC,r.wins DESC,u.username LIMIT 100`);
  const ahead = db.prepare(`SELECT count(*) n FROM com_ratings r ${eligible}
    AND (r.rating,r.wins)>(?,?) AND r.user_id NOT IN (SELECT user_id FROM com_former)`);
  const tied = db.prepare(`SELECT count(*) n ${rankedMembers} JOIN users u ON u.id=r.user_id
    ${eligible} AND r.rating=? AND r.wins=? AND u.username<(SELECT username FROM users WHERE id=?)`);
  function place(group, id, { size, rating, wins }) {
    poll.prepareRanks(group);
    return 1 + ahead.get(size, rating, wins).n + tied.get(group, size, rating, wins, id).n;
  }
  const rankChannel = db.prepare("SELECT id FROM channels WHERE group_id=? AND kind='com-ranks'");

  function ranks(id) {
    const rows = ratings.all(id);
    return sizes.map(size => {
      const row = rows.find(row => row.size === size);
      return { size, ...rank(row, contender(row) ? place(config.group_id, id, row) : undefined) };
    });
  }
  // Only their place tells whether someone with this Elo is a Legend. Nobody else needs it looked up.
  const contender = row => row?.rating >= legend.elo && row.wins + row.losses > 0;
  const legends = (people, size) => new Set(people.filter(p => p.rating >= legend.elo
    && ranks(p.id).find(r => r.size === size).title === legend.title).map(p => p.id));
  // Their ranks only go on a card opened in the COM server ([server]). Their COM card always goes along: the app keeps
  // its own in step from any profile it loads.
  function profile(id, viewer, person, server) {
    if (!config || !q.member.get(config.group_id, viewer) || !q.member.get(config.group_id, id)
        || !chat.canView(config.channel_id, config.group_id, viewer)) return {};
    const card = comCard(id, person), banner = comBanner(id, person);
    // Without a pick it's the banner of the card they wear in COM, if that's theirs too. The app draws what it's told.
    const worn = wornBanner((card ?? profileShape(id, person)).cardStyle);
    return { ...(server === config.group_id && { comRanks: ranks(id) }), ...(card && { comCard: card }),
      ...(banner && { comBanner: banner }), ...(worn && bannerShown(id, worn, person) && { comBannerAuto: worn }),
      ...(viewer === id && !seesAllCards(id) && { comBanners: bannersOf(id) }) };
  }

  // Use the random match id as its private channel id. No server role, including owner, confers access to
  // someone else's conversation by itself: staff join one openly (com-staff.mjs).
  const createChat = db.prepare(`INSERT OR IGNORE INTO channels(id,group_id,name,created_at,kind,view_roles)
    VALUES (?,?,'match',?,'com-chat-match','')`);
  if (config) for (const game of db.prepare('SELECT * FROM com_matches').all()) {
    if (ready.pending(game.id)) continue;
    createChat.run(game.id, game.group_id, game.created);
    if (game.size === 1) for (const id of [game.room_a, game.room_b]) q.deleteRoom.run(id);
  }
  // People whose app gets a push when a match is found (it says so: `reach`) stay in the queue without checking in,
  // as phones freeze an app in the background: `seen` then lies ahead, for as long as a search can last.
  const reachable = new Set();
  const seenUntil = id => now() + (reachable.has(id) && canPush(id) ? searchLimit : 0);
  // Also whoever's app has gone quiet while their party kept searching. An app that's open checks in every 20 seconds
  // at the least, and shows the match itself.
  const quiet = 30_000;
  const away = db.prepare('SELECT user_id id FROM com_players WHERE match_id=? AND (seen>? OR seen<=?)');
  const found = [];
  // Once the match is saved: every player's app looks at once, and the phones get their push.
  function tellFound() {
    for (const id of found.splice(0)) {
      const people = roster.all(id).map(p => p.id);
      const { offer } = ready.status(match.get(id), people[0]);
      wake(people);
      pushMatch(away.all(id, now(), now() - quiet).map(p => p.id), { title: 'Match found',
        body: `${offer.size}v${offer.size} ${offer.mode}. Accept within ${offer.seconds} seconds.`, seconds: offer.seconds });
    }
  }

  function form(groupId, size) {
    const at = now();
    if (poll.searched(size, at)) return false;
    if (size > 1 && q.roomCount.get(groupId).n + 2 > maxRooms) return false;
    const rows = waiting.all(size);
    const teams = matchTeams(rows, size, at);
    if (!teams) {
      poll.noMatch(size, nextWidening(rows, at));
      return false;
    }
    const id = randomUUID(), a = 'com-' + randomUUID(), b = 'com-' + randomUUID();
    db.prepare(`INSERT INTO com_matches (id,group_id,size,created,room_a,room_b) VALUES (?,?,?,?,?,?)`)
      .run(id, groupId, size, now(), a, b);
    ready.begin(id);
    for (const [i, members] of teams.entries()) {
      members.forEach((p, index) => assign.run(id, i ? 'B' : 'A', Number(index === 0), p.user_id));
    }
    staff.write('found', { match: id, size, players: roster.all(id).map(brief) });
    found.push(id);
    return false;
  }

  function activate(game) {
    const { id, size, group_id: groupId } = game;
    if (size > 1 && q.roomCount.get(groupId).n + 2 > maxRooms) {
      logCancelled(id, 'rooms');
      dropMatch.run(id);
      return false;
    }
    db.prepare('UPDATE com_matches SET created=? WHERE id=?').run(now(), id);
    createChat.run(id, groupId, now());
    if (size > 1) {
      for (const [side, room] of [['Coalition', game.room_a], ['The Breach', game.room_b]]) {
        q.insertRoom.run(room, groupId, `${size}v${size} · ${side} · ${id.slice(0, 4)}`, now(), groupId);
        q.setRoomLimit.run(size, room);
        q.setRoomAccess.run('', room);
      }
    }
    hosts.begin(id);
    staff.write('opened', { match: id, size, ...ready.status(game), players: roster.all(id).map(brief) });
    return true;
  }

  // `cheater`: the Critical Ops id of the player the game banned for hacking, when that's what closed it.
  function complete(id, final, failed = false, missing = null, cheater = null) {
    const closed = [];
    transaction(() => {
      const game = match.get(id);
      if (!game || !hosts.host(id)) return;
      const people = roster.all(id);
      const full = people.length === 2 * game.size;
      const inTime = full && now() - game.created < gameLifetime;
      const result = inTime ? readResult(final, people) : null;
      const left = inTime ? hosts.walkedOut(id, final, people) : null;
      const leavers = inTime ? hosts.leavers(id, final, people) : undefined;
      if (left) return finish(game, closed, { winner: left === 'A' ? 'B' : 'A', left, leavers, result: result ?? hosts.tally(id, people) });
      const banned = people.find(p => p.game_id === cheater)?.id;
      if (banned && !result) return finish(game, closed, { cause: 'hacking', cheater: banned });
      finish(game, closed, { winner: result?.winner, result, failed, leavers, missing: full ? missing : null });
    });
    notify(closed);
  }

  // `cause`: why it ended without a winner, when the rest doesn't tell (staff closed it, a ban, out of time).
  // `left`: the team that walked out before the end. It loses double what the defeat would have cost, and can't
  // queue for a while; the winners get what the win is worth. How well anyone played doesn't count then.
  // `leavers`: who left a 5v5 by themselves and never came back. They get no Elo for a win, lose double for a defeat, and
  // can't queue for a while either.
  // `cheater`: who was banned for cheating, which closed it. The others are told that it was a cheater, never who.
  function finish(game, closed, { winner = 'void', result = null, failed = false, missing = null, left = null, cause = null, cheater = null, leavers = null } = {}) {
    const people = roster.all(game.id).map(p => ({ ...p, ...terms(p), short: (!p.party && shortShare(hosts.shorthanded(game.id, p))) || undefined,
      leaver: (winner !== 'void' && p.team !== left && leavers?.has(p.id)) || undefined }));
    const why = winner !== 'void' ? 'won' : cause === 'expired' && people.length !== game.size * 2 ? 'left' : cause ?? (failed ? 'failed' : missing?.size ? 'missed'
      : closeVote(game).passed ? 'vote' : 'unrated');
    const hosted = hosts.host(game.id);
    if (hosted?.host_id) hosts.scheduleClose(hosted.host_id);
    let delta = 0;
    if (winner !== 'void') {
      if (people.length !== game.size * 2) fail(409, 'A player left. This match can’t be rated.');
      const difference = people.reduce((sum, p) => sum + (p.team === winner ? 1 : -1) * p.rating, 0) / game.size;
      delta = winValue(difference);
    }
    const adjustments = left ? null : result && performanceElo(result.stats, delta);
    const changes = delta ? eloChanges(people, { winner, value: delta, left: Boolean(left) }) : people.map(() => 0);
    // What being players short made of that, for the recap.
    const even = delta ? eloChanges(people.map(p => ({ ...p, short: 0 })), { winner, value: delta, left: Boolean(left) }) : changes;
    const shortBonus = changes.map((n, i) => n - even[i]);
    const ended = now();
    const { map, mode } = ready.status(game);
    const legendsBefore = legends(people, game.size);
    // Materialize the final roster before deleting the live match. Only a
    // participant's pending result needs the full board. History, missions
    // and public profiles keep their original, per-player summary.
    const scoreboard = people.map((p, index) => {
      const win = p.team === winner;
      const missed = missing?.has(p.game_id) === true;
      const walked = p.team === left || p.leaver === true;
      if (missed) changes[index] = -100;
      const rating = Math.max(0, p.rating + (p.leaver ? changes[index] : withPerformance(changes[index], adjustments?.get(p.game_id))));
      if (missed || walked) {
        const until = suspend(p.id, ended, walked);
        staff.write('missed', { match: game.id, size: game.size, target: p.id, until, ...(walked && { left: true }) });
      }
      if (delta || missed) save.run(p.id, game.size, rating, Number(win), Number(!win && !missed));
      return { id: p.id, username: p.username, gameName: p.game_name, team: p.team,
        rating, delta: rating - p.rating, ...result?.stats.get(p.game_id) };
    });
    const legendsAfter = legends(scoreboard, game.size);
    for (const [index, p] of people.entries()) {
      if (failed) saveNotice.run(p.id, game.id, game.size, ended);
      parties.pulse(p.id);
      const { rating, delta: change } = scoreboard[index];
      const outcome = failed ? 'failed' : missing?.has(p.game_id) ? 'missed' : !delta ? 'void' : p.team === winner ? 'win' : 'loss';
      const summary = { size: game.size, map, outcome, rating, delta: change,
        // Before and after it. The Elo doesn't tell, and the leaderboard moves on.
        ...((legendsBefore.has(p.id) || legendsAfter.has(p.id)) && { legend: [legendsBefore.has(p.id), legendsAfter.has(p.id)] }),
        ...(why === 'staff' && { staff: true }), ...(cheater && cheater !== p.id && { cheater: true }), ...(left && { left: true }), ...(p.leaver && { leaver: true }), scores: result?.scores ?? [], ...(result?.rounds && { rounds: result.rounds }), ...result?.stats.get(p.game_id) };
      if (!failed && (delta || game.lobby)) missions.record(p.id, game.id, ended,
        { ...summary, mode, team:p.team, firstTeam:result?.firstTeam });
      if (delta || hosted || game.lobby) {
        hosts.record(p.id, { ...summary, matchId: game.id, ended, mode, team: p.team,
          ...(adjustments && !p.leaver && { performance: rating - Math.max(0, p.rating + changes[index]) }),
          ...(outcome === 'win' && p.boost && !p.leaver && { boost: p.boost }),
          ...(shortBonus[index] && { shortBonus: shortBonus[index] }),
          ...(delta && { scoreboard, firstTeam: result?.firstTeam }) });
      }
    }
    staff.write('ended', { match: game.id, size: game.size, why, map, mode, since: game.created,
      ...(winner !== 'void' && { winner }), ...(left && { left }), ...(cheater && { cheater }), scores: result?.scores ?? [], firstTeam: result?.firstTeam, rounds: result?.rounds ?? undefined,
      players: scoreboard.map(({ username, gameName, ...p }, index) => ({ ...p, party: people[index].party, boost: people[index].boost, short: people[index].short, leaver: people[index].leaver })) });
    dropMatch.run(game.id);
    dropChat.run(game.id);
    const rooms = game.size === 1 ? [] : [game.room_a, game.room_b];
    for (const room of rooms) q.deleteRoom.run(room);
    closed.push({ id: game.id, rooms });
  }

  // Never perform LiveKit work inside a transaction. Room ids are unique per match.
  function notify(closed) {
    if (!closed.length) return;
    groupChanged(config.group_id);
    for (const { id, rooms } of closed) {
      chat.forgetChannel(id);
      for (const room of rooms) closeRoom(room);
    }
  }
  function syncPartyRooms() {
    for (const room of transaction(() => parties.syncRooms(config.group_id))) closeRoom(room);
  }
  function advanceReady() {
    const due = ready.overdue();
    if (!due.length) return;
    let activated = false;
    transaction(() => {
      for (const game of due) if (ready.expire(game)) activated = true;
    });
    if (activated) {
      groupChanged(config.group_id);
      void hosts.tick();
    }
  }
  const clock = setInterval(() => {
    if (db.isOpen === false) return clearInterval(clock);
    try { advanceReady(); } catch (e) { console.error('COM ready check:', e.message); }
  }, 1000);
  clock.unref();

  function clean() {
    const at = now();
    if (!config || !poll.due(at)) return;
    dropStale.run(at - queueLease, at - searchLimit);
    parties.clean();
    syncPartyRooms();
    advanceReady();
    const stale = expired.all(at - gameLifetime, at - lobbyLifetime);
    if (stale.length) {
      const closed = [];
      transaction(() => { for (const game of stale) finish(game, closed, { cause: 'expired' }); });
      notify(closed);
    }
    staff.prune();
    poll.swept(at);
  }
  const expiry = setInterval(() => {
    if (db.isOpen === false) return clearInterval(expiry);
    try { clean(); } catch (e) { console.error('COM cleanup:', e.message); }
  }, 30_000);
  expiry.unref();

  // Only invalidate the affected profile in a mounted lineup. Keep the actual
  // style (including any hidden style) behind the normal profile permissions.
  const appearance = db.prepare(`SELECT u.card_style, u.banner_color, u.keep_banner_effect, b.updated_at,
      l.user_id AS own, l.card_style AS com_style, l.keep_banner_effect AS com_keep, c.banner AS com_banner
    FROM users u LEFT JOIN banners b ON b.user_id=u.id LEFT JOIN com_looks l ON l.user_id=u.id
      LEFT JOIN com_banners c ON c.user_id=u.id WHERE u.id=?`);
  const versionSalt = randomUUID();
  function appearanceVersions(id, status) {
    const ids = new Set([id, ...status.party.map(p => p.id), ...status.pending.map(p => p.id)]);
    return Object.fromEntries([...ids].map(uid => {
      const row = appearance.get(uid);
      const token = createHash('sha256').update(versionSalt + uid + JSON.stringify(row)).digest('base64url');
      return [uid, token.slice(0, 16)];
    }));
  }

  function state(id, group) {
    const me = player.get(id);
    const roomNotice = notice.get(id);
    const role = admin.role(group, id);
    const { numbers, liveMatches } = poll.aggregate('counts', () => ({
      numbers: counts.all(), liveMatches: live.get(config.group_id).n,
    }));
    const queues = ranks(id).map(r => ({ ...r, waiting: numbers.find(n => n.size === r.size)?.n ?? 0 }));
    // 2255 already disables search when readyCheck is false. Later builds
    // can also explain why, without treating a pause as a player timeout.
    const paused = Boolean(setup.get().paused);
    const partyChatId = parties.chatId(id), gifts = christmas.status(id);
    const common = { partyChatId, partyUnread: partyChatId ? chat.unreadIn(partyChatId, id) : 0, partyVoiceId: parties.roomId(id), queues, roomNotice, isAdmin: role === 'admin', isStaff: role === 'staff', canReview: reviewer(group, id), paused, readyCheck: !paused, boost: boosts.running(), ...(gifts && { christmas: gifts }) };
    if (!me?.match_id) {
      const elapsed = me && now() - me.started;
      const status = parties.status(id);
      const account = hosts.status(id), restriction = admin.active(id) ?? null;
      let timeout = cooldown(id, restriction), timeoutPlayer;
      // Without a reason, their own timeout is for a game they missed (com_penalties).
      const timeoutReason = restriction && restriction.until >= (penalty.get(id)?.until ?? 0) ? restriction.reason : undefined;
      const party = status.party.map(p => {
        if (p.id === id) return { ...p, gameName: account.gameName, ranks: queues };
        const theirs = cooldown(p.id);
        if (theirs > timeout) [timeout, timeoutPlayer] = [theirs, p.id];
        return { ...p, gameName: hosts.account(p.id)?.name ?? null, ranks: ranks(p.id) };
      });
      // What a party member's timeout is for stays between them and staff.
      const fill = me && poll.fill(me.size, now(), () => {
        const rows = waiting.all(me.size);
        return { until: nextWidening(rows, now()), value: matchFill(rows, me.size, now()) };
      })[me.leader];
      return { ...common, ...(timeoutPlayer ? { timeoutPlayer } : { timeoutReason }), cooldown: timeout,
        ...account, ...status, party, appearanceVersions: appearanceVersions(id, status), liveMatches, queued: me?.size ?? null,
        ...(me && { secondsLeft: Math.ceil((searchLimit - elapsed) / 1000), range: spread(elapsed), fill }) };
    }
    const game = match.get(me.match_id);
    const selection = ready.status(game, id);
    if (selection.offer) return { ...common, ...selection };
    const room = q.room.get(me.team === 'A' ? game.room_a : game.room_b);
    const host = hosts.host(game.id);
    const attendance = hosts.attendance(game.id);
    return { ...common, match: { ...selection,
      closeVote: host && attendance.full ? null : closeVote(game,id),
      chatId: game.id, joinSeconds: attendance.seconds, walkout: hosts.walkout(game.id),
      autoHost: Boolean(host), started: Boolean(host?.started), scores: JSON.parse(host?.scores ?? '[]'),
      id: game.id, size: game.size, team: me.team, captain: Boolean(me.captain),
      players: roster.all(game.id).map(p => ({ id: p.id, username: p.username, team: p.team,
        gameName: p.game_name, joined: attendance.joined(p.game_id), captain: Boolean(p.captain) })),
      room: room ? { id: room.id, name: room.name } : null, lobby: game.lobby, password: game.password,
      voteA: game.vote_a, voteB: game.vote_b,
    } };
  }

  // Each open report has a private channel for its reporter and COM staff. The
  // reported player never sees it, even as staff. Closing hides the channel but
  // keeps the conversation as a record.
  db.exec(`CREATE TABLE IF NOT EXISTS com_reports (
    id INTEGER PRIMARY KEY AUTOINCREMENT, group_id TEXT NOT NULL REFERENCES groups(id) ON DELETE CASCADE,
    reporter TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    target TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    game TEXT NOT NULL, context TEXT NOT NULL, proof TEXT NOT NULL, created INTEGER NOT NULL,
    closed_by TEXT, UNIQUE(group_id,reporter,target,game)
  );
  CREATE INDEX IF NOT EXISTS com_reports_open ON com_reports(group_id,closed_by,id);`);
  if (!db.prepare('PRAGMA table_info(com_reports)').all().some(c => c.name === 'chat_id')) {
    db.exec('ALTER TABLE com_reports ADD COLUMN chat_id TEXT');
  }
  // What they did (offences in com-admin.mjs, or 'other'). Null from apps that don't ask yet.
  if (!db.prepare('PRAGMA table_info(com_reports)').all().some(c => c.name === 'reason')) {
    db.exec('ALTER TABLE com_reports ADD COLUMN reason TEXT');
  }
  // Deleting either account removes the report, so its channel has to go too.
  db.exec(`CREATE UNIQUE INDEX IF NOT EXISTS com_reports_chat ON com_reports(chat_id);
    CREATE TRIGGER IF NOT EXISTS com_report_drop_chat AFTER DELETE ON com_reports
    BEGIN
      DELETE FROM channels WHERE id=OLD.chat_id AND kind='com-report';
    END;`);
  const createReportChat = db.prepare(`INSERT INTO channels(id,group_id,name,created_at,kind,view_roles,category_id,position)
    VALUES (?,?,?,?,'com-report','',?,?)`);
  const ticketChannel = db.prepare("SELECT category_id,position FROM channels WHERE group_id=? AND kind='com-ticket'");
  const reportOf = db.prepare('SELECT reporter,target FROM com_reports WHERE chat_id=? AND closed_by IS NULL');
  const reportChat = db.prepare(`SELECT r.reporter,r.target,r.game,r.context,r.reason,t.username,u.username reportedBy FROM com_reports r
    JOIN users t ON t.id=r.target JOIN users u ON u.id=r.reporter WHERE r.chat_id=?`);
  const gameOf = db.prepare('SELECT match_id,ended,summary FROM com_history WHERE user_id=? AND match_id=?');
  function seesReport(chatId, id) {
    const r = reportOf.get(chatId);
    return Boolean(r) && (r.reporter === id || (r.target !== id && reviewer(q.group.get(config.group_id), id)));
  }
  function openReportChat(id) {
    const r = db.prepare(`SELECT r.*,u.username FROM com_reports r JOIN users u ON u.id=r.target WHERE r.id=?`).get(id);
    const chatId = randomUUID(), place = ticketChannel.get(r.group_id);
    const game = JSON.parse(r.context);
    createReportChat.run(chatId, r.group_id, 'report-' + id, now(), place?.category_id ?? null, (place?.position ?? 0) + id);
    db.prepare('UPDATE com_reports SET chat_id=? WHERE id=?').run(chatId, id);
    // The report opens the conversation, in the reporter's name.
    db.prepare('INSERT INTO messages(id,channel_id,user_id,text,created_at) VALUES (?,?,?,?,?)').run(randomUUID(), chatId, r.reporter,
      `Report: ${[r.username, offences[r.reason]?.name].filter(Boolean).join(' · ')}\n${[`${game.size}v${game.size}`, game.map].filter(Boolean).join(' · ')}\n\n${r.proof}`, now());
    return chatId;
  }
  // Reports from before they had a channel.
  if (config) transaction(() => {
    for (const { id } of db.prepare('SELECT id FROM com_reports WHERE closed_by IS NULL AND chat_id IS NULL ORDER BY id').all()) {
      openReportChat(id);
    }
  });
  const reviewer = (group,id) => Boolean(admin.role(group,id)) || canBan(group,id);
  // The rated games two people were both in. Team killing or going AFK is mostly for teammates to report.
  const shared = db.prepare(`SELECT a.match_id id,a.ended at,json_extract(a.summary,'$.size') size,
    json_extract(a.summary,'$.map') map FROM com_history a JOIN com_history b ON b.match_id=a.match_id
    WHERE a.user_id=? AND b.user_id=? AND a.match_id!='legacy'
    AND json_extract(a.summary,'$.outcome') IN ('win','loss')
    AND json_extract(b.summary,'$.outcome') IN ('win','loss')
    ORDER BY a.ended DESC LIMIT 20`);
  function encounters(actor,target) {
    const games = shared.all(actor,target);
    const a = player.get(actor), b = player.get(target);
    if (a?.match_id && a.match_id === b?.match_id) {
      const game = match.get(a.match_id);
      games.unshift({ id:game.id, at:game.created, size:game.size, map:ready.status(game).map });
    }
    return games;
  }

  // Out of the chat and, if they were listening in, both teams' voice.
  function stopWatching(game, id) {
    if (!staff.unwatch(game.id, id)) return false;
    chat.postNotice(game.id, id, 'leave', `${nameOf(q.userById.get(id).username)} (COM staff) left the chat.`);
    if (game.size > 1) leaveRooms([game.room_a, game.room_b], id);
    return true;
  }
  const liveGames = db.prepare('SELECT * FROM com_matches ORDER BY created DESC, rowid DESC');
  const searching = db.prepare(`SELECT p.user_id id, u.username, a.name gameName, p.size, p.leader, p.started, coalesce(r.rating,1000) rating
    FROM com_players p JOIN users u ON u.id=p.user_id LEFT JOIN com_accounts a ON a.user_id=p.user_id
    LEFT JOIN com_ratings r ON r.user_id=p.user_id AND r.size=p.size WHERE p.match_id IS NULL ORDER BY p.started, p.rowid`);
  const restricted = db.prepare(`SELECT u.id, u.username, max(x.until) until, max(x.reason) reason FROM (
      SELECT user_id, until, reason FROM com_timeouts UNION ALL SELECT user_id, until, NULL FROM com_penalties) x
    JOIN users u ON u.id=x.user_id WHERE x.until>? GROUP BY u.id ORDER BY until`);
  // Everything staff see about the games right now. The Critical Ops password stays with the players: an extra
  // person in that room makes the result unreadable and voids the game (readResult).
  function overview(id, group) {
    const parties = new Map();
    for (const { leader, size, started, ...p } of searching.all()) {
      if (!parties.has(leader)) parties.set(leader, { size, started, range: spread(now() - started), players: [] });
      parties.get(leader).players.push(p);
    }
    const games = liveGames.all().map(game => {
      const { offer, map, mode } = ready.status(game);
      const host = hosts.host(game.id), attendance = hosts.attendance(game.id);
      const ballots = offer && new Map(ready.ballots(game.id).map(b => [b.user_id, b.choice]));
      const { a, b, needed } = closeVote(game);
      const rooms = game.size === 1 || offer ? [] : [['A', game.room_a], ['B', game.room_b]];
      return { id: game.id, size: game.size, created: game.created, map, mode: mode ?? offer?.mode,
        stage: offer ? offer.maps.length ? 'maps' : 'ready' : !game.lobby ? 'room' : host && !attendance.full ? 'joining' : 'playing',
        seconds: offer?.seconds ?? attendance.seconds, maps: offer?.maps ?? [], lobby: game.lobby,
        scores: JSON.parse(host?.scores ?? '[]'), votes: { a, b, needed }, voteA: game.vote_a, voteB: game.vote_b,
        rooms: rooms.map(([team, room]) => ({ team, id: room, name: q.room.get(room)?.name })).filter(r => r.name),
        watchers: staff.watchers(game.id), watching: staff.watching(game.id, id), playing: player.get(id)?.match_id === game.id,
        players: roster.all(game.id).map(p => ({ ...brief(p), username: p.username, gameName: p.game_name, captain: Boolean(p.captain),
          ...(offer ? { accepted: ballots.has(p.id), vote: ballots.get(p.id) } : { joined: attendance.joined(p.game_id) }) })) };
    });
    return { games, queue: [...parties.values()], timeouts: restricted.all(now()), day: staff.day(), now: now(),
      paused: Boolean(setup.get().paused), canClose: admin.role(group, id) === 'admin',
      boost: boosts.running(), canBoost: admin.role(group, id) != null };
  }
  // Staff in a match's chat or voice, only while they are still staff.
  const isStaff = id => {
    const group = config && q.group.get(config.group_id);
    return Boolean(group && q.member.get(group.id, id) && reviewer(group, id));
  };
  const roomGame = db.prepare('SELECT id FROM com_matches WHERE room_a=? OR room_b=?');
  const staffIn = (room, id) => {
    const game = room.kind === 'com-chat-match' ? room.id : roomGame.get(room.id, room.id)?.id;
    return Boolean(game && staff.watching(game, id) && isStaff(id));
  };

  // Everyone someone can report from the ticket channel: the other players in their
  // latest rated games and the one they're in, without what they reported already.
  const recentPlayers = db.prepare(`SELECT b.user_id,u.username,a.match_id id,a.ended at,
    json_extract(a.summary,'$.size') size,json_extract(a.summary,'$.map') map
    FROM (SELECT * FROM com_history WHERE user_id=? AND match_id!='legacy'
      AND json_extract(summary,'$.outcome') IN ('win','loss') ORDER BY ended DESC,rowid DESC LIMIT 20) a
    JOIN com_history b ON b.match_id=a.match_id AND b.user_id!=a.user_id JOIN users u ON u.id=b.user_id
    WHERE json_extract(b.summary,'$.outcome') IN ('win','loss')
    ORDER BY a.ended DESC,a.match_id,u.username`);
  const reported = db.prepare('SELECT target,game FROM com_reports WHERE group_id=? AND reporter=?');
  function reportable(id) {
    const rows = recentPlayers.all(id), me = player.get(id);
    if (me?.match_id && !ready.pending(me.match_id)) {
      const game = match.get(me.match_id);
      rows.unshift(...roster.all(game.id).filter(p => p.id !== id).map(p => ({ user_id:p.id, username:p.username,
        id:game.id, at:game.created, size:game.size, map:ready.status(game).map })));
    }
    const done = new Set(reported.all(config.group_id, id).map(r => r.target + ' ' + r.game));
    const people = new Map();
    for (const { user_id, username, ...game } of rows) {
      if (done.has(user_id + ' ' + game.id)) continue;
      if (!people.has(user_id)) people.set(user_id, { id:user_id, username, games:[] });
      people.get(user_id).games.push(game);
    }
    return [...people.values()];
  }

  // What your friends are doing in COM. Someone who looks offline to you (their own
  // choice, or because they blocked or restricted you) never shows a queue, party or match.
  const doing = db.prepare(`SELECT p.size, p.match_id, p.team, (SELECT count(*) FROM com_party c WHERE c.leader=party.leader) party
    FROM members m LEFT JOIN com_players p ON p.user_id=m.user_id LEFT JOIN com_party party ON party.user_id=m.user_id
    WHERE m.group_id=? AND m.user_id=?`);
  function friends(id) {
    return q.friendsOf.all(id).map(row => {
      const { username, status } = withStatus(row, id);
      const com = doing.get(config.group_id, row.id);
      const friend = { id: row.id, username, status, member: Boolean(com) };
      if (!com || status === 'offline') return friend;
      // Until everyone accepts and the map is chosen, a found match can still fall through.
      if (com.match_id && !ready.pending(com.match_id)) {
        const score = hosts.score(com.match_id, com.team);
        return { ...friend, activity: 'match', size: com.size, ...(score && { score }) };
      }
      if (com.size) return { ...friend, activity: 'queue', size: com.size };
      return com.party ? { ...friend, activity: 'party', party: com.party } : friend;
    });
  }

  function routes(app, { auth, route, limiter, memberGroup }) {
    function check(req, send = false) {
      const group = memberGroup(req);
      if (group.id !== config?.group_id) fail(404, 'COM is unavailable here.');
      chat.channelFor(req, config.channel_id, { send });
      return group;
    }
    app.post('/api/groups/:groupId/com/reports', auth, limiter(12, 60e3, req => req.user.id), route(req => {
      const group = check(req), actor = req.user.id;
      const { target, game, proof, reason = null } = req.body ?? {};
      if (typeof target !== 'string' || target === actor || typeof proof !== 'string' ||
          !proof.trim() || proof.length > 2000 || typeof game !== 'string' ||
          (reason !== null && reason !== 'other' && !Object.hasOwn(offences, reason))) fail(400, 'Invalid report.');
      const encounter = encounters(actor,target).find(g => g.id === game);
      if (!encounter) fail(403, 'Choose a player from your match.');
      const chatId = transaction(() => {
        const result = db.prepare(`INSERT INTO com_reports(group_id,reporter,target,game,context,proof,created,reason)
          VALUES (?,?,?,?,?,?,?,?) ON CONFLICT(group_id,reporter,target,game) DO NOTHING`)
          .run(group.id,actor,target,game,JSON.stringify(encounter),proof.trim(),now(),reason);
        if (!result.changes) fail(409, 'Already reported.');
        return openReportChat(Number(result.lastInsertRowid));
      });
      staff.write('report', { match: game, size: encounter.size, actor, target, reason: reason ?? undefined });
      groupChanged(group.id);
      return { ok:true, chatId };
    }));
    // What a report's channel is about: the reported player and how their game went. Only for who sees the channel.
    app.get('/api/groups/:groupId/com/reports/:chatId', auth, limiter(60, 60e3, req => req.user.id), route(req => {
      const group = check(req), viewer = req.user.id, { chatId } = req.params;
      if (!seesReport(chatId, viewer)) fail(404, 'COM report unavailable.');
      const r = reportChat.get(chatId), played = gameOf.get(r.target, r.game), live = Boolean(match.get(r.game));
      return { target: { id: r.target, username: r.username, gameName: hosts.account(r.target)?.name ?? null },
        reporter: { id: r.reporter, username: r.reportedBy }, game: JSON.parse(r.context),
        // Reported during the game: its stats come once it's over.
        live, reason: r.reason,
        // COM admins change its result or void it from here.
        canCorrect: !live && admin.role(group, viewer) === 'admin' && results.known(r.game)
          && (group.owner_id === viewer || !results.playedIn(r.game, viewer)),
        result: played ? publicGame(played, viewer, group.id, r.target) : null };
    }));
    app.get('/api/groups/:groupId/com/opponents', auth, limiter(45, 60e3, req => req.user.id), route(req => {
      check(req);
      return { opponents: reportable(req.user.id) };
    }));
    app.get('/api/groups/:groupId/com/friends', auth, limiter(60, 60e3, req => req.user.id), route(req => {
      check(req);
      clean();
      return { friends: friends(req.user.id) };
    }));
    app.post('/api/groups/:groupId/com/tickets', auth, route(req => {
      const group = check(req), actor = req.user.id;
      const review = reviewer(group,actor);
      const { close, before } = req.body ?? {};
      if (close != null) {
        if (!review) fail(403, 'Staff only.');
        if (!Number.isSafeInteger(close)) fail(400, 'Invalid ticket.');
        const closed = db.prepare(`UPDATE com_reports SET closed_by=? WHERE group_id=? AND id=? AND closed_by IS NULL
          AND target!=? RETURNING chat_id, target, game`).get(actor,group.id,close,actor);
        if (closed) {
          staff.write('reportClosed', { match: closed.game, actor, target: closed.target });
          chat.changed(closed.chat_id);
          groupChanged(group.id);
        }
      }
      if (before != null && !Number.isSafeInteger(before)) fail(400, 'Invalid page.');
      // Staff review every open report, except one about themselves. Everyone
      // else only gets their own, closed ones included.
      const rows = db.prepare(`SELECT r.id,r.target,t.username,u.username reporter,r.context,r.reason,r.proof,r.created,
          r.chat_id chatId,r.closed_by IS NOT NULL closed
        FROM com_reports r JOIN users t ON t.id=r.target JOIN users u ON u.id=r.reporter
        WHERE r.group_id=? AND ${review ? 'r.closed_by IS NULL AND r.target!=?' : 'r.reporter=?'} AND r.id<? ORDER BY r.id DESC LIMIT 50`)
        .all(group.id,actor,before ?? Number.MAX_SAFE_INTEGER);
      return { tickets:rows.map(({context,closed,chatId,...row}) =>
        ({...row,game:JSON.parse(context),closed:Boolean(closed),...(!closed && { chatId })})) };
    }));
    app.post('/api/groups/:groupId/com/admin', auth, limiter(45, 60e3, req => req.user.id), route(async req => {
      const group = check(req);
      const closed = [], body = req.body ?? {};
      const response = transaction(() => admin.act(group, req.user.id, body, closed));
      notify(closed);
      if (response.applied && body.action === 'revoke' && !reviewer(group, body.target)) {
        for (const game of staff.watched(body.target)) stopWatching(game, body.target);
        groupChanged(group.id);
      }
      if (closed.length) void hosts.tick();
      if (response.applied && body.action === 'ban') await onComBan(group, body.target, req, body.reason);
      return response;
    }));
    function staffOnly(req) {
      const group = check(req);
      if (!reviewer(group, req.user.id)) fail(403, 'Staff only.');
      return group;
    }
    app.get('/api/groups/:groupId/com/staff', auth, limiter(60, 60e3, req => req.user.id), route(req => {
      const group = staffOnly(req);
      clean();
      return overview(req.user.id, group);
    }));
    app.get('/api/groups/:groupId/com/staff/log', auth, limiter(90, 60e3, req => req.user.id), route(req => {
      const group = staffOnly(req);
      const { topic, search, match: game } = req.query;
      const before = req.query.before == null ? null : Number(req.query.before);
      if (before != null && !Number.isSafeInteger(before)) fail(400, 'Invalid page.');
      if (topic != null && !['all', 'game', 'staff', 'player'].includes(topic)) fail(400, 'Invalid page.');
      for (const value of [search, game]) if (value != null && (typeof value !== 'string' || value.length > 64)) fail(400, 'Invalid page.');
      return { ...staff.read(req.user.id, { before, topic, search: search?.trim(), match: game }),
        canCorrect: admin.role(group, req.user.id) === 'admin' };
    }));
    // The result of a game that's over. Only its id: the game as it stands. With a result: what that would change,
    // then the same again with `confirm` to set it. With `void` instead of a result: nobody won or lost it.
    app.post('/api/groups/:groupId/com/staff/result', auth, limiter(45, 60e3, req => req.user.id), route(req => {
      const group = staffOnly(req), id = req.user.id, body = req.body ?? {};
      if (admin.role(group, id) !== 'admin') fail(403, 'Only COM admins can change a result.');
      return transaction(() => {
        if (group.owner_id !== id && results.playedIn(body.matchId, id)) fail(403, 'You can’t change a game you played in.');
        if (body.void === true) return admin.voidGame(group, id, body);
        return body.winner === undefined ? results.read(body.matchId) : results.correct(group, id, body);
      });
    }));
    app.post('/api/groups/:groupId/com/staff', auth, limiter(45, 60e3, req => req.user.id), route(req => {
      const group = staffOnly(req), id = req.user.id;
      const { action, matchId, reason, note } = req.body ?? {};
      if (action === 'boost' || action === 'endBoost') {
        if (!admin.role(group, id)) fail(403, 'Staff only.');
        transaction(() => {
          if (action === 'boost') {
            boosts.start(req.body);
            const { elo, xp, minutes } = req.body;
            staff.write('boost', { actor: id, elo, xp, minutes });
          } else if (boosts.stop()) staff.write('endBoost', { actor: id });
        });
        groupChanged(group.id);
        return overview(id, group);
      }
      const game = typeof matchId === 'string' ? match.get(matchId) : null;
      if (!game) fail(409, 'This match has ended.');
      const playing = player.get(id)?.match_id === game.id;
      const about = { match: game.id, size: game.size, actor: id };
      if (action === 'join') {
        if (playing || ready.pending(game.id)) fail(409, 'That game’s chat isn’t open to you as staff.');
        const joined = transaction(() => {
          if (!staff.watch(game.id, id)) return false;
          staff.write('watch', about);
          return true;
        });
        if (joined) {
          chat.postNotice(game.id, id, 'join', `${nameOf(req.user.username)} (COM staff) joined the chat.`);
          groupChanged(group.id);
        }
      } else if (action === 'leave') {
        if (stopWatching(game, id)) {
          staff.write('unwatch', about);
          groupChanged(group.id);
        }
      } else if (action === 'close') {
        if (admin.role(group, id) !== 'admin') fail(403, 'Only COM admins can close a game.');
        if (playing && group.owner_id !== id) fail(403, 'You can’t close a game you’re playing in.');
        if (!admin.reasons.includes(reason)) fail(400, 'Choose a valid COM action.');
        if (note != null && (typeof note !== 'string' || note.length > 200)) fail(400, 'Choose a valid COM action.');
        const closed = [], pending = ready.pending(game.id);
        transaction(() => {
          staff.write('close', { ...about, reason, note: note?.trim() || undefined, people: roster.all(game.id).map(p => p.id) });
          if (pending) {
            logCancelled(game.id, 'staff', id);
            for (const p of roster.all(game.id)) parties.pulse(p.id);
            dropMatch.run(game.id);
          } else finish(game, closed, { cause: 'staff' });
        });
        if (pending) groupChanged(group.id);
        notify(closed);
        void hosts.tick();
      } else fail(400, 'Choose a valid COM action.');
      return overview(id, group);
    }));
    async function missionResponse(req, body) {
      // Only a long initial history or a reversal needs multiple batches.
      // Yield between transactions, recheck access, then verify the final
      // progress and any claim together without an intervening await.
      for (;;) {
        check(req);
        const result = transaction(() => missions.read(req.user.id, body, Number(req.query.v) || 1));
        if (result) return result;
        await yieldToLoop();
      }
    }
    app.get('/api/groups/:groupId/com/missions', auth, limiter(45, 60e3, req => req.user.id),
      route(req => missionResponse(req)));
    app.post('/api/groups/:groupId/com/missions', auth, limiter(30, 60e3, req => req.user.id),
      route(req => missionResponse(req, req.body ?? {})));
    // Your player card's own style in COM: a style (null for the plain card), or { same: true } to follow your profile.
    app.put('/api/groups/:groupId/com/card', auth, limiter(120, 3600e3, req => req.user.id), route(req => {
      check(req);
      if (req.body?.same === true) clearLook.run(req.user.id);
      else setLook.run(req.user.id, ...cardChoice(req));
      return { comCard: comCard(req.user.id) };
    }));
    // The banner over your COM profile: one you collected, or the one of a card that's yours. Null leaves it to the
    // app, which goes by the card you wear.
    app.put('/api/groups/:groupId/com/banner', auth, limiter(120, 3600e3, req => req.user.id), route(req => {
      check(req);
      const banner = req.body?.banner;
      if (banner === null) clearBanner.run(req.user.id);
      else {
        if (typeof banner !== 'string' || !(comBanners.includes(banner) || isComCard(banner) || knownCardStyle(banner))) {
          fail(400, 'Unknown banner.');
        }
        if (!bannerShown(req.user.id, banner)) {
          fail(403, christmasBanners.includes(banner) ? 'You don’t have this banner.'
            : isComCard(banner) ? 'Earn its COM card first.' : 'Get its card first.');
        }
        setBanner.run(req.user.id, banner);
      }
      return { comBanner: comBanner(req.user.id) };
    }));
    app.get('/api/groups/:groupId/com/profiles/:userId', auth, limiter(60, 60e3, req => req.user.id), route(req => {
      const group = check(req);
      const id = req.params.userId, viewer = req.user.id;
      if (!q.member.get(group.id, id) || hidesFrom(id, viewer) || hidesFrom(viewer, id)) {
        fail(404, 'COM profile unavailable.');
      }
      const historyId = historyChannel.get(group.id)?.id;
      const rankId = rankChannel.get(group.id)?.id;
      const ranked = rankId && chat.canView(rankId, group.id, viewer);
      const recent = [];
      if (historyId && chat.canView(historyId, group.id, viewer)) {
        for (const row of history.all(id)) {
          if (['win','loss'].includes(JSON.parse(row.summary).outcome)) recent.push(publicGame(row, viewer, group.id));
        }
      }
      const queues = ranks(id).map(r => ({ ...r, place: ranked && r.wins+r.losses > 0
        ? place(group.id, id, r) : null }));
      const games = viewer === id ? [] : encounters(viewer,id);
      const gifts = viewer === id && christmas.status(id);
      return { queues, gameName: hosts.account(id)?.name ?? null, history:recent,
        ...(games.length && { encounters:games }), ...(gifts && { christmas:gifts }) };
    }));
    app.get('/api/groups/:groupId/com/history', auth, route(req => {
      const group = check(req);
      const channel = historyChannel.get(group.id);
      if (!channel) fail(404, 'COM is unavailable here.');
      chat.channelFor(req, channel.id);
      return { history: history.all(req.user.id).map(row => {
        const game = JSON.parse(row.summary);
        return { ...game, ...recap(row, game, req.user.id, group.id), ended:row.ended };
      }) };
    }));
    app.get('/api/groups/:groupId/com/ranks/:size', auth, route(req => {
      const group = check(req);
      const channel = rankChannel.get(group.id);
      if (!channel) fail(404, 'COM is unavailable here.');
      chat.channelFor(req, channel.id);
      const size = Number(req.params.size);
      if (!sizes.includes(size)) fail(400, 'Choose 5v5, 2v2 or 1v1.');
      const leaders = req.query.self === '1' ? [] : board.all(group.id, size).map((r, i) =>
        ({ id: r.user_id, username: r.username, place: i + 1, size, ...rank(r, i + 1) }));
      const id = req.user.id;
      if (!leaders.some(p => p.id === id)) {
        const me = ratings.all(id).find(r => r.size === size);
        if (me && me.wins + me.losses > 0) {
          const mine = place(group.id, id, me);
          leaders.push({ id, username: req.user.username, place: mine, size, ...rank(me, mine) });
        }
      }
      return { leaders };
    }));
    app.get('/api/groups/:groupId/com', auth, route(req => {
      const group = check(req);
      clean();
      christmas.open(req.user.id);
      return state(req.user.id, group);
    }));
    app.post('/api/groups/:groupId/com/player', auth, limiter(6, 60e3, req => req.user.id), route(async req => {
      const id = req.user.id;
      const allowed = () => {
        const group = check(req, true);
        if (mutedUntil(group.id, id)) fail(403, 'You’re muted in this server.');
        if (player.get(id)) fail(409, 'Leave your current queue or finish the match first.');
      };
      allowed();
      const before = hosts.account(id);
      await hosts.identify(id, req.body?.name, allowed);
      const linked = hosts.account(id);
      if (linked.game_id !== before?.game_id || linked.name !== before?.name) {
        staff.write('account', { target: id, name: linked.name, previous: before?.name });
      }
      return state(id, check(req));
    }));
    app.post('/api/groups/:groupId/com', auth, limiter(60, 60e3, req => req.user.id), route(async req => {
      const { size, matchId, vote } = req.body ?? {};
      // New clients send a distinct action that pre-ready-check servers cannot
      // interpret as an immediate room request. Older TEST clients still work.
      const action = req.body?.action === 'joinReady' ? 'join' : req.body?.action;
      const group = check(req, ['join', 'lobby', 'invite', 'accept'].includes(action));
      const id = req.user.id;
      if (action === 'setMatchmaking') {
        if (group.owner_id !== id) fail(403, 'Only the server’s owner can do that.');
        const { enabled } = req.body;
        if (typeof enabled !== 'boolean') fail(400, 'Choose a valid COM action.');
        transaction(() => {
          setPaused.run(Number(!enabled));
          if (!enabled) {
            db.prepare('DELETE FROM com_players WHERE match_id IS NULL').run();
            // No room exists until the map locks. Retire offers and votes
            // before a deadline can create a room or start a no-show clock.
            ready.cancelPending();
          }
          staff.write(enabled ? 'resume' : 'pause', { actor: id });
        });
        groupChanged(group.id);
        return state(id, group);
      }
      if (action === 'join' && !setup.get().paused && !player.get(id) && parties.leader(id) === id) {
        // The party and their place in the server can change while Critical Ops answers.
        while (await hosts.checkAges([id, ...parties.members(id).map(m => m.id)])) check(req, true);
      }
      clean();
      if (req.body?.reach === true) reachable.add(id);
      found.length = 0; // one that was rolled back
      const closed = [];
      const leaver = action === 'depart' ? id : action === 'kick' && typeof req.body.other === 'string' ? req.body.other : null;
      const leftRoom = leaver && parties.roomId(leaver);
      const formed = transaction(() => {
        const me = player.get(id);
        if (action === 'readNotifications' || action === 'inviteShown') {
          parties.acknowledge(id, req.body.invites ?? [], action === 'readNotifications');
          if (action === 'readNotifications' && typeof matchId === 'string') readNotice.run(id, matchId);
          return;
        }
        if (action === 'dismissResult') {
          if (typeof matchId !== 'string' || !matchId) fail(400, 'Missing match ID.');
          // An exit from a second device must not clear a newer game.
          hosts.dismiss(id, matchId);
          return;
        }
        if (action === 'dismissRoomNotice') {
          if (typeof matchId !== 'string') fail(400, 'Missing match ID.');
          dismissNotice.run(id,matchId);
          return;
        }
        if (action === 'readRoomNotice') {
          if (typeof matchId !== 'string') fail(400, 'Missing match ID.');
          readNotice.run(id, matchId);
          return;
        }
        if (action === 'pulse') {
          parties.pulse(id);
          if (!me || me.match_id) return;
          pulse.run(seenUntil(id), id);
          return form(group.id, me.size);
        }
        if (['invite', 'accept', 'decline', 'revoke', 'depart', 'kick', 'transfer'].includes(action)) {
          if (['invite', 'accept'].includes(action) && mutedUntil(group.id, id)) fail(403, 'You’re muted in this server.');
          return parties.act(group, id, action, req.body.other);
        }
        if (action === 'join') {
          if (setup.get().paused) fail(409, 'Matchmaking is paused.');
          if (!sizes.includes(size)) fail(400, 'Choose 5v5, 2v2 or 1v1.');
          if (me) fail(409, 'Leave your current queue or finish the match first.');
          if (mutedUntil(group.id, id)) fail(403, 'You’re muted in this server.');
          if (parties.leader(id) !== id) fail(403, 'Only your party leader can start a search.');
          const members = parties.members(id);
          if (!members.length) members.push({ id });
          if (members.length > size) fail(400, 'Your party is too large for this queue.');
          const start = now();
          parties.pulse(id);
          for (const member of members) chat.channelFor({ user: member }, config.channel_id, { send: true });
          // Apps match the words and show their own, with the names in `players`.
          const refuse = (reason, blocked) => {
            const found = members.filter(m => blocked(m.id));
            // Alone, there's no one to name.
            if (found.length) fail(409, reason, { players: found.flatMap(m => m.username ?? []) });
          };
          refuse('A party member is unavailable.', m => mutedUntil(group.id, m) || player.get(m) || parties.away(m));
          refuse('Your party has a matchmaking timeout.', cooldown);
          refuse(accountTooNew, hosts.tooNew);
          for (const member of members) {
            hosts.joining(member.id, member.username);
            parties.clear(member.id);
            add.run(group.id, member.id, size, seenUntil(member.id), id, members.length, start);
          }
          return form(group.id, size);
        }
        if (action === 'leave') {
          if (me?.match_id) fail(409, 'A match already started.');
          if (me) leave.run(me.leader);
          return;
        }
        if (!me?.match_id || matchId !== me.match_id) fail(409, 'This match has ended.');
        const game = match.get(matchId);
        if (ready.pending(game.id)) return ready.act(game, id, action, vote);
        const host = hosts.host(matchId);
        if (action === 'cancel' || action === 'closeMap') {
          if (host && hosts.roomFilled(matchId)) fail(409, 'A match already started.');
          if (action === 'closeMap' && typeof vote !== 'boolean') fail(400, 'Choose a valid COM action.');
          if (action === 'closeMap' && !vote) db.prepare('DELETE FROM com_close_votes WHERE match_id=? AND user_id=?').run(matchId,id);
          else db.prepare('INSERT OR IGNORE INTO com_close_votes VALUES (?,?)').run(matchId,id);
          if (!closeVote(game,id).passed) return;
          if (!host) return finish(game, closed);
          // The worker checks the latest roster before closing.
          db.prepare('UPDATE com_hosts SET last_poll=NULL WHERE match_id=?').run(matchId);
          return;
        }
        if (host) fail(409, 'Critical Ops controls this match.');
        if (!me.captain) fail(403, 'Only the captains can do that.');
        if (action === 'lobby') {
          if (me.team !== 'A' || game.lobby) fail(403, 'Only the host can share the room once.');
          if (mutedUntil(group.id, id)) fail(403, 'You’re muted in this server.');
          const lobby = text(req.body.lobby, { name: 'Room name or code', max: 40 });
          const password = req.body.password ? text(req.body.password, { name: 'Room password', max: 32 }) : null;
          db.prepare('UPDATE com_matches SET lobby=?,password=? WHERE id=?').run(lobby, password, matchId);
          staff.write('started', { match: matchId, size: game.size, players: roster.all(matchId).map(brief) });
          return;
        }
        if (action !== 'vote' || !game.lobby || !['A', 'B'].includes(vote)) fail(400, 'Choose a match result.');
        const other = me.team === 'A' ? game.vote_b : game.vote_a;
        if (other === vote) return finish(game, closed, { winner: vote });
        db.prepare(`UPDATE com_matches SET ${me.team === 'A' ? 'vote_a' : 'vote_b'}=? WHERE id=?`).run(vote, matchId);
      });
      tellFound();
      if (formed) groupChanged(group.id);
      if (formed || closed.length || action === 'closeMap' || action === 'cancel') void hosts.tick();
      notify(closed);
      if (leaver || action === 'accept') syncPartyRooms();
      // Out of the party's voice as well, while the others stay in it.
      if (leftRoom && parties.roomId(leaver) !== leftRoom) leaveRooms([leftRoom], leaver);
      return state(id, group);
    }));
  }
  return { provision, profile, routes, dashboardStats, groupId: () => config?.group_id ?? null, playId: () => config?.channel_id ?? null,
    limited: (groupId, build) => groupId === config?.group_id && (build ?? 0) < minimumBuild,
    ready: () => Boolean(config && q.member.get(config.group_id, q.group.get(config.group_id)?.owner_id ?? '')),
    isStaff, staffIn,
    // Staff can open a game's rooms, never a party's private chat or voice.
    canJoin: (room, id) => room.kind === 'com-report'
      ? seesReport(room.id, id)
      : room.kind === 'com-chat-party'
      ? parties.chatId(id) === room.id
      : room.id.startsWith('com-party-')
      ? parties.roomId(id) === room.id
      : (room.kind === 'com-chat-match'
      ? player.get(id)?.match_id === room.id && match.get(room.id)?.created > now() - gameLifetime
      : Boolean(assigned.get(id, room.id, now() - gameLifetime))) || staffIn(room, id) };
}
