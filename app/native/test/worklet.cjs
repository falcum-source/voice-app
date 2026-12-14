// Exercise both AudioWorklet processors with and without Rust, including live reconfiguration.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const processors = {};
globalThis.AudioWorkletProcessor = class { port = {}; };
globalThis.registerProcessor = (name, ctor) => processors[name] = ctor;
globalThis.sampleRate = 48000;
globalThis.currentTime = 0;
require('../../web/noise/gate-worklet.js');
require('../../web/noise/voice-worklet.js');
const audioWasm = fs.readFileSync(__dirname + '/../../web/noise/audio.wasm');
for (const name of ['destinova-voice', 'destinova-gate']) {
  const voice = name === 'destinova-voice';
  const options = voice ? { boost: 2, level: true, comp: true } :
    { openDb: -42, closeDb: -52, holdMs: 350, minBlocks: 4, warmMs: 3000, warmDb: -32 };
  const make = bytes => new processors[name]({ processorOptions: { ...options, audioWasm: bytes } });
  const js = make(new Uint8Array(1)), rust = make(audioWasm);
  assert(!js.rust && rust.rust);
  const x = new Float32Array(128), a = x.slice(), b = x.slice();
  let worst = 0, peak = 0;
  for (let k = 0; k < 3000; ++k) {
    globalThis.currentTime = k * 128 / sampleRate;
    if (k === 1100) {
      const settings = voice ? { boost: 3, eqMid: 6, comp: true } :
        { openDb: -37, closeDb: -48, holdMs: 300, minBlocks: 4 };
      for (const p of [js, rust]) p.port.onmessage({ data: settings });
    }
    for (let i = 0; i < x.length; ++i) x[i] = Math.sin((k * 128 + i) * 0.057) * (k % 800 < 400 ? 0.35 : 0.001);
    const input = k % 90 ? [[x]] : [[]];
    js.process(input, [[a]]);
    rust.process(input, [[b]]);
    for (let i = 0; i < x.length; ++i) {
      worst = Math.max(worst, Math.abs(a[i] - b[i]));
      peak = Math.max(peak, Math.abs(b[i]));
    }
  }
  console.log(name, 'peak', peak, 'max difference', worst);
  assert(peak > 0 && worst < (voice ? 0.001 : 1e-6));
  globalThis.currentTime = 0;
}
