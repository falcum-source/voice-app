// Run after native/dfn/build-web.sh. Exercise the real worklet constructor and settings port in Node.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const wasm = new WebAssembly.Module(fs.readFileSync(path.join(__dirname, '../../web/noise/mic-chain.wasm')));
global.AudioWorkletProcessor = class { constructor() { this.port = {}; } };
let Voice;
global.registerProcessor = (name, ctor) => {
  assert.equal(name, 'destinova-voice');
  Voice = ctor;
};
const { MicChain, RustChain } = require('../../web/noise/voice-worklet.js');
global.sampleRate = 48000;
const make = rustModule => new Voice({ processorOptions: { rustModule } });
assert.ok(make(null).chain instanceof MicChain);
assert.ok(make({}).chain instanceof MicChain);
for (const rate of [44100, 48000]) {
  global.sampleRate = rate;
  const js = make(null), rust = make(wasm);
  assert.ok(rust.chain instanceof RustChain);
  const buffer = rust.chain.block.buffer;
  let worst = 0, t = 0;
  for (let b = 0; b < 1600; b++) {
    if (b === 300 || b === 950) {
      const data = b === 300 ? { boost: 2, level: true, comp: true, eqMid: 4 } : { boost: 5, eq: false };
      for (const worklet of [js, rust]) worklet.port.onmessage({ data });
    }
    const n = [128, 128, 64, 256, 173][b % 5];
    const x = Float32Array.from({ length: n }, () => {
      const s = t++ / rate;
      return (0.18 * Math.sin(s * 1120) + 0.12 * Math.cos(s * 4200)) * (b % 400 < 30 ? 0 : 1);
    });
    const a = new Float32Array(n), y = new Float32Array(n);
    js.process([[x]], [[a]]);
    rust.process([[x]], [[y]]);
    for (let i = 0; i < n; i++) worst = Math.max(worst, Math.abs(y[i] - a[i]));
  }
  assert.equal(rust.chain.block.buffer, buffer);
  console.log(rate, 'Hz: worst difference relative to full scale', worst);
  assert.ok(worst < 1e-3); // same tolerance as compare.js
}

// Exercise graph startup without a device. A slow module must not delay a microphone,
// and a browser that rejects module cloning must still get the JavaScript worklet.
async function checkGraph() {
  const sources = [];
  let finishVoice, rejectClone = false, fetches = 0;
  const bytes = fs.readFileSync(path.join(__dirname, '../../web/noise/mic-chain.wasm'));
  const delayed = new Promise(resolve => { finishVoice = resolve; });
  global.window = {};
  global.document = { baseURI: 'https://example.invalid/' };
  global.fetch = async url => {
    if (url.pathname.endsWith('/mic-chain.wasm')) {
      fetches++;
      return { ok: true, arrayBuffer: () => delayed };
    }
    return { ok: true, arrayBuffer: () => new ArrayBuffer(16) };
  };
  class Node {
    connect() {}
    disconnect() {}
    port = { postMessage() {} };
  }
  global.MediaStream = class {};
  global.AudioContext = class {
    state = 'running';
    audioWorklet = { addModule: async () => {} };
    createMediaStreamSource() { return new Node(); }
    createMediaStreamDestination() { return { stream: { getAudioTracks: () => [{ stop() {} }] } }; }
    async close() {}
  };
  global.AudioWorkletNode = class extends Node {
    constructor(context, name, options) {
      super();
      if (name !== 'destinova-voice') return;
      const module = options.processorOptions.rustModule;
      if (module && rejectClone) throw new Error('module cloning unsupported');
      sources.push(new Voice(options).chain);
    }
  };
  require('../../web/noise/noise.js');
  const noise = window.destinovaNoise;
  async function open() {
    const track = await noise.start({}, { strength: 0 });
    noise.set(track, { strength: 3 });
    noise.stop(track);
    return sources.pop();
  }
  assert.ok(await open() instanceof MicChain);
  finishVoice(bytes);
  // Wait for asynchronous compilation without imposing a particular machine's compile time.
  for (let i = 0; i < 100; i++) {
    await new Promise(resolve => setTimeout(resolve, 10));
    if (await open() instanceof RustChain) {
      rejectClone = true;
      assert.ok(await open() instanceof MicChain);
      assert.equal(fetches, 1);
      return;
    }
  }
  assert.fail('compiled module was never used');
}
checkGraph().catch(error => { console.error(error); process.exitCode = 1; });
