import { createHash, randomUUID } from 'node:crypto';

// COM's own roles. Giving one never grants permissions elsewhere. Staff handle
// reports and queue timeouts. Admins can also ban, change Elo and reverse games.
// Only the owner gives or takes a role. A role ends on leaving the server. Queue restrictions survive a rejoin.
const staffActions = ['inspect', 'timeout', 'lift'];
const acceptTimeout = 2 * 60_000;
// The preset queue timeouts, in minutes: how long the first one is for each offence, the second one, and so on.
// The last step repeats. Each offence counts by itself, and staff can always pick their own time.
export const offences = {
  teamkill: { name: 'Team killing', steps: [30, 120, 720, 1440, 4320, 10080] },
  griefing: { name: 'Griefing', steps: [60, 360, 1440, 4320, 10080] },
  afk: { name: 'Going AFK', steps: [15, 60, 180, 720, 1440, 4320] },
  toxicity: { name: 'Toxicity', steps: [30, 120, 720, 1440, 4320, 10080] },
  cheating: { name: 'Cheating', steps: [10080, 43200] },
  abuse: { name: 'Abuse', steps: [60, 360, 1440, 4320, 10080] },
};

export function createComAdmin({ db, now, q, fail, transaction, ranks, protectedMember, interrupt, forgive, onAction = () => {}, onVoid = () => {} }) {
  db.exec(`
    CREATE TABLE IF NOT EXISTS com_admins (
      group_id TEXT NOT NULL, user_id TEXT PRIMARY KEY,
      FOREIGN KEY (group_id,user_id) REFERENCES members(group_id,user_id) ON DELETE CASCADE
    );
    -- Apart from com_admins: a server from before staff takes every row there for an admin.
    CREATE TABLE IF NOT EXISTS com_staff (
      group_id TEXT NOT NULL, user_id TEXT PRIMARY KEY,
      FOREIGN KEY (group_id,user_id) REFERENCES members(group_id,user_id) ON DELETE CASCADE
    );
    CREATE TABLE IF NOT EXISTS com_timeouts (
      user_id TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE, until INTEGER NOT NULL, reason TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS com_actions (
      id TEXT PRIMARY KEY, actor TEXT NOT NULL, target TEXT NOT NULL, at INTEGER NOT NULL,
      action TEXT NOT NULL, reason TEXT, details TEXT NOT NULL
    );
    CREATE INDEX IF NOT EXISTS com_history_game ON com_history(match_id);
    CREATE INDEX IF NOT EXISTS com_actions_target ON com_actions(target);
  `);
  const adminRow = db.prepare('SELECT 1 FROM com_admins WHERE group_id=? AND user_id=?');
  const staffRow = db.prepare('SELECT 1 FROM com_staff WHERE group_id=? AND user_id=?');
  const timeout = db.prepare('SELECT * FROM com_timeouts WHERE user_id=? AND until>?');
  const active = id => timeout.get(id, now());
  const setHold = db.prepare(`INSERT INTO com_timeouts VALUES (?,?,?) ON CONFLICT(user_id) DO UPDATE SET
    until=excluded.until, reason=excluded.reason WHERE excluded.until>until`);
  /// Out of the queue for something they did themselves. An ordinary timeout, so staff can see and lift it.
  const hold = (id, until, reason) => setHold.run(id, until, reason);
  const notAccepted = id => hold(id, now() + acceptTimeout, 'accept');
  /// Someone's COM role: 'admin' (the owner too), 'staff' or null.
  const role = (g, id) => g.owner_id === id || adminRow.get(g.id, id) ? 'admin' : staffRow.get(g.id, id) ? 'staff' : null;
  const rated = `FROM com_history WHERE user_id=? AND match_id!='legacy'
    AND json_extract(summary,'$.outcome') IN ('win','loss') AND json_type(summary,'$.delta')='integer'`;
  const page = db.prepare(`SELECT match_id AS id,ended,summary ${rated} ORDER BY ended DESC,rowid DESC LIMIT 21 OFFSET ?`);
  // The profile is paged. A ban reversal must include every stored rated game.
  const entries = filter => db.prepare(`SELECT h.match_id,h.user_id,h.summary,u.username FROM com_history h
    JOIN users u ON u.id=h.user_id WHERE h.match_id IN (SELECT match_id ${rated} ${filter})
    ORDER BY h.match_id,h.user_id`);
  const allGames = entries(''), oneGame = entries('AND match_id=?');
  const wholeGame = db.prepare(`SELECT h.match_id,h.user_id,h.summary,u.username FROM com_history h
    JOIN users u ON u.id=h.user_id WHERE h.match_id=? AND h.match_id!='legacy'
    AND json_extract(h.summary,'$.outcome') IN ('win','loss') AND json_type(h.summary,'$.delta')='integer' ORDER BY h.user_id`);
  const revision = db.prepare('SELECT max(rowid) n FROM com_actions WHERE target=?');
  const latest = db.prepare(`SELECT match_id FROM com_history WHERE user_id=? AND match_id!='legacy'
    AND json_extract(summary,'$.outcome') NOT IN ('adjusted','refund') ORDER BY ended DESC,rowid DESC LIMIT 1`);
  const mark = db.prepare("UPDATE com_history SET summary=json_set(summary,'$.outcome','reverted') WHERE match_id=? AND user_id=?");
  const clear = db.prepare("DELETE FROM com_results WHERE user_id=? AND json_extract(summary,'$.outcome') IN ('win','loss')");
  const change = db.prepare(`INSERT INTO com_ratings VALUES (?,?,?,0,0) ON CONFLICT(user_id,size) DO UPDATE SET
    rating=excluded.rating,wins=max(0,wins-?),losses=max(0,losses-?)`);
  const correction = db.prepare('INSERT INTO com_history VALUES (?,?,?,?)');
  const queueGames = db.prepare(`SELECT rowid n,summary FROM com_history WHERE user_id=? AND match_id!='legacy'
    AND json_extract(summary,'$.size')=? ORDER BY ended,rowid`);
  const rewrite = db.prepare('UPDATE com_history SET summary=? WHERE rowid=?');
  const drop = db.prepare('DELETE FROM com_history WHERE rowid=?');
  // Nothing of a reverted game stays in someone's record: only that it was reverted. The Elo after every later
  // game in that queue becomes what it would have been without it, so their chart and best Elo are right too.
  function erase(id, size) {
    let gone = 0;
    for (const { n, summary } of queueGames.all(id, size)) {
      const r = JSON.parse(summary);
      if (r.outcome === 'refund') {
        gone += r.delta;
        drop.run(n);
      } else if (r.outcome === 'reverted' && r.delta != null) {
        gone += r.delta;
        rewrite.run(JSON.stringify({ size: r.size, map: r.map, mode: r.mode, outcome: r.outcome }), n);
      } else if (gone && Number.isInteger(r.rating)) {
        rewrite.run(JSON.stringify({ ...r, rating: Math.max(0, r.rating - gone) }), n);
      }
    }
  }
  // Reverting used to keep the game's numbers and add a 'refund' entry that gave the Elo back. Clear those the same way.
  transaction(() => {
    for (const { user_id, size } of db.prepare(`SELECT DISTINCT user_id,json_extract(summary,'$.size') size FROM com_history
      WHERE json_extract(summary,'$.outcome')='refund'`).all()) erase(user_id, size);
  });
  const record = db.prepare('INSERT INTO com_actions VALUES (?,?,?,?,?,?,?)');
  const reasons = [...Object.keys(offences),'correction','other'];
  // The timeouts staff gave someone, per reason. Lifting one takes it back: whatever was running then doesn't count.
  const given = db.prepare(`SELECT reason,count(*) n FROM com_actions t WHERE target=? AND action='timeout'
    AND NOT EXISTS (SELECT 1 FROM com_actions l WHERE l.target=t.target AND l.action='lift' AND l.rowid>t.rowid
      AND l.at<t.at+json_extract(t.details,'$.minutes')*60000) GROUP BY reason`);
  const strikes = id => new Map(given.all(id).map(row => [row.reason, row.n]));
  const stale = () => fail(409, 'Review the updated COM action.');
  const invalid = () => fail(400, 'Choose a valid COM action.');
  const forbidden = () => fail(403, 'You can’t manage this player.');
  // What taking back these results changes. Undo exactly the signed delta each participant actually received,
  // including floor-clamped losses. Independent games, adjustments and no-shows stay intact.
  function tally(rows) {
    const affected = new Map(), games = new Set(), walkouts = [];
    function player(id, username, mode) {
      const key = JSON.stringify([id,mode]);
      if (!affected.has(key)) {
        const before = ranks(id).find(q => q.size === mode).rating;
        affected.set(key, { id, username, size:mode, before, after:before, wins:0, losses:0 });
      }
      return affected.get(key);
    }
    for (const row of rows) {
      const r = JSON.parse(row.summary);
      if (!['win','loss'].includes(r.outcome) || !Number.isInteger(r.delta)) stale();
      games.add(row.match_id);
      const p = player(row.user_id, row.username, r.size);
      p.after -= r.delta;
      if (r.outcome === 'win') p.wins++;
      else p.losses++;
      if (r.leaver || (r.left && r.outcome === 'loss')) walkouts.push(row);
    }
    const changes = () => [...affected.values()].map(p => ({ ...p, after:Math.max(0, p.after) }));
    return { player, changes, games, walkouts };
  }
  function takeBack(rows, changes, walkouts) {
    const lastGame = new Map();
    for (const r of rows) {
      if (!lastGame.has(r.user_id)) lastGame.set(r.user_id, latest.get(r.user_id)?.match_id);
      if (lastGame.get(r.user_id) === r.match_id) clear.run(r.user_id);
      mark.run(r.match_id, r.user_id);
    }
    for (const p of changes) {
      change.run(p.id,p.size,p.after,p.wins,p.losses);
      erase(p.id, p.size);
    }
    for (const r of walkouts) forgive(r.user_id, r.match_id);
  }
  // A whole game, whoever played in it: nobody won or lost it any more. Without `confirm`: what that would change.
  // Setting its result again (com-result.mjs) makes it count again.
  function voidGame(group, actor, { matchId, reason, note, confirm }) {
    if (typeof matchId !== 'string' || !reasons.includes(reason) ||
        (note != null && (typeof note !== 'string' || note.length > 200))) invalid();
    const rows = wholeGame.all(matchId);
    if (!rows.length) stale();
    const { changes: changed, walkouts } = tally(rows), changes = changed();
    const version = createHash('sha256').update(JSON.stringify([group.id,actor,'void',matchId,reason,note,changes])).digest('hex');
    if (confirm == null) return { version, changes };
    if (confirm !== version) stale();
    takeBack(rows, changes, walkouts);
    const { size, map, mode } = JSON.parse(rows[0].summary);
    onVoid({ match:matchId, size, map, mode, actor, reason, note:note?.trim() || undefined, people:changes.map(c => c.id),
      changes:changes.map(({ id, size, before, after }) => ({ id, size, before, after })) });
    return { applied:true };
  }
  function act(group, actor, body, closed) {
    const actorRole = role(group, actor);
    if (!actorRole) forbidden();
    const { target, action, minutes, size, rating, matchId, reverse, reason, confirm } = body;
    if (typeof target !== 'string' || !q.member.get(group.id, target)) fail(404, 'That person isn’t in this server.');
    const owner = actor === group.owner_id;
    if (actorRole === 'staff' && !staffActions.includes(action)) forbidden();
    const targetRole = role(group, target);
    // Admins manage staff, but nobody manages their own rank or above.
    if (!owner && (targetRole === 'admin' || (targetRole && actorRole === 'staff')
      || protectedMember(group, target))) forbidden();
    const restriction = active(target);
    const queues = ranks(target);
    if (action === 'inspect') {
      const offset = body.offset ?? 0;
      if (!Number.isSafeInteger(offset) || offset < 0) invalid();
      const games = page.all(target, offset), counts = strikes(target);
      return { admin: targetRole === 'admin', role: targetRole, queues, until: restriction?.until, reason: restriction?.reason,
        offences: Object.entries(offences).map(([reason, { steps }]) => ({ reason, steps, count: counts.get(reason) ?? 0 })),
        more: games.length > 20, games: games.slice(0,20).map(({id,ended,summary}) => {
          const { size, delta, scores, outcome, map } = JSON.parse(summary);
          return { id, ended, size, delta, scores, outcome, map };
        }) };
    }
    const assigning = ['grant','staff','revoke'].includes(action);
    if (actor === target && !['elo','revert'].includes(action)) forbidden();
    if (assigning && !owner) forbidden();
    if (!assigning && !reasons.includes(reason)) invalid();
    const params = {};
    let rows = [];
    switch (action) {
      case 'grant': case 'staff': case 'revoke':
        if (targetRole === { grant:'admin', staff:'staff', revoke:null }[action]) stale();
        if (action === 'revoke') params.role = targetRole; // Which one, for the staff log.
        break;
      case 'timeout':
        params.offence = (strikes(target).get(reason) ?? 0) + 1;
        // Without a time of its own, the offence's next step.
        params.minutes = minutes ?? offences[reason]?.steps[Math.min(params.offence, offences[reason].steps.length) - 1];
        if (!Number.isInteger(params.minutes) || params.minutes < 1 || params.minutes > 43200) invalid();
        break;
      case 'lift':
        if (!restriction) stale();
        break;
      case 'elo':
        if (![1,2,5].includes(size) || !Number.isInteger(rating) || rating < 0 || rating > 10000) invalid();
        params.size = size;
        params.rating = rating;
        break;
      case 'ban':
        if (typeof reverse !== 'boolean') invalid();
        params.reverse = reverse;
        if (reverse) rows = allGames.all(target);
        break;
      case 'revert':
        if (typeof matchId !== 'string' || !matchId) invalid();
        rows = oneGame.all(target,matchId);
        if (!rows.length) stale();
        break;
      default: invalid();
    }

    const { player, changes: changed, games, walkouts } = tally(rows);
    const user = q.userById.get(target);
    if (action === 'elo') player(target, user.username, size).after = rating;
    const changes = changed();
    const details = { ...params, games:[...games], changes };
    // Rebuild the preview under the same transaction as the write. A new game,
    // a different reason or another admin's edit invalidates the confirmation.
    const rev = revision.get(target).n;
    const version = createHash('sha256').update(JSON.stringify([group.id,actor,target,action,reason,rev,details])).digest('hex');
    if (confirm == null) return { version, games:games.size, changes, minutes:params.minutes, offence:params.offence };
    if (confirm !== version) stale();
    const at = now(), id = randomUUID();
    if (action === 'elo') {
      for (const p of changes) {
        change.run(p.id,p.size,p.after,0,0);
        correction.run(p.id, id + '-' + p.size, at, JSON.stringify({
          outcome:'adjusted', size:p.size, rating:p.after, delta:p.after-p.before,
        }));
      }
    } else takeBack(rows, changes, walkouts);
    if (assigning) {
      // One role at a time: giving the other one replaces it.
      db.prepare('DELETE FROM com_admins WHERE user_id=?').run(target);
      db.prepare('DELETE FROM com_staff WHERE user_id=?').run(target);
    }
    if (action === 'grant') db.prepare('INSERT INTO com_admins VALUES (?,?)').run(group.id,target);
    if (action === 'staff') db.prepare('INSERT INTO com_staff VALUES (?,?)').run(group.id,target);
    if (action === 'lift') db.prepare('DELETE FROM com_timeouts WHERE user_id=?').run(target);
    // One that already lasts longer stays, with its reason. To shorten a timeout, lift it first.
    if (action === 'timeout') hold(target,at+params.minutes*60000,reason);
    if (action === 'timeout' || action === 'ban') interrupt(target, action === 'ban', closed, reason);
    if (action === 'ban') {
      q.insertBan.run(group.id,target);
      q.deleteMember.run(group.id,target);
    }
    record.run(id,actor,target,at,action,assigning ? null : reason,JSON.stringify(details));
    onAction(action,actor,target,assigning ? null : reason,details);
    return { applied:true };
  }
  return { role, active, act, voidGame, reasons, hold, notAccepted };
}
