// Built with bash core/build.sh. Node loads the same module on every platform.
import { readFileSync } from 'node:fs';

const module = new WebAssembly.Module(readFileSync(new URL('./core.wasm', import.meta.url)));
export const core = new WebAssembly.Instance(module).exports;

// In the order returned by core/media.rs. Zero means an unrecognized format.
const types = [undefined, 'audio/mpeg', 'audio/ogg', 'audio/wav', 'audio/mp4',
  'audio/webm', 'audio/aac', 'audio/flac', 'image/gif', 'image/png', 'image/jpeg',
  'image/webp', 'video/quicktime', 'video/mp4', 'video/webm'];

// reserve can grow memory, so get the view afterwards. Keep the copy and
// parse synchronous so requests never share a partially written buffer.
function load(bytes) {
  const offset = core.reserve(bytes.length);
  new Uint8Array(core.memory.buffer, offset, bytes.length).set(bytes);
}

function identify(bytes, kind) {
  load(bytes.subarray(0, 12));
  return types[core.identify(kind)];
}

export const audioType = bytes => identify(bytes, 0);
export const recordingType = bytes => identify(bytes, 1);
export const pictureType = bytes => identify(bytes, 2);
export const videoType = bytes => identify(bytes, 3);

export function audioLength(bytes, type = audioType(bytes)) {
  const format = types.indexOf(type);
  if (format < 1 || format > 4) return undefined;
  load(bytes);
  const ms = core.duration(format);
  return Number.isNaN(ms) ? undefined : Math.round(ms);
}

export function readCounters(text, network) {
  load(Buffer.from(text));
  const result = core.counters(network);
  return result ? new Float64Array(core.memory.buffer, result, 3).slice() : null;
}

// Six result fields per interval, followed by ordered SQLite samples.
// The first two result slots hold the bounds until Rust consumes them.
export function growthSamples(rows, intervals, withSummary = false) {
  const results = intervals.length + Number(withSummary);
  const size = results * 6 + rows.length * 7;
  const offset = core.growth_buffer(size);
  const data = new Float64Array(core.memory.buffer, offset, size);
  let i = 0;
  for (const { from, to } of intervals) {
    data[i] = from;
    data[i + 1] = to;
    i += 6;
  }
  i = results * 6;
  for (const row of rows) {
    if (Array.isArray(row)) {
      data.set(row, i);
      if (row[4] == null) data[i + 4] = NaN;
      i += 7;
      continue;
    }
    data[i++] = row.at;
    data[i++] = row.minutes;
    data[i++] = row.online_avg;
    data[i++] = row.online_peak;
    data[i++] = row.voice_avg ?? NaN;
    data[i++] = row.voice_peak ?? 0;
    data[i++] = row.rooms_peak ?? 0;
  }
  core.growth_samples(intervals.length, withSummary);
  const value = index => Number.isNaN(data[index]) ? null : data[index];
  return Array.from({ length: results }, (_, j) => {
    const at = j * 6;
    return {
      onlineAvg: value(at), onlinePeak: value(at + 1),
      voiceAvg: value(at + 2), voicePeak: value(at + 3),
      roomsPeak: value(at + 4), voiceHours: value(at + 5),
    };
  });
}
