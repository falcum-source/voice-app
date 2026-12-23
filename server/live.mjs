// Older iOS builds refresh an idle chat only after a successful wait. Some networks close the
// connection before that reply. After two interrupted waits on the same chat and sign-in,
// answer a little before the observed cutoff for five minutes, then try the usual wait again.
export function chatWaits(now, usualMs) {
  const recent = new Map();
  return {
    start(session, channel) {
      const start = now();
      const last = recent.get(session);
      const same = last && last.channel === channel && last.until > start;
      const ms = same ? last.ms : usualMs;
      return {
        ms,
        finish(interrupted) {
          // A newer wait may already have recorded its own outcome.
          if (recent.get(session) !== last) return;
          if (!interrupted) {
            if (ms === usualMs) recent.delete(session);
            return;
          }
          const end = now();
          const elapsed = end - start;
          // Opening another chat or putting the app away also cancels a wait.
          if (elapsed < 2000 || elapsed >= ms) return;
          // A failed request backs off for at least 2s. An immediate restart is usually navigation.
          const repeated = same && start - last.end >= 1000;
          const cutoff = repeated ? Math.min(last.cutoff, elapsed) : elapsed;
          if (recent.size >= 10000 && !last) recent.delete(recent.keys().next().value);
          recent.set(session, { channel, end, cutoff, until: end + (repeated ? 300e3 : 60e3),
            ms: repeated ? Math.floor(cutoff * 0.75) : usualMs });
        },
      };
    },
    prune() {
      const t = now();
      for (const [session, info] of recent) if (info.until <= t) recent.delete(session);
    },
  };
}

// What long-poll waits follow (a channel, a group, a person's calls): an entry per thing with its version and the
// requests waiting on it. Entries nobody waits on are dropped after a while (prune), so the map doesn't keep one for
// every channel, group and person ever followed.
//
// Versions come from one counter that only goes up, and a thing with no entry reads as `floor` (the counter when
// entries were last dropped). So a thing's version never goes back to one a waiting app already saw: dropping an entry
// can at most make an app look once more (its mark differs), never miss a change.
export function liveEntries(now, { idleMs = 10 * 60e3, busy = () => false, fresh = () => ({}) } = {}) {
  const map = new Map();
  let seq = 0;
  let floor = 0;
  return {
    map,
    // The thing's entry, made if needed (as it stands now: no change).
    entry(id) {
      let entry = map.get(id);
      if (!entry) map.set(id, entry = { version: floor, content: floor, reads: floor, dms: floor, pings: floor, settings: floor, waiters: new Set(), ...fresh() });
      entry.at = now();
      return entry;
    },
    // One of the thing's counters (version, content, reads, dms, pings, settings), also for things without an entry.
    value: (id, field = 'version') => map.get(id)?.[field] ?? floor,
    // A new value for a counter that changed.
    next: () => ++seq,
    delete: id => map.delete(id),
    // Answers every waiting request now (the server is about to stop for an update).
    wakeAll() {
      for (const entry of map.values()) {
        const waiters = [...entry.waiters];
        entry.waiters.clear();
        for (const wake of waiters) wake();
      }
    },
    prune() {
      const t = now();
      let dropped = false;
      for (const [id, entry] of map) {
        if (entry.waiters.size || busy(entry) || t - entry.at < idleMs) continue;
        map.delete(id);
        dropped = true;
      }
      if (dropped) floor = seq;
    },
  };
}

// Whether anything was written to the database since: a text that changes with every row this server writes
// (total_changes counts rows deleted along with others too) and with everything another copy of it writes
// (data_version: a live update runs two for a moment). What's kept in memory from the database holds for as long as
// this stays the same. Only keep what was read outside a transaction: undoing one doesn't change it back.
export function writeMark(db) {
  const here = db.prepare('SELECT total_changes() AS n'), elsewhere = db.prepare('PRAGMA data_version');
  return () => `${here.get().n}.${elsewhere.get().data_version}`;
}

// The version (of [lives], see above) from which on another copy of the server has written nothing: a live update runs
// two for a moment, and what the other one writes isn't told here.
export function copyWrites(db, lives) {
  const written = db.prepare('PRAGMA data_version');
  let mark = written.get().data_version, version = 0;
  return () => {
    const current = written.get().data_version;
    if (current !== mark) {
      mark = current;
      version = lives.next();
    }
    return version;
  };
}
