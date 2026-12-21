// Test-site only. The public Critical Ops profile and match history are NOT live
// rosters. A player name is not proof of ownership either. Keep the experiment's
// participants separate from all real calls and from the player being inspected.
import { randomUUID } from 'node:crypto';
import { copsName } from './cops.mjs';
import { RANKED_VOICE } from './features.mjs';

const WAIT = 10_000, ROUND = 90_000, TIMEOUT = 45_000;
const newRoom = () => 'cops_' + randomUUID();

// Only the server supplies assignments, keyed by signed-in Destinova user id.
// A real provider would need verified account links and fresh, active ranked
// assignments. Team numbers alone repeat in every game.
export function rankedTeams(waiting, assignments, now, hidesFrom) {
  const games = new Map();
  for (const id of waiting) {
    const a = assignments.get(id);
    if (a?.mode !== 'ranked' || a.active !== true || !a.matchId || !Number.isInteger(a.team)
        || a.team < 0 || !Number.isFinite(a.until) || a.until <= now) continue;
    if (!games.has(a.matchId)) games.set(a.matchId, new Map());
    const game = games.get(a.matchId);
    if (!game.has(a.team)) game.set(a.team, []);
    const team = game.get(a.team);
    if (team.some(other => hidesFrom(id, other) || hidesFrom(other, id))) continue;
    team.push(id);
  }
  return [...games.values()].flatMap(game => [...game.values()]).filter(team => team.length >= 2 && team.length <= 5);
}

// One simulated round per opt-in. The first five testers form a team, the next
// five the opposing team. A cohort never acquires new members after the start.
function simulatedRound(ids, now) {
  const assignments = new Map();
  const matchId = randomUUID();
  ids.forEach((id, i) => assignments.set(id, {
    matchId, mode: 'ranked', active: true, team: Math.floor(i / 5), until: now + ROUND,
  }));
  return assignments;
}

export function rankedVoiceRoutes(app, { auth, route, fail, limiter, features, hidesFrom, liveKit, cops, deviceId, now, activeUser }) {
  const sessions = new Map();
  const enabled = user => features.on(user).includes(RANKED_VOICE);
  const allow = (req, res, next) => {
    if (!enabled(req.user)) fail(403, 'Ranked voice testing is off.');
    next();
  };
  // At most eight extra game requests per minute, including profile cache misses.
  app.get('/api/cops/voice/check', auth, allow, limiter(4, 60e3, () => 'all'), route(async req => {
    const name = copsName(req.query.name);
    if (!name) fail(400, 'Enter a Critical Ops name.');
    return { status: await cops.rankedCheck(name).catch(() => 'unavailable') };
  }));

  function stop(s) {
    sessions.delete(s.user.id);
    void liveKit.removeParticipant(s.room, s.user.id);
  }

  // A stale tab must not stay audible when the match ends or consent expires.
  function sweep(checkAccess = false) {
    const time = now();
    for (const s of sessions.values()) {
      if (time - s.at >= TIMEOUT || (checkAccess && !enabled(activeUser(s.user.id, s.auth)))) {
        stop(s);
      } else if (s.team && (time >= s.until || s.team.some(id => hidesFrom(s.user.id, id) || hidesFrom(id, s.user.id)))) {
        // Give the normal poll a chance to move the user first. Never reuse
        // this round's room, even if a stale browser still holds its pass.
        const old = s.room;
        setTimeout(() => void liveKit.removeParticipant(old, s.user.id), 8000).unref();
        s.team = null;
        s.room = s.solo;
      }
    }
    const waiting = [...sessions.values()].filter(s =>
      s.readyAt != null && !s.played && time - s.readyAt >= WAIT && time - s.at < WAIT);
    if (waiting.length < 2) return;
    const ids = waiting.slice(0, 10).map(s => s.user.id);
    const assignments = simulatedRound(ids, time);
    for (const team of rankedTeams(ids, assignments, time, hidesFrom)) {
      const room = newRoom();
      for (const id of team) {
        const s = sessions.get(id);
        s.played = true;
        s.room = room;
        s.team = team;
        s.until = assignments.get(id).until;
      }
    }
  }

  function pass(s, current) {
    const name = s.team ? 'Test · Ranked team' : s.played ? 'Test · Match over, solo' : 'Test · Waiting solo';
    if (current === s.room) return { id: s.id, room: s.room, name };
    const token = liveKit.joinToken(s.room, s.user.id, s.user.username, s.device, { audioOnly: true });
    return { id: s.id, room: s.room, name, url: liveKit.url, token };
  }

  let timer;
  app.post('/api/cops/voice/test', auth, allow, limiter(6, 60e3, req => req.user.id), route(req => {
    if (!liveKit.ready) fail(503, 'Voice is not set up on this server yet.');
    const device = deviceId(req.body?.device);
    if (!device) fail(400, 'Missing device.');
    sweep();
    if (sessions.has(req.user.id)) fail(409, 'You already joined the voice test. If it closed, try again in 45 seconds.');
    const solo = newRoom();
    const user = { id: req.user.id, username: req.user.username };
    const s = { id: randomUUID(), user, device, auth: req.tokenHash, at: now(), solo, room: solo };
    sessions.set(req.user.id, s);
    timer ??= setInterval(() => {
      sweep(true);
      if (!sessions.size) { clearInterval(timer); timer = null; }
    }, 5000).unref();
    return pass(s);
  }));

  function mine(req) {
    const s = sessions.get(req.user.id);
    return s && s.id === req.body?.id && s.auth === req.tokenHash && s.device === req.body?.device ? s : null;
  }

  app.post('/api/cops/voice/poll', auth, allow, limiter(60, 60e3, req => req.user.id), route(async req => {
    sweep();
    const s = mine(req);
    if (!s) fail(410, 'The voice test ended.');
    s.at = now();
    // Issuing a pass is not the same as joining. Only LiveKit can confirm
    // that the opt-in actually made it into its solo room.
    if (s.readyAt == null && req.body.room === s.solo) {
      const ids = await liveKit.participants(s.solo);
      if (mine(req) !== s) fail(410, 'The voice test ended.');
      if (ids.includes(s.user.id)) s.readyAt ??= now();
    }
    return pass(s, req.body.room);
  }));

  app.post('/api/cops/voice/leave', auth, route(req => {
    const s = mine(req);
    if (s) stop(s);
  }));
}
