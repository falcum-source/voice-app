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
      if (!entry) map.set(id, entry = { version: floor, dms: floor, pings: floor, settings: floor, waiters: new Set(), ...fresh() });
      entry.at = now();
      return entry;
    },
    // One of the thing's counters (version, dms, pings, settings), also for things without an entry.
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
