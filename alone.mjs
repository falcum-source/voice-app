// Alone in a server's voice room for too long: taken out by the server. The app does this itself after 5 minutes,
// with a "Still there?" popup a minute before (VoiceController.aloneLimit); this catches everyone the app can't:
// apps from before that (not updated yet, a website tab opened earlier) and copies of someone left behind by a closed
// or crashed app. It looks once a minute, so it never comes before the app, which shows its own popup first.
// "Stay" in that popup tells the server (stay), and the time starts again here too. DM and group calls aren't checked.

/// [liveKit]: rooms() (names of running rooms) and participants(room) and removeParticipant(room, id).
/// [limitMs]: how long someone may be alone before being taken out. [onRemoved](room, id): after taking someone out.
export function aloneWatch({ liveKit, limitMs, now = Date.now, prefix = 'room_', ownsRoom = () => true, onRemoved = () => {} }) {
  // Room name → who is alone in it and since when (first seen alone, or their last "Stay").
  const alone = new Map();
  let checking = false;
  return {
    async check() {
      if (checking || !liveKit?.ready || !liveKit.rooms) return;
      checking = true;
      try {
        const names = (await liveKit.rooms()).filter(name => name.startsWith(prefix) && ownsRoom(name));
        const running = new Set(names);
        for (const name of alone.keys()) if (!running.has(name)) alone.delete(name);
        await Promise.allSettled(names.map(async name => {
          const ids = [...new Set(await liveKit.participants(name))];
          if (ids.length !== 1) { alone.delete(name); return; }
          const was = alone.get(name);
          if (!was || was.id !== ids[0]) { alone.set(name, { id: ids[0], since: now() }); return; }
          if (now() - was.since < limitMs) return;
          // Keep the original deadline on failure so the next check retries.
          if (await liveKit.removeParticipant(name, ids[0]) === false) return;
          alone.delete(name);
          onRemoved(name, ids[0]);
        }));
      } catch {
        // LiveKit didn't answer: try again next time.
      } finally {
        checking = false;
      }
    },
    // A join and leave can both happen between polls. Discard the old stretch of time alone.
    reset(room) { alone.delete(room); },
    // "Stay" in the app's popup: [userId]'s time alone in [room] starts again.
    stay(room, userId) {
      const was = alone.get(room);
      if (was?.id === userId) was.since = now();
    },
  };
}
