// Music in voice rooms: anyone in a server's voice room can add a song (an audio file) to the room's queue, and every
// app in the room plays it at the same moment, like listening together. The server only keeps the queue and where the
// song is up to; each app plays the file itself (so it sounds as good as the file, and nobody's microphone carries it).
//
// - The queue lives in memory, per room, and its files in `dir` (emptied when the server starts). A room nobody has
//   been in for a couple of minutes loses its queue and files.
// - Where the song is: `startedAt` (server time it would have started, had it never paused) or `pausedAt` (how far in
//   it is, paused). Answers carry `position` as of that moment, so apps don't need the same clock as the server.
// - The next song starts when the song's length (an app says it once it has loaded) has passed, or when an app says
//   it ended (no earlier than its length allows, so one app's hiccup doesn't skip it for everyone).
// - Apps wait on GET .../music with the mark they last saw, like the group's live marks, so a change shows at once.
import { randomBytes, randomUUID } from 'node:crypto';
import { mkdirSync, rmSync, writeFileSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { liveEntries } from './live.mjs';

export const MAX_SONG_BYTES = 25 * 1024 * 1024;
export const MAX_QUEUE = 30;
const WAIT_MS = 25000;
// How long a soundboard play stays in the room's state: long enough for every waiting app to hear of it.
const PLAY_KEEP_MS = 10000;

// What kind of audio some bytes are, from their first bytes (undefined for anything else).
export function audioType(bytes) {
  const b = bytes;
  const at = (offset, text) => b.length >= offset + text.length && b.toString('latin1', offset, offset + text.length) === text;
  if (at(0, 'ID3') || (b.length > 2 && b[0] === 0xff && (b[1] & 0xe0) === 0xe0 && (b[1] & 0x06) !== 0)) {
    return 'audio/mpeg';
  }
  if (b.length > 2 && b[0] === 0xff && (b[1] & 0xf6) === 0xf0) return 'audio/aac'; // ADTS: MP3's frame sync, layer 00
  if (at(0, 'OggS')) return 'audio/ogg';
  if (at(0, 'fLaC')) return 'audio/flac';
  if (at(0, 'RIFF') && at(8, 'WAVE')) return 'audio/wav';
  if (at(4, 'ftyp')) return 'audio/mp4';
  if (b.length > 4 && b.readUInt32BE(0) === 0x1a45dfa3) return 'audio/webm';
  return undefined;
}

// A song's name from what the app sent (usually the file's name): no folder, no extension, tidy spaces.
export function songTitle(value) {
  const name = String(value ?? '').split(/[\\/]/).pop().replace(/\.[A-Za-z0-9]{1,5}$/, '').replace(/[_\s]+/g, ' ').trim();
  return (name || 'Untitled').slice(0, 100);
}

export function createMusic({ now = () => Date.now(), dir, occupied = async () => null, idleChecks = 2 } = {}) {
  dir = resolve(dir);
  rmSync(dir, { recursive: true, force: true });
  mkdirSync(dir, { recursive: true });
  const rooms = new Map(); // room id → { queue: [song], startedAt, pausedAt, timer, empty }
  const songs = new Map(); // song id → { song, roomId }
  const plays = new Map(); // room id → soundboard sounds played in the last few seconds (see soundboard.mjs)
  const lives = liveEntries(now);
  const boot = randomBytes(4).toString('hex');
  const markOf = roomId => `${boot}.${lives.value(roomId)}`;

  function changed(roomId) {
    const entry = lives.entry(roomId);
    entry.version = lives.next();
    for (const wake of entry.waiters) wake();
    entry.waiters.clear();
  }
  const fileOf = song => join(dir, song.id);
  function dropSong(song) {
    songs.delete(song.id);
    rmSync(fileOf(song), { force: true });
  }
  // How far into the first song the room is, in ms.
  const position = room => room.pausedAt ?? Math.max(0, now() - room.startedAt);

  // The first song (if any) starts from the beginning, and the next one is due when its length has passed.
  function startFirst(roomId, room) {
    clearTimeout(room.timer);
    room.timer = null;
    room.pausedAt = null;
    room.startedAt = now();
    if (!room.queue.length) {
      rooms.delete(roomId);
    } else {
      schedule(roomId, room);
    }
    changed(roomId);
  }
  function schedule(roomId, room) {
    clearTimeout(room.timer);
    room.timer = null;
    const song = room.queue[0];
    if (!song?.duration || room.pausedAt != null) return;
    const left = song.duration - position(room) + 1500; // a little late, so every app has finished it
    room.timer = setTimeout(() => {
      if (room.queue[0] === song) next(roomId, room);
    }, Math.max(0, left));
    room.timer.unref?.();
  }
  function next(roomId, room) {
    const done = room.queue.shift();
    if (done) dropSong(done);
    startFirst(roomId, room);
  }

  // The room's recent soundboard plays, dropping old ones.
  function recentPlays(roomId) {
    const recent = (plays.get(roomId) ?? []).filter(play => now() - play.at < PLAY_KEEP_MS);
    if (recent.length) plays.set(roomId, recent);
    else plays.delete(roomId);
    return recent;
  }

  function state(roomId) {
    const room = rooms.get(roomId);
    const played = recentPlays(roomId);
    const queue = (room?.queue ?? []).map(song => ({
      id: song.id, title: song.title, by: song.by, url: `/api/music/${song.id}/${song.key}`,
      ...(song.duration && { duration: song.duration }),
    }));
    return {
      mark: markOf(roomId),
      queue,
      ...(queue.length && { position: position(room), paused: room.pausedAt != null }),
      // Only there when a sound was played lately, so the answers apps from before the soundboard get don't change.
      ...(played.length && { soundboard: played }),
    };
  }

  // Rooms with music that nobody is in any more lose it (once `occupied` has said so `idleChecks` times in a row).
  async function sweep() {
    for (const roomId of [...plays.keys()]) recentPlays(roomId);
    for (const [roomId, room] of rooms) {
      const inRoom = await occupied(roomId).catch(() => null);
      if (inRoom == null) continue; // voice isn't set up, or didn't answer: leave it be
      room.empty = inRoom ? 0 : (room.empty ?? 0) + 1;
      if (room.empty >= idleChecks) clear(roomId);
    }
  }
  const sweeper = setInterval(() => void sweep(), 60e3);
  sweeper.unref?.();

  function clear(roomId) {
    const room = rooms.get(roomId);
    if (!room) return;
    clearTimeout(room.timer);
    for (const song of room.queue) dropSong(song);
    rooms.delete(roomId);
    changed(roomId);
  }

  return {
    state,
    sweep,
    clear,
    // Waits until the room's music changes (or a while passes) when the app already has `mark`.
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
    // Adds a song to the end of the queue; it plays at once if the queue was empty. Returns null when the queue is full.
    add(roomId, { bytes, type, title, by }) {
      let room = rooms.get(roomId);
      if (room && room.queue.length >= MAX_QUEUE) return null;
      const song = { id: randomUUID(), key: randomBytes(16).toString('base64url'), title, by, type, size: bytes.length };
      writeFileSync(fileOf(song), bytes);
      songs.set(song.id, { song, roomId });
      if (!room) rooms.set(roomId, room = { queue: [], startedAt: now(), pausedAt: null, timer: null, empty: 0 });
      room.queue.push(song);
      if (room.queue.length === 1) startFirst(roomId, room);
      else changed(roomId);
      return song;
    },
    // A soundboard sound was played in the room: every app waiting on the room's music hears of it now. `play` is
    // { id, soundId, name, emoji, url, by }; it's kept (with when it was played) for a few seconds.
    played(roomId, play) {
      plays.set(roomId, [...recentPlays(roomId), { ...play, at: now() }].slice(-20));
      changed(roomId);
    },
    // pause, resume, skip (the song playing, if it's `songId`), seek (to `position` ms), remove (a song in the queue).
    control(roomId, { action, songId, position: to }) {
      const room = rooms.get(roomId);
      const first = room?.queue[0];
      if (!room || !first) return false;
      switch (action) {
        case 'pause':
          if (room.pausedAt != null) return true;
          room.pausedAt = position(room);
          break;
        case 'resume':
          if (room.pausedAt == null) return true;
          room.startedAt = now() - room.pausedAt;
          room.pausedAt = null;
          break;
        case 'seek': {
          const at = Math.max(0, Math.min(Number(to) || 0, first.duration ?? Infinity));
          if (room.pausedAt != null) room.pausedAt = at;
          else room.startedAt = now() - at;
          break;
        }
        case 'skip':
          if (songId && songId !== first.id) return true; // someone else skipped it already
          next(roomId, room);
          return true;
        case 'remove': {
          const index = room.queue.findIndex(song => song.id === songId);
          if (index < 0) return true;
          if (index === 0) {
            next(roomId, room);
            return true;
          }
          dropSong(room.queue.splice(index, 1)[0]);
          break;
        }
        default:
          return false;
      }
      schedule(roomId, room);
      changed(roomId);
      return true;
    },
    // An app has loaded the song and knows how long it is: the first answer counts.
    duration(roomId, songId, ms) {
      const room = rooms.get(roomId);
      const song = room?.queue.find(s => s.id === songId);
      const length = Math.round(Number(ms));
      if (!song || song.duration || !(length > 0 && length < 24 * 3600e3)) return;
      song.duration = length;
      if (song === room.queue[0]) schedule(roomId, room);
      changed(roomId);
    },
    // An app finished the song: the next one starts, unless it's too early for that (that app was ahead or jumped).
    ended(roomId, songId) {
      const room = rooms.get(roomId);
      const first = room?.queue[0];
      if (!first || first.id !== songId || room.pausedAt != null) return;
      const early = first.duration ? first.duration - 5000 : 5000;
      if (position(room) < early) return;
      next(roomId, room);
    },
    // A song's file, by its id and key (the key is in the address the apps are given, so the players need no sign-in).
    file(songId, key) {
      const found = songs.get(songId);
      if (!found || found.song.key !== key) return null;
      return { type: found.song.type, path: fileOf(found.song) };
    },
    stop() { clearInterval(sweeper); for (const room of rooms.values()) clearTimeout(room.timer); },
  };
}
