import { growthSamples } from '../core.mjs';
import test from 'node:test';
import assert from 'node:assert/strict';
import { pictureType, videoType, audioType as recordingType } from '../chat.mjs';
import { audioType, audioLength } from '../soundboard.mjs';
import { xpForLevel, xpToNext, levelOf, MAX_LEVEL } from '../levels.mjs';
import { timeline } from '../invite-card.mjs';

test('XP at each boundary, including the cap', () => {
  let total = 0;
  for (let level = 0; level <= MAX_LEVEL; level++) {
    const next = 5 * level ** 2 + 50 * level + 100;
    assert.equal(xpForLevel(level), total);
    assert.equal(xpToNext(level), next);
    assert.deepEqual(levelOf(total), { level, into: 0, next });
    assert.deepEqual(levelOf(total + next - 1), { level, into: next - 1, next });
    total += next;
  }
  assert.equal(levelOf(total).level, MAX_LEVEL);
  assert.deepEqual(levelOf(-1), levelOf(0));
});

test('recordings and sound files retain different signature rules', () => {
  const adts = Buffer.alloc(12);
  adts.set([0xff, 0xf1]);
  assert.equal(audioType(adts), 'audio/aac');
  assert.equal(recordingType(adts), 'audio/mpeg');
  assert.equal(recordingType(adts.subarray(0, 11)), undefined);
  const movie = Buffer.from('0000ftypqt  ');
  assert.equal(videoType(movie), 'video/quicktime');
  assert.equal(recordingType(movie), 'audio/mp4');
  assert.equal(pictureType(Buffer.from('RIFF0000WEBP')), 'image/webp');
  assert.equal(pictureType(Buffer.alloc(0)), undefined);
});

test('truncated audio, a VBR header and scratch buffer reuse', () => {
  const frame = Buffer.alloc(1024 * 1024);
  frame.set([0xff, 0xfb, 0x90, 0]);
  frame.write('Xing', 36);
  frame.writeUInt32BE(1, 40);
  frame.writeUInt32BE(100, 44);
  assert.equal(audioLength(frame), 2612);
  assert.equal(audioLength(frame.subarray(0, 47)), undefined);
  for (const type of ['audio/ogg', 'audio/mp4', 'audio/mpeg', 'audio/wav']) {
    assert.equal(audioLength(Buffer.alloc(12, 0xff), type), undefined);
  }
  assert.equal(pictureType(Buffer.from('GIF89a')), 'image/gif');
});

test('independent invite animations share a loop and respect the frame limit', () => {
  const track = (...delays) => ({ pictures: Array(delays.length), delays });
  assert.deepEqual(timeline(track(40, 40), track(60, 60)), {
    bannerAt: [0, 1, 1, 0, 1, 0, 0, 1],
    iconAt: [0, 0, 1, 1, 0, 0, 1, 1],
    delays: [40, 20, 20, 40, 40, 20, 20, 40],
  });
  const result = timeline(track(20, 20), track(4000, 4000));
  assert.equal(result.delays.length, 200);
  assert.equal(result.delays.reduce((sum, d) => sum + d), 8000);
  assert.deepEqual(timeline(null, null), { bannerAt: [0], iconAt: [0], delays: [20] });
});

test('growth buckets weight minutes, exclude missing voice counts and retain zeroes', () => {
  const row = (at, minutes, online, voice) => ({
    at, minutes, online_avg: online, online_peak: online + 1,
    voice_avg: voice, voice_peak: voice, rooms_peak: voice == null ? null : Math.min(1, voice),
  });
  const samples = [row(0, 4, 99, 99), row(2, 1, 2, null), row(10, 3, 5, 3),
    row(15, 2, 1, null), row(35, 5, 1, 0)];
  const intervals = [0, 10, 20, 30].map(from => ({ from, to: from + 10 }));
  const missing = { voiceAvg: null, voicePeak: null, roomsPeak: null, voiceHours: null };
  assert.deepEqual(growthSamples(samples, intervals), [
    { onlineAvg: 4.3, onlinePeak: 6, voiceAvg: 3, voicePeak: 3, roomsPeak: 1, voiceHours: 0.2 },
    { onlineAvg: 1, onlinePeak: 2, ...missing },
    { onlineAvg: null, onlinePeak: null, ...missing },
    { onlineAvg: 1, onlinePeak: 2, voiceAvg: 0, voicePeak: 0, roomsPeak: 0, voiceHours: 0 },
  ]);
});

test('growth summary uses raw weights across intervals with array and object SQLite rows', () => {
  const rows = [[1, 1, 8, 10, null, null, null], [2, 2, 1, 1, 1, 2, 1], [3, 7, 4, 5, 3, 4, 2]];
  const objects = rows.map(([at, minutes, online_avg, online_peak, voice_avg, voice_peak, rooms_peak]) =>
    ({ at, minutes, online_avg, online_peak, voice_avg, voice_peak, rooms_peak }));
  const intervals = [{ from: 0, to: 2 }, { from: 2, to: 3 }];
  const expected = [...growthSamples(objects, intervals), {
    onlineAvg: 3.8, onlinePeak: 10, voiceAvg: 2.6, voicePeak: 4, roomsPeak: 2, voiceHours: 0.4,
  }];
  for (const input of [rows, objects]) assert.deepEqual(growthSamples(input, intervals, true), expected);
  assert.deepEqual(growthSamples([], intervals, true).at(-1), growthSamples([], intervals)[0]);
});
