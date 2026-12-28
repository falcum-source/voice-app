// Live activity belongs to the desktop sign-in that reported it. History is an
// opt-in set of server-timed intervals. Never use the client's display timer
// ("since") to credit playtime, including when a game reappears after a break.
const day = 864e5;
const reportTimeout = 5 * 60e3; // older desktops repeat their report every three minutes

export function createGameActivity({ db, now, onlineMs, transaction, changed }) {
  const active = new Map();
  const enabled = db.prepare('SELECT 1 FROM game_history_enabled WHERE user_id = ?');
  const enable = db.prepare('INSERT OR IGNORE INTO game_history_enabled VALUES (?)');
  const disable = db.prepare('DELETE FROM game_history_enabled WHERE user_id = ?');
  const save = db.prepare(`INSERT INTO game_play (user_id, name, started, ended)
    SELECT user_id, ?, ?, ? FROM game_history_enabled WHERE user_id = ?`);
  const extend = db.prepare(`UPDATE game_play SET ended = ?
    WHERE user_id = ? AND ended = ? AND started = ? AND name = ?`);
  const prune = db.prepare('DELETE FROM game_play WHERE ended <= ?');
  let nextExpiry = 0;
  const totals = db.prepare(`
    SELECT name, sum(max(0, ended - max(started, ?))) AS hours24,
      sum(max(0, ended - max(started, ?))) AS days7,
      sum(ended - max(started, ?)) AS days30
    FROM game_play WHERE user_id = ? AND ended > ?
    GROUP BY name ORDER BY max(ended) DESC, name`);

  function expired(game, at) {
    return at - game.reportedAt >= reportTimeout || at - game.seenAt > onlineMs;
  }

  function get(id) {
    const game = active.get(id);
    return game && !expired(game, now()) ? game : null;
  }

  // Extend one row for an uninterrupted stretch. Nothing provisional is added
  // to the totals, so a restart can't take back time already shown on a card.
  function checkpoint(id, game) {
    const play = game?.play;
    if (!play || game.seenAt <= play.ended) return;
    if (play.ended === play.started) save.run(game.name, play.started, game.seenAt, id);
    else extend.run(game.seenAt, id, play.ended, play.started, game.name);
    play.ended = game.seenAt;
  }

  function stop(id, session) {
    const game = active.get(id);
    if (!game || (session && session !== game.session)) return;
    checkpoint(id, game);
    active.delete(id);
    changed(id);
  }

  // Ordinary desktop traffic confirms the app was still there between reports.
  // A phone keeping the account online or a new launch after a crash cannot extend the old interval.
  function seen(id, session, run) {
    const game = active.get(id);
    if (!game) return;
    const at = now();
    if (expired(game, at)) return stop(id);
    if (session === game.session && run === game.run) game.seenAt = at;
  }

  function track(game, on, at = now()) {
    if (!on) game.play = null;
    else if (!game.play) game.play = { started: at, ended: at };
  }

  function report(user, session, { run, name, kind, since, icon, iconId }) {
    const id = user.id;
    const at = now();
    const before = active.get(id);
    const same = before?.session === session && before.name === name && before.kind === kind && !expired(before, at);
    checkpoint(id, before);
    const start = same ? before.since
      : Number.isFinite(since) && since <= at && since > at - day ? Math.round(since) : at;
    // Keep the live timer on a quick relaunch, but start a new interval for the saved totals.
    const play = same && before.run === run ? before.play : null;
    const game = { session, run, name, kind, since: start, icon, iconId, reportedAt: at, seenAt: at, play };
    if (kind === 'playing') track(game, user.status !== 'offline' && enabled.get(id), at);
    active.set(id, game);
    if (!same || before.iconId !== iconId) changed(id);
  }

  function statusChanged(id, status) {
    const game = get(id);
    if (game?.kind !== 'playing') return;
    checkpoint(id, game);
    track(game, status !== 'offline' && enabled.get(id));
  }

  function setHistory(user, on) {
    (on ? enable : disable).run(user.id); // deleting the opt-in cascades to game_play
    const game = get(user.id);
    if (game?.kind === 'playing') track(game, on && user.status !== 'offline');
  }

  function history(id) {
    if (!enabled.get(id)) return null;
    checkpoint(id, active.get(id));
    const at = now();
    return totals.all(at - day, at - 7 * day, at - 30 * day, id, at - 30 * day);
  }

  function sweep({ flush = false } = {}) {
    const at = now();
    if (at >= nextExpiry) {
      prune.run(at - 30 * day);
      nextExpiry = at + 3600e3;
    }
    if (!active.size) return;
    // One disk commit for the entire sweep. Notify viewers only after committing.
    const finished = [];
    transaction(() => {
      for (const [id, game] of active) {
        const done = expired(game, at);
        if (done) finished.push(id);
        if (game.play && (done || flush || game.seenAt - game.play.ended >= 30e3)) checkpoint(id, game);
      }
    });
    for (const id of finished) stop(id);
  }

  return { get, seen, report, stop, statusChanged, setHistory, history, sweep };
}
