// What apps in a voice room wait on for soundboard plays (see soundboard.mjs): GET /api/rooms/:id/music, with the
// mark they last saw, answers as soon as someone plays a sound. (It's called "music" because rooms used to have a
// shared music queue, since removed; apps already out there still ask there, and get an empty queue.)
import { randomBytes } from 'node:crypto';
import { liveEntries } from './live.mjs';

const WAIT_MS = 25000;
// How long a soundboard play stays in the room's state: long enough for every waiting app to hear of it.
const PLAY_KEEP_MS = 10000;

export function createRoomSounds({ now = () => Date.now() } = {}) {
  const plays = new Map(); // room id → soundboard sounds played in the last few seconds
  const lives = liveEntries(now);
  const boot = randomBytes(4).toString('hex');
  const markOf = roomId => `${boot}.${lives.value(roomId)}`;

  function changed(roomId) {
    const entry = lives.entry(roomId);
    entry.version = lives.next();
    for (const wake of entry.waiters) wake();
    entry.waiters.clear();
  }

  // The room's recent soundboard plays, dropping old ones.
  function recentPlays(roomId) {
    const recent = (plays.get(roomId) ?? []).filter(play => now() - play.at < PLAY_KEEP_MS);
    if (recent.length) plays.set(roomId, recent);
    else plays.delete(roomId);
    return recent;
  }

  const sweeper = setInterval(() => { for (const roomId of [...plays.keys()]) recentPlays(roomId); }, 60e3);
  sweeper.unref?.();

  return {
    // `queue` stays (always empty) for apps from when rooms had music; `soundboard` is only there when a sound was
    // played lately.
    state(roomId) {
      const played = recentPlays(roomId);
      return { mark: markOf(roomId), queue: [], ...(played.length && { soundboard: played }) };
    },
    // Waits until a sound is played in the room (or a while passes) when the app already has `mark`.
    wait(roomId, mark, req) {
      if (!mark || mark !== markOf(roomId)) return Promise.resolve();
      return new Promise(resolve => {
        const entry = lives.entry(roomId);
        const done = () => { clearTimeout(timer); entry.waiters.delete(done); req.off('close', done); resolve(); };
        const timer = setTimeout(done, WAIT_MS);
        entry.waiters.add(done);
        req.once('close', done);
      });
    },
    // A soundboard sound was played in the room: every app waiting on it hears of it now. `play` is
    // { id, soundId, name, emoji, url, by }; it's kept (with when it was played) for a few seconds.
    played(roomId, play) {
      plays.set(roomId, [...recentPlays(roomId), { ...play, at: now() }].slice(-20));
      changed(roomId);
    },
    // Answers every waiting app now (the server is about to stop for an update).
    wakeAll: () => lives.wakeAll(),
    clear(roomId) {
      if (plays.delete(roomId)) changed(roomId);
    },
    stop() { clearInterval(sweeper); },
  };
}
