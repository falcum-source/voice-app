// The soundboard: each server keeps a few short sounds (a name, an emoji and an audio file). Anyone in a voice room
// can play one, and every app in the room plays it once, at each person's own soundboard volume. The play goes out
// on what apps in the room wait on (room-sounds.mjs `played`), so they hear of it at once; apps from before the
// soundboard just see an extra field and carry on.
//
// The files are small, so they're kept in the database like server emojis. A sound's file is fetched by an address
// with a key in it, so the apps' players, which can't sign in, can play it straight from the server.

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

// How long a sound file plays, in ms, read from its headers; undefined when it can't be told (the apps stop any
// sound after MAX_SOUND_MS anyway, so an unreadable length can't be used to play something long).
export function audioLength(bytes, type = audioType(bytes)) {
  try {
    switch (type) {
      case 'audio/wav': return wavLength(bytes);
      case 'audio/mpeg': return mp3Length(bytes);
      case 'audio/ogg': return oggLength(bytes);
      case 'audio/mp4': return mp4Length(bytes);
      default: return undefined;
    }
  } catch {
    return undefined; // a cut-off or odd file: not readable here
  }
}

const tag = (b, at, text) => b.toString('latin1', at, at + text.length) === text;

// WAV: the data chunk's size over the bytes per second the fmt chunk gives.
function wavLength(b) {
  let byteRate;
  for (let at = 12; at + 8 <= b.length;) {
    const size = b.readUInt32LE(at + 4);
    if (tag(b, at, 'fmt ')) byteRate = b.readUInt32LE(at + 16);
    if (tag(b, at, 'data') && byteRate) return Math.round(Math.min(size, b.length - at - 8) / byteRate * 1000);
    at += 8 + size + (size & 1);
  }
  return undefined;
}

// MP3: the frame count a VBR header (Xing/Info or VBRI) gives, or else the size over the first frame's bit rate.
const MP3_RATES = {
  1: [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320],
  2: [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160],
};
function mp3Length(b) {
  let at = 0;
  if (tag(b, 0, 'ID3')) {
    at = 10 + ((b[6] & 0x7f) << 21 | (b[7] & 0x7f) << 14 | (b[8] & 0x7f) << 7 | (b[9] & 0x7f)) + (b[5] & 0x10 ? 10 : 0);
  }
  // The first frame: its sync bits, layer III.
  while (at + 4 <= b.length && !(b[at] === 0xff && (b[at + 1] & 0xe0) === 0xe0 && (b[at + 1] & 0x06) === 0x02)) at++;
  if (at + 4 > b.length) return undefined;
  const version = (b[at + 1] >> 3) & 3; // 3: MPEG 1, 2: MPEG 2, 0: MPEG 2.5
  const mpeg1 = version === 3;
  const kbps = MP3_RATES[mpeg1 ? 1 : 2][b[at + 2] >> 4];
  const rate = [44100, 48000, 32000][(b[at + 2] >> 2) & 3] / (mpeg1 ? 1 : version === 2 ? 2 : 4);
  if (!kbps || !rate || version === 1) return undefined;
  const samples = mpeg1 ? 1152 : 576;
  const mono = (b[at + 3] >> 6) === 3;
  const xing = at + 4 + (mpeg1 ? (mono ? 17 : 32) : (mono ? 9 : 17));
  if ((tag(b, xing, 'Xing') || tag(b, xing, 'Info')) && b.readUInt32BE(xing + 4) & 1) {
    return Math.round(b.readUInt32BE(xing + 8) * samples / rate * 1000);
  }
  if (tag(b, at + 36, 'VBRI')) return Math.round(b.readUInt32BE(at + 36 + 14) * samples / rate * 1000);
  return Math.round((b.length - at) * 8 / kbps);
}

// OGG (Vorbis or Opus): the last page's sample position over the sample rate the first page gives.
function oggLength(b) {
  const first = 27 + b[26];
  let rate, skip = 0;
  if (b[first] === 1 && tag(b, first + 1, 'vorbis')) rate = b.readUInt32LE(first + 12);
  else if (tag(b, first, 'OpusHead')) [rate, skip] = [48000, b.readUInt16LE(first + 10)];
  if (!rate) return undefined;
  const last = b.lastIndexOf('OggS', b.length - 4, 'latin1');
  if (last < 0 || last + 14 > b.length) return undefined;
  const position = Number(b.readBigInt64LE(last + 6));
  return position > 0 ? Math.round((position - skip) / rate * 1000) : undefined;
}

// M4A: the movie header's duration over its time scale.
function mp4Length(b) {
  const box = (from, to, name) => {
    for (let at = from; at + 8 <= to;) {
      const size = b.readUInt32BE(at);
      if (tag(b, at + 4, name)) return { start: at + 8, end: Math.min(to, at + size) };
      if (size < 8) return undefined;
      at += size;
    }
    return undefined;
  };
  const moov = box(0, b.length, 'moov');
  const mvhd = moov && box(moov.start, moov.end, 'mvhd');
  if (!mvhd) return undefined;
  const v1 = b[mvhd.start] === 1;
  const scale = b.readUInt32BE(mvhd.start + (v1 ? 20 : 12));
  const duration = v1 ? Number(b.readBigUInt64BE(mvhd.start + 24)) : b.readUInt32BE(mvhd.start + 16);
  return scale ? Math.round(duration / scale * 1000) : undefined;
}
