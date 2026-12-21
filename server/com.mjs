// The invite-only Critical Ops pilot. Only the test site creates these tables.
// A server with the same name or an imported channel never acquires COM access.
import { createHash, randomUUID } from 'node:crypto';
import { matchTeams, searchLimit, spread } from './com-queue.mjs';
import { createParties } from './com-party.mjs';

const sizes = [5, 2, 1];
const queueLease = 60_000;
const gameLifetime = 90 * 60_000;
const initialRating = 1000;
const tiers = ['Recruit', 'Scout', 'Striker', 'Vanguard', 'Ace', 'Elite', 'Legend'];

export const comRoom = room => room?.id?.startsWith('com-') === true;

function rank(row) {
  const wins = row?.wins ?? 0, losses = row?.losses ?? 0;
  const rating = row?.rating ?? initialRating;
  const tier = Math.min(tiers.length - 1, Math.max(0, Math.floor((rating - 800) / 100)));
  return { wins, losses, rating, title: wins + losses ? tiers[tier] : 'Unranked' };
}

export function createCom({ db, ownerTagHash, now, transaction, fail, text, q, chat, dashboard, inviteCode,
  groupChanged, closeRoom, maxRooms, mutedUntil }) {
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
    CREATE TABLE IF NOT EXISTS com_ratings (
      user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE, size INTEGER NOT NULL,
      rating INTEGER NOT NULL, wins INTEGER NOT NULL, losses INTEGER NOT NULL,
      PRIMARY KEY (user_id, size)
    );
  `);
  const setup = db.prepare('SELECT * FROM com_setup');
  let config = setup.get();
  // Resolve the exact, case-insensitive name#tag once. Keep the requested handle
  // out of the public sources. Never transfer ownership on rename or recreate a
  // deliberately deleted pilot. A first sign-in on test can supply a missing row.
  const target = user => createHash('sha256').update(user.username.toLowerCase()).digest('hex') === ownerTagHash;
  function provision(user) {
    if (config || !user || user.delete_at != null || !target(user)) return;
    config = transaction(() => {
      const existing = setup.get();
      if (existing) return existing;
      const id = randomUUID(), games = randomUUID(), voice = randomUUID(), lobby = randomUUID();
      q.insertGroup.run(id, 'COM', user.id, inviteCode(), now());
      q.insertMember.run(id, user.id, now());
      dashboard.record(id, 'join', user.id, { via: 'created' });
      q.insertCategory.run(games, id, 'Critical Ops', 0, now());
      q.insertCategory.run(voice, id, 'Voice', 1, now());
      const channel = chat.importChannel(id, { name: 'matchmaking', categoryId: games });
      db.prepare("UPDATE channels SET kind = 'com' WHERE id = ?").run(channel);
      chat.addFirstChannel(id, 'general', games);
      q.insertRoom.run(lobby, id, 'Lobby', now(), id);
      q.roomCategory.run(voice, lobby);
      db.prepare('INSERT INTO com_setup VALUES (1, ?, ?)').run(id, channel);
      return setup.get();
    });
  }
  if (!config) {
    const users = db.prepare("SELECT id, username FROM users WHERE delete_at IS NULL AND id != 'deleted'");
    provision(users.all().find(target));
  }

  const player = db.prepare('SELECT * FROM com_players WHERE user_id = ?');
  const parties = createParties({ db, now, fail, player,
    canInvite: (groupId, id) => q.member.get(groupId, id) && chat.canView(config.channel_id, groupId, id) &&
      !mutedUntil(groupId, id) });
  const match = db.prepare('SELECT * FROM com_matches WHERE id = ?');
  const ratings = db.prepare('SELECT * FROM com_ratings WHERE user_id = ?');
  const save = db.prepare(`INSERT INTO com_ratings VALUES (?, ?, ?, ?, ?)
    ON CONFLICT(user_id, size) DO UPDATE SET rating = excluded.rating,
      wins = wins + excluded.wins, losses = losses + excluded.losses`);
  const waiting = db.prepare(`SELECT p.user_id, p.leader, p.started, coalesce(r.rating, 1000) rating FROM com_players p
    LEFT JOIN com_ratings r ON r.user_id=p.user_id AND r.size=p.size
    WHERE p.match_id IS NULL AND p.size=? ORDER BY p.started, p.rowid`);
  const roster = db.prepare(`SELECT p.user_id id, p.team, p.captain, u.username, coalesce(r.rating, 1000) rating
    FROM com_players p JOIN users u ON u.id=p.user_id
    LEFT JOIN com_ratings r ON r.user_id=p.user_id AND r.size=p.size
    WHERE p.match_id=? ORDER BY p.team, p.captain DESC, p.rowid`);
  const assigned = db.prepare(`SELECT 1 FROM com_players p JOIN com_matches m ON m.id=p.match_id
    WHERE p.user_id=? AND (CASE p.team WHEN 'A' THEN m.room_a ELSE m.room_b END)=? AND m.created>?`);
  const expired = db.prepare(`SELECT * FROM com_matches m WHERE created<=? OR
    (SELECT COUNT(*) FROM com_players WHERE match_id=m.id) != size*2`);
  const dropStale = db.prepare(`DELETE FROM com_players WHERE match_id IS NULL AND leader IN (
    SELECT leader FROM com_players WHERE match_id IS NULL GROUP BY leader
    HAVING min(seen)<=? OR min(started)<=? OR count(*)!=max(party_size))`);
  const dropMatch = db.prepare('DELETE FROM com_matches WHERE id=?');
  const leave = db.prepare('DELETE FROM com_players WHERE leader=? AND match_id IS NULL');
  const add = db.prepare('INSERT INTO com_players (group_id,user_id,size,seen,leader,party_size,started) VALUES (?,?,?,?,?,?,?)');
  const pulse = db.prepare('UPDATE com_players SET seen=? WHERE user_id=? AND match_id IS NULL');
  const assign = db.prepare('UPDATE com_players SET match_id=?,team=?,captain=? WHERE user_id=?');
  const counts = db.prepare('SELECT size, count(*) n FROM com_players WHERE match_id IS NULL GROUP BY size');

  function ranks(id) {
    const rows = ratings.all(id);
    return sizes.map(size => ({ size, ...rank(rows.find(row => row.size === size)) }));
  }
  function profile(id, viewer) {
    if (!config || !q.member.get(config.group_id, viewer) || !q.member.get(config.group_id, id)) return {};
    return { comRanks: ranks(id) };
  }

  function form(groupId, size) {
    if (q.roomCount.get(groupId).n + 2 > maxRooms) return false;
    const teams = matchTeams(waiting.all(size), size, now());
    if (!teams) return false;
    const id = randomUUID(), a = 'com-' + randomUUID(), b = 'com-' + randomUUID();
    db.prepare(`INSERT INTO com_matches (id,group_id,size,created,room_a,room_b) VALUES (?,?,?,?,?,?)`)
      .run(id, groupId, size, now(), a, b);
    for (const [i, members] of teams.entries()) {
      const side = i ? 'B' : 'A', room = i ? b : a;
      q.insertRoom.run(room, groupId, `${size}v${size} · ${side} · ${id.slice(0, 4)}`, now(), groupId);
      q.setRoomLimit.run(size, room);
      // Also keep the public-room fast path in the server list closed.
      q.setRoomAccess.run('', room);
      members.forEach((p, index) => assign.run(id, side, Number(index === 0), p.user_id));
    }
    return true;
  }

  function finish(game, closed, winner = 'void') {
    if (winner !== 'void') {
      const people = roster.all(game.id);
      if (people.length !== game.size * 2) fail(409, 'A player left. This match can’t be rated.');
      const difference = people.reduce((sum, p) => sum + (p.team === winner ? 1 : -1) * p.rating, 0) / game.size;
      const delta = Math.max(1, Math.round(32 / (1 + 10 ** (difference / 400))));
      for (const p of people) {
        const win = p.team === winner;
        save.run(p.id, game.size, Math.max(0, p.rating + (win ? delta : -delta)), Number(win), Number(!win));
      }
    }
    for (const p of roster.all(game.id)) parties.pulse(p.id);
    dropMatch.run(game.id);
    for (const room of [game.room_a, game.room_b]) {
      q.deleteRoom.run(room);
      closed.push(room);
    }
  }

  // Never perform LiveKit work inside a transaction. Room ids are unique per match.
  function notify(closed) {
    if (!closed.length) return;
    groupChanged(config.group_id);
    for (const room of closed) closeRoom(room);
  }
  function clean() {
    if (!config) return;
    dropStale.run(now() - queueLease, now() - searchLimit);
    parties.clean();
    const stale = expired.all(now() - gameLifetime);
    if (!stale.length) return;
    const closed = [];
    transaction(() => { for (const game of stale) finish(game, closed); });
    notify(closed);
  }
  const expiry = setInterval(() => {
    if (db.isOpen === false) return clearInterval(expiry);
    try { clean(); } catch (e) { console.error('COM cleanup:', e.message); }
  }, 30_000);
  expiry.unref();

  function state(id) {
    const me = player.get(id);
    const numbers = counts.all();
    const queues = ranks(id).map(r => ({ ...r, waiting: numbers.find(n => n.size === r.size)?.n ?? 0 }));
    if (!me?.match_id) {
      const elapsed = me && now() - me.started;
      return { queues, ...parties.status(id), queued: me?.size ?? null,
        ...(me && { secondsLeft: Math.ceil((searchLimit - elapsed) / 1000), range: spread(elapsed) }) };
    }
    const game = match.get(me.match_id);
    const room = q.room.get(me.team === 'A' ? game.room_a : game.room_b);
    return { queues, match: {
      id: game.id, size: game.size, team: me.team, captain: Boolean(me.captain),
      players: roster.all(game.id).map(p => ({ ...p, captain: Boolean(p.captain) })),
      room: { id: room.id, name: room.name }, lobby: game.lobby, password: game.password,
      voteA: game.vote_a, voteB: game.vote_b,
    } };
  }

  function routes(app, { auth, route, limiter, memberGroup }) {
    function check(req, send = false) {
      const group = memberGroup(req);
      if (group.id !== config?.group_id) fail(404, 'COM is unavailable here.');
      chat.channelFor(req, config.channel_id, { send });
      return group;
    }
    app.get('/api/groups/:groupId/com', auth, route(req => {
      check(req);
      clean();
      return state(req.user.id);
    }));
    app.post('/api/groups/:groupId/com', auth, limiter(60, 60e3, req => req.user.id), route(req => {
      const { action, size, matchId, vote } = req.body ?? {};
      const group = check(req, ['join', 'lobby', 'invite', 'accept'].includes(action));
      const id = req.user.id;
      clean();
      const closed = [];
      const formed = transaction(() => {
        const me = player.get(id);
        if (action === 'pulse') {
          parties.pulse(id);
          if (!me || me.match_id) return;
          pulse.run(now(), id);
          return form(group.id, me.size);
        }
        if (['invite', 'accept', 'decline', 'revoke', 'depart'].includes(action)) {
          if (['invite', 'accept'].includes(action) && mutedUntil(group.id, id)) fail(403, 'You’re muted in this server.');
          return parties.act(group, id, action, req.body.other);
        }
        if (action === 'join') {
          if (!sizes.includes(size)) fail(400, 'Choose 5v5, 2v2 or 1v1.');
          if (me) fail(409, 'Leave your current queue or finish the match first.');
          if (mutedUntil(group.id, id)) fail(403, 'You’re muted in this server.');
          if (parties.leader(id) !== id) fail(403, 'Only your party leader can start a search.');
          const members = parties.members(id);
          if (!members.length) members.push({ id });
          if (members.length > size) fail(400, 'Your party is too large for this queue.');
          const start = now();
          for (const member of members) {
            chat.channelFor({ user: member }, config.channel_id, { send: true });
            if (mutedUntil(group.id, member.id) || player.get(member.id)) fail(409, 'A party member is unavailable.');
            parties.clear(member.id);
            parties.pulse(member.id);
            add.run(group.id, member.id, size, start, id, members.length, start);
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
        if (action === 'cancel' && !game.lobby) return finish(game, closed);
        if (!me.captain) fail(403, 'Only the captains can do that.');
        if (action === 'lobby') {
          if (me.team !== 'A' || game.lobby) fail(403, 'Only the host can share the room once.');
          if (mutedUntil(group.id, id)) fail(403, 'You’re muted in this server.');
          const lobby = text(req.body.lobby, { name: 'Room name or code', max: 40 });
          const password = req.body.password ? text(req.body.password, { name: 'Room password', max: 32 }) : null;
          db.prepare('UPDATE com_matches SET lobby=?,password=? WHERE id=?').run(lobby, password, matchId);
          return;
        }
        if (action !== 'vote' || !game.lobby || !['A', 'B', 'void'].includes(vote)) fail(400, 'Choose a match result.');
        const other = me.team === 'A' ? game.vote_b : game.vote_a;
        if (other === vote) return finish(game, closed, vote);
        db.prepare(`UPDATE com_matches SET ${me.team === 'A' ? 'vote_a' : 'vote_b'}=? WHERE id=?`).run(vote, matchId);
      });
      if (formed) groupChanged(group.id);
      notify(closed);
      return state(id);
    }));
  }
  return { provision, profile, routes,
    ready: () => Boolean(config && q.member.get(config.group_id, q.group.get(config.group_id)?.owner_id ?? '')),
    canJoin: (room, id) => Boolean(assigned.get(id, room.id, now() - gameLifetime)) };
}
