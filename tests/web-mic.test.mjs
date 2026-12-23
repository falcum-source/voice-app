// node --test tests/web-mic.test.mjs (Node 22+). Run the shipped RNNoise
// binary and both microphone worklets, without a sound card or a live call.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import test from 'node:test';
import vm from 'node:vm';

const rate = 48000;
const processors = new Map();
// The bundled WASM loader's Node branch expects a CommonJS environment.
globalThis.__dirname = import.meta.dirname;
globalThis.require = createRequire(import.meta.url);
globalThis.sampleRate = rate;
globalThis.registerProcessor = (name, Processor) => processors.set(name, Processor);
globalThis.AudioWorkletProcessor = class {
  constructor() {
    const { promise, resolve } = Promise.withResolvers();
    this.ready = promise;
    this.port = { postMessage: resolve };
  }
};
await import('../app/web/noise/denoise-worklet.js');
await import('../app/web/noise/voice-worklet.js');

async function microphone(strength, simd = false) {
  const file = simd ? 'rnnoise_simd.wasm' : 'rnnoise.wasm';
  const wasmBinary = Uint8Array.from(readFileSync(new URL('../app/web/noise/' + file, import.meta.url))).buffer;
  const Gate = processors.get('destinova-denoise');
  const gate = new Gate({ processorOptions: { strength, joining: true, wasmBinary } });
  assert.equal(await gate.ready, 'ready');
  const Voice = processors.get('destinova-voice');
  const voice = new Voice({ processorOptions: {} });
  return {
    send(data) { gate.port.onmessage({ data }); },
    render(input) {
      const output = new Float32Array(input.length);
      for (let i = 0; i < input.length; i += 128) {
        const block = input.subarray(i, i + 128);
        const clean = new Float32Array(block.length);
        gate.process([[block]], [[clean]]);
        voice.process([[clean]], [[output.subarray(i, i + block.length)]]);
      }
      assert.ok(output.every(Number.isFinite));
      return output;
    },
  };
}

// A changing pitch, harmonics and syllable envelope, so the model sees
// voiced audio and the delay can be measured by cross-correlation.
function voiced(i) {
  const t = i / rate, tau = 2 * Math.PI;
  const p = tau * 138 * t + 3 * Math.sin(tau * 3 * t) + Math.sin(tau * 7 * t);
  return (0.1 + 0.9 * Math.sin(tau * 1.9 * t) ** 2) *
    (0.16 * Math.sin(p) + 0.13 * Math.sin(2 * p) + 0.07 * Math.sin(3 * p) +
     0.08 * Math.sin(5 * p) + 0.05 * Math.sin(8 * p) + 0.02 * Math.sin(12 * p));
}

function delay(input, output) {
  let best = -Infinity, lag = 0;
  for (let l = 0; l < 0.060 * rate; l++) {
    let score = 0;
    for (let i = rate / 4; i < rate * 3 / 4; i += 4) score += input[i] * output[i + l];
    if (score > best) { best = score; lag = l; }
  }
  return lag / rate * 1000;
}

const speech = Float32Array.from({ length: rate }, (_, i) => voiced(i));
const silent = samples => samples.every(x => x === 0);
const audible = samples => samples.some(x => Math.abs(x) > 0.01);

for (const strength of [1, 2, 3]) {
  test('strength ' + strength + ' waits for the chime and then lets speech through promptly', async () => {
    const mic = await microphone(strength, strength === 2);
    assert.ok(silent(mic.render(speech)));
    mic.send('chimeDone');
    const out = mic.render(speech);
    assert.ok(audible(out.subarray(0, rate / 5)));
    const ms = delay(speech, out);
    assert.ok(Math.abs(ms - (strength === 1 ? 21.5 : 31.5)) < 1, 'delay was ' + ms + ' ms');
    mic.send('destroy');
  });

  test('strength ' + strength + ' keeps hiss and short clicks silent through startup and beyond', async () => {
    const mic = await microphone(strength);
    mic.send('chimeDone');
    let seed = 1;
    const noise = Float32Array.from({ length: 4 * rate }, (_, i) => {
      seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0;
      return (seed / 2147483648 - 1) * (i % 8300 < 200 ? 0.25 : 0.025);
    });
    assert.ok(silent(mic.render(noise)));
    assert.ok(audible(mic.render(speech)));
    mic.send('destroy');
  });
}

test('an unconfirmed chime and disabled suppression both keep the full two-second guard', async () => {
  for (const strength of [2, 0]) {
    const mic = await microphone(strength);
    if (!strength) mic.send('chimeDone');
    assert.ok(silent(mic.render(speech)));
    assert.ok(silent(mic.render(speech)));
    assert.ok(audible(mic.render(speech)));
    mic.send('destroy');
  }
});

// noise.js itself, on a page without sound: what it opens and closes. The worklets above do the cleaning.
function page() {
  const opened = [];
  class Track {
    readyState = 'live';
    stop() { this.readyState = 'ended'; }
  }
  class Node {
    connect(next) { return next; }
  }
  const window = {};
  vm.runInNewContext(readFileSync(new URL('../app/web/noise/noise.js', import.meta.url), 'utf8'), {
    window, document: { baseURI: 'https://destinova.test/' }, URL, Uint8Array, WebAssembly, AbortSignal, setTimeout, clearTimeout,
    fetch: async () => ({ ok: true, arrayBuffer: async () => new ArrayBuffer(8) }),
    MediaStream: class { constructor(tracks) { this.tracks = tracks; } },
    AudioWorkletNode: class extends Node {
      constructor(context, name, options) {
        super();
        const messages = context.messages[name] = [];
        context.settings[name] = options.processorOptions;
        this.port = {
          postMessage: data => messages.push(data),
          set onmessage(heard) { heard?.({ data: 'ready' }); },
        };
      }
    },
    AudioContext: class {
      state = 'running';
      messages = {};
      settings = {};
      audioWorklet = { addModule: async () => {} };
      constructor() { opened.push(this); }
      createMediaStreamSource() { return new Node(); }
      createMediaStreamDestination() {
        const track = new Track();
        return Object.assign(new Node(), { stream: { getAudioTracks: () => [track] } });
      }
      async close() {
        assert.equal(this.state, 'running', 'closed once');
        this.state = 'closed';
        this.onstatechange?.();
      }
      async resume() { assert.fail('a closed one is left closed'); }
    },
  });
  return { noise: window.destinovaNoise, opened, Track };
}

test('muting closes the clean-up, and unmuting starts a new one with the settings of that moment', async () => {
  const { noise, opened, Track } = page();
  const sent = await noise.start(new Track(), { strength: 2, chain: { boost: 1 } });
  // Waiting for the push-to-talk key keeps it warm: the track is only switched off.
  sent.enabled = false;
  assert.equal(opened[0].state, 'running');
  noise.set(sent, { strength: 1, chain: { boost: 2 } });
  assert.deepEqual(opened[0].messages['destinova-voice'], [{ boost: 2 }]);
  // Muting: the voice engine stops the track it sends and keeps the filter.
  sent.stop();
  assert.equal(sent.readyState, 'ended');
  assert.equal(opened[0].state, 'closed');
  assert.equal(opened[0].messages['destinova-denoise'].at(-1), 'destroy');
  // Settings, the join sound and leaving may still come by for the stopped one.
  const told = opened[0].messages['destinova-denoise'].length;
  noise.set(sent, { strength: 3, chain: { boost: 3 } });
  noise.chimeDone(sent);
  noise.stop(sent);
  sent.stop();
  assert.equal(opened[0].messages['destinova-denoise'].length, told);
  // Unmuting.
  const again = await noise.start(new Track(), { strength: 3, chain: { boost: 3 } });
  assert.equal(again.readyState, 'live');
  assert.equal(opened.length, 2);
  assert.equal(opened[1].state, 'running');
  assert.equal(opened[1].settings['destinova-denoise'].strength, 3);
  assert.equal(opened[1].settings['destinova-voice'].boost, 3);
  // Leaving.
  noise.stop(again);
  assert.equal(again.readyState, 'ended');
  assert.equal(opened[1].state, 'closed');
});
