// Time spent in calls together: once a minute the server looks at who is in each voice room and call, and every two
// people in the same one get the time since the last look added to their time together (shown on each other's
// profile cards). Only counted while the server is watching: a gap (the server restarting) adds at most [maxStepMs].

/// [liveKit]: rooms() (names of running rooms) and participants(room). [add](a, b, ms): a and b (a < b) were in a
/// call together for ms more. Rooms with more than [maxPeople] aren't counted (too many pairs; a big event).
/// [each](name, ids, ms): everyone in each room (any number of people), for the servers' dashboards; [done]() after
/// each look.
export function togetherWatch({ liveKit, add, each = null, done = null, ownsRoom = () => true, now = Date.now, maxStepMs = 2 * 60e3, maxPeople = 40 }) {
  let lastAt = null;
  let checking = false;
  return {
    async check() {
      if (checking || !liveKit?.ready || !liveKit.rooms) return;
      checking = true;
      try {
        const t = now();
        const step = lastAt == null ? 0 : Math.min(t - lastAt, maxStepMs);
        lastAt = t;
        if (step <= 0) return;
        const names = (await liveKit.rooms()).filter(name => name.startsWith('room_') || name.startsWith('call_'));
        const pairs = new Set(); // someone in two places with the same person counts once
        for (const name of names) {
          if (!ownsRoom(name)) continue;
          const ids = [...new Set(await liveKit.participants(name))].sort();
          if (ids.length && each) {
            try { each(name, ids, step); } catch { /* the dashboard's record isn't worth stopping for */ }
          }
          if (ids.length < 2 || ids.length > maxPeople) continue;
          for (let i = 0; i < ids.length; i++) for (let j = i + 1; j < ids.length; j++) pairs.add(`${ids[i]}\n${ids[j]}`);
        }
        for (const pair of pairs) add(...pair.split('\n'), step);
        done?.();
      } catch {
        // LiveKit didn't answer: this minute isn't counted.
      } finally {
        checking = false;
      }
    },
  };
}
