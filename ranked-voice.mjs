// Test-site only. The public Critical Ops profile and match history are NOT live
// rosters. A player name is not proof of ownership either. Keep the experiment's
// participants separate from all real calls and from the player being inspected.
import { randomUUID } from 'node:crypto';
import { copsName } from './cops.mjs';
import { RANKED_VOICE } from './features.mjs';

const WAIT = 10_000, ROUND = 90_000, BREAK = 30_000, TIMEOUT = 55_000;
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

// A simulated round for the current queue. The first five testers form a team, the next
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

  // Waiting is just an entry here. No LiveKit room, token, participant lookup or
  // game API poll. A single deadline covers all pending matches and expirations.
  let timer;
  function stop(s) {
    sessions.delete(s.user.id);
    if (s.room) void liveKit.removeParticipant(s.room, s.user.id);
    s.wake?.();
  }

  function standby(s, time) {
    const old = s.room;
    s.room = '';
    s.team = null;
    s.readyAt = time + BREAK;
    s.wake?.();
    // Disconnected/suspended clients may miss the change. Never reuse this room.
    setTimeout(() => void liveKit.removeParticipant(old, s.user.id), 8000).unref();
  }

  function update() {
    clearTimeout(timer);
    const time = now();
    let next = Infinity;
    const waiting = [];
    for (const s of sessions.values()) {
      if (time - s.at >= TIMEOUT) stop(s);
    }
    for (const s of sessions.values()) {
      next = Math.min(next, s.at + TIMEOUT);
      if (s.room) {
        const peers = s.team.filter(id => id !== s.user.id && sessions.get(id)?.room === s.room);
        if (time >= s.until || !peers.length || peers.some(id => hidesFrom(s.user.id, id) || hidesFrom(id, s.user.id))) {
          standby(s, time);
        } else {
          next = Math.min(next, s.until);
        }
      }
      if (!s.room && s.readyAt != null) {
        if (s.readyAt > time) next = Math.min(next, s.readyAt);
        else if (s.wake || time - s.at < WAIT) waiting.push(s.user.id);
      }
    }
    for (let i = 0; i + 1 < waiting.length; i += 10) {
      const ids = waiting.slice(i, i + 10);
      const assignments = simulatedRound(ids, time);
      for (const team of rankedTeams(ids, assignments, time, hidesFrom)) {
        const room = newRoom();
        for (const id of team) {
          const s = sessions.get(id);
          s.room = room;
          s.team = team;
          s.until = assignments.get(id).until;
          next = Math.min(next, s.until);
          s.wake?.();
        }
      }
    }
    if (Number.isFinite(next)) timer = setTimeout(update, next - time).unref();
  }

  function state(s, current) {
    const answer = { id: s.id, room: s.room };
    if (!s.room || current === s.room) return answer;
    return { ...answer, name: 'Test · Ranked team', url: liveKit.url,
      token: liveKit.joinToken(s.room, s.user.id, s.user.username, s.device, { audioOnly: true }) };
  }

  app.post('/api/cops/voice/test', auth, allow, limiter(6, 60e3, req => req.user.id), route(req => {
    if (!liveKit.ready) fail(503, 'Voice is not set up on this server yet.');
    if (req.body?.standby !== true) fail(409, 'Update Destinova to use low-power waiting.');
    const device = deviceId(req.body.device);
    if (!device) fail(400, 'Missing device.');
    if (sessions.has(req.user.id)) update();
    if (sessions.has(req.user.id)) fail(409, 'You already joined the voice test. If it closed, try again in a minute.');
    const user = { id: req.user.id, username: req.user.username };
    const s = { id: randomUUID(), user, device, auth: req.tokenHash, at: now(), room: '' };
    sessions.set(user.id, s);
    update();
    return state(s);
  }));

  function mine(req) {
    const s = sessions.get(req.user.id);
    return s && s.id === req.body?.id && s.auth === req.tokenHash && s.device === req.body?.device ? s : null;
  }

  function wait(s, res) {
    return new Promise(resolve => {
      const wake = () => {
        clearTimeout(deadline);
        res.off('close', wake);
        if (s.wake === wake) {
          s.wake = null;
          if (res.destroyed && !s.room) s.readyAt = null;
        }
        resolve();
      };
      const deadline = setTimeout(wake, 25_000).unref();
      res.once('close', wake);
      s.wake = wake;
    });
  }

  app.post('/api/cops/voice/poll', auth, allow, limiter(30, 60e3, req => req.user.id), route(async (req, res) => {
    const s = mine(req);
    if (!s || now() - s.at >= TIMEOUT) fail(410, 'The voice test ended.');
    const current = req.body.room;
    s.at = now();
    s.readyAt ??= s.at + WAIT;
    // The app already closed media after the last peer left or nobody connected.
    if (req.body.empty === true && current && current === s.room) standby(s, s.at);
    s.wake?.();
    update();
    if (req.body.wait === true && current === s.room) await wait(s, res);
    if (res.destroyed) return;
    if (mine(req) !== s) fail(410, 'The voice test ended.');
    if (!enabled(activeUser(s.user.id, s.auth))) {
      stop(s);
      update();
      fail(403, 'Ranked voice testing is off.');
    }
    return state(s, current);
  }));

  app.post('/api/cops/voice/leave', auth, route(req => {
    const s = mine(req);
    if (s) {
      stop(s);
      update();
    }
  }));
}
