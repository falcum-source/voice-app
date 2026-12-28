// The soundboard: each server keeps a few short sounds (a name, an emoji and an audio file). Anyone in a voice room
// can play one, and every app in the room plays it once, at each person's own soundboard volume. The play goes out
// on what apps in the room wait on (room-sounds.mjs `played`), so they hear of it at once; apps from before the
// soundboard just see an extra field and carry on.
//
// The files are small, so they're kept in the database like server emojis. A sound's file is fetched by an address
// with a key in it, so the apps' players, which can't sign in, can play it straight from the server.

import { audioType } from './core.mjs';
export { audioType, audioLength } from './core.mjs';

export const MAX_SOUNDS = 24;
export const MAX_SOUND_BYTES = 1024 * 1024;
export const MAX_SOUND_MS = 5000;
// How long one person waits between sounds, so nobody can drown out the room.
export const SOUND_COOLDOWN_MS = 3000;

const SOUND_TYPES = ['audio/mpeg', 'audio/ogg', 'audio/wav', 'audio/mp4'];

// What kind of sound file this is (MP3, OGG, WAV or M4A), from its first bytes; undefined for anything else.
export function soundType(bytes) {
  const type = audioType(bytes);
  return SOUND_TYPES.includes(type) ? type : undefined;
}

// A sound's name: what was typed, tidied (no folder or extension when it came from a file's name), 1 to 32 characters.
export function soundName(value) {
  const name = String(value ?? '').split(/[\\/]/).pop().replace(/\.(mp3|ogg|oga|opus|wav|m4a)$/i, '')
    .replace(/[_\s]+/g, ' ').trim();
  return [...name].slice(0, 32).join('');
}
