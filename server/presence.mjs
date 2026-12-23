// Who's online, passed on from one copy of the server to the next. It's only kept in memory (see `lastSeen` in
// app.mjs), so after an update or a restart everyone used to count as offline: each person coming back "came online",
// and everybody who was back already loaded all their servers and lists again, once for every one of them.
//
// Every copy leaves a note in the database: when each person online was last heard from, and who has stepped away. A
// copy that just started reads it at the first requests it gets, not when it starts: a live update starts the new copy
// before the old one is told to finish. From there on the usual rules hold: whoever doesn't come back shows as offline
// a minute after they were last heard from. Songs, games and streams aren't in it: the apps say those again.

const NEW_COPY_MS = 3 * 60e3; // how long after its start a copy still looks for a note
const HANDED_OVER_MS = 5 * 60e3; // told it's being replaced, a copy leaves the note alone for this long
// The apps say again every five minutes that someone is away. Passed on and not said again in this time, it's over:
// they may have come back just as the server changed.
const AWAY_AGAIN_MS = 6 * 60e3;

export function presenceNote({ db, now, onlineMs, lastSeen, away }) {
  db.exec('CREATE TABLE IF NOT EXISTS server_keys (name TEXT PRIMARY KEY, value TEXT NOT NULL)');
  const put = db.prepare(`INSERT OR REPLACE INTO server_keys (name, value)
    VALUES ('presence_at', ?), ('presence', ?), ('presence_away', ?)`);
  const putAway = db.prepare("INSERT OR REPLACE INTO server_keys (name, value) VALUES ('presence_away', ?)");
  const get = db.prepare('SELECT value FROM server_keys WHERE name = ?');
  // Of the people in a note, those who can still be online: not signed out everywhere, their account not closed.
  const known = db.prepare(`SELECT id, status FROM users WHERE id IN (SELECT value FROM json_each(?))
    AND delete_at IS NULL AND id IN (SELECT user_id FROM sessions)`);
  const started = now();
  let handedOver = -Infinity;
  let readAt = 0; // the newest note read (or written) here
  let asked = false; // whether anyone asked this copy for anything yet
  let awayWritten = null;
  const expected = new Map(); // people from a note who haven't asked for anything here yet → the status they had chosen
  const awayUntil = new Map(); // people away from a note → when that's over, unless their app says it again

  // Another copy may be writing just now, or a note may not be readable: then it's as if there was none.
  const attempt = work => { try { return work(); } catch { return undefined; } };

  function save() {
    const at = now();
    if (at - handedOver < HANDED_OVER_MS) return; // the new copy's note is the right one by now
    const online = {};
    for (const [id, seen] of lastSeen) if (at - seen <= onlineMs) online[id] = seen;
    if (!Object.keys(online).length) return;
    attempt(() => {
      const list = JSON.stringify([...away]);
      put.run(String(at), JSON.stringify(online), list);
      readAt = at;
      awayWritten = list;
    });
  }

  return {
    save,
    // This copy is about to be replaced: its last word.
    handOver() {
      save();
      handedOver = now();
    },
    // Someone this copy hasn't heard from yet asked for something: takes over whoever the other copy had online that
    // isn't known here. Gives those whose friends and servers have to hear it (nobody when nothing was asked here yet:
    // then no app can have an older answer).
    read() {
      const first = !asked;
      asked = true;
      if (now() - started > NEW_COPY_MS) return [];
      return attempt(() => {
        const at = Number(get.get('presence_at')?.value);
        if (!(at > readAt)) return [];
        readAt = at;
        const online = JSON.parse(get.get('presence').value);
        const awayThen = new Set(attempt(() => JSON.parse(get.get('presence_away').value)));
        const added = [];
        for (const { id, status } of known.all(JSON.stringify(Object.keys(online)))) {
          const seen = online[id];
          if (lastSeen.has(id) || !Number.isFinite(seen) || seen > now() || now() - seen > onlineMs) continue;
          lastSeen.set(id, seen);
          expected.set(id, status);
          if (awayThen.has(id)) {
            away.add(id);
            awayUntil.set(id, now() + AWAY_AGAIN_MS);
          }
          added.push(id);
        }
        return first ? [] : added;
      }) ?? [];
    },
    // Someone asked for something here, with [status] chosen: whether what was told about them from a note has changed
    // since (they chose another status while the old copy still ran).
    changedSince(userId, status) {
      if (!expected.size || !expected.has(userId)) return false;
      const was = expected.get(userId);
      expected.delete(userId);
      return was !== status;
    },
    // Whether someone is away was said (or taken back) here: in the note at once, so nobody is stuck as idle by an old one.
    awaySaid(userId) {
      awayUntil.delete(userId);
      const list = JSON.stringify([...away]);
      if (list === awayWritten || now() - handedOver < HANDED_OVER_MS) return;
      attempt(() => {
        putAway.run(list);
        awayWritten = list;
      });
    },
    // People whose app didn't say again that they're away: they aren't any more.
    awayOver() {
      const over = [];
      for (const [id, until] of awayUntil) {
        if (now() < until) continue;
        awayUntil.delete(id);
        if (away.delete(id)) over.push(id);
      }
      return over;
    },
    // Not online any more: nothing from a note is waited for.
    forget(userId) {
      expected.delete(userId);
      awayUntil.delete(userId);
    },
  };
}
