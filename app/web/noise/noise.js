// The browser's microphone: RNNoise and a voice gate (denoise-worklet.js), then
// the same boost, EQ, automatic volume, compressor and limiter as the apps.
// RNNoise's WebAssembly and loader are from @sapphi-red/web-noise-suppressor
// 0.4.2 (MIT, see LICENSE-web-noise-suppressor).
(() => {
  const here = new URL('noise/', document.baseURI);
  const simd = () => WebAssembly.validate(new Uint8Array([0, 97, 115, 109, 1, 0, 0, 0, 1, 5, 1, 96, 0, 1, 123, 3, 2, 1, 0,
    10, 10, 1, 8, 0, 65, 0, 253, 15, 253, 98, 11]));
  let wasm;
  const loadWasm = () => wasm ??= fetch(new URL(simd() ? 'rnnoise_simd.wasm' : 'rnnoise.wasm', here), { signal: AbortSignal.timeout?.(5000) })
    .then(r => { if (!r.ok) throw new Error('RNNoise ' + r.status); return r.arrayBuffer(); })
    .catch(e => { wasm = undefined; throw e; });

  // Older caches may only have the JS processors. Keep calls working
  // if the optional Rust module is missing or fails to compile.
  let audio;
  const loadAudio = () => audio ??= fetch(new URL('audio.wasm', here), { signal: AbortSignal.timeout?.(3000) })
    .then(r => { if (!r.ok) throw new Error('Audio ' + r.status); return r.arrayBuffer(); })
    .catch(() => { audio = undefined; return null; });

  const running = new Map(); // the track sent → its audio graph
  const strengthOf = s => Math.max(0, Math.min(3, Math.round(Number(s?.strength ?? 2))));
  const mono = { channelCount: 1, channelCountMode: 'explicit', outputChannelCount: [1] };

  // Don't publish a silent track if the worklet fails to initialise. A running
  // AudioContext by itself doesn't mean RNNoise has finished loading.
  function ready(gate) {
    return new Promise((resolve, reject) => {
      const fail = () => finish(new Error('Could not start microphone clean-up'));
      const timer = setTimeout(fail, 1500);
      function finish(error) {
        clearTimeout(timer);
        gate.port.onmessage = gate.onprocessorerror = null;
        if (error) reject(error);
        else resolve();
      }
      gate.onprocessorerror = fail;
      gate.port.onmessage = e => e.data === 'ready' ? finish() : fail();
    });
  }

  window.destinovaNoise = {
    /** Fetch the model while joining, without opening the microphone. */
    prepare() {
      loadWasm().catch(() => {});
      loadAudio();
    },

    /** Cleans up a microphone MediaStreamTrack and returns the track to publish. */
    async start(track, settings) {
      const context = new AudioContext({ sampleRate: 48000, latencyHint: 'interactive' });
      try {
        const [wasmBinary, audioWasm] = await Promise.all([
          loadWasm(), loadAudio(),
          context.audioWorklet.addModule(new URL('denoise-worklet.js', here)),
          context.audioWorklet.addModule(new URL('voice-worklet.js', here)),
        ]);
        if (context.state !== 'running') {
          await Promise.race([context.resume().catch(() => {}), new Promise(resolve => setTimeout(resolve, 1500))]);
        }
        if (context.state !== 'running') throw new Error('Could not start audio processing (' + context.state + ')');

        const strength = strengthOf(settings);
        const gate = new AudioWorkletNode(context, 'destinova-denoise', {
          ...mono, processorOptions: { strength, wasmBinary, joining: settings?.joining },
        });
        await ready(gate);
        const source = context.createMediaStreamSource(new MediaStream([track]));
        const voice = new AudioWorkletNode(context, 'destinova-voice', {
          ...mono, processorOptions: { ...settings?.chain, audioWasm },
        });
        const out = context.createMediaStreamDestination();
        out.channelCount = 1;
        source.connect(gate).connect(voice).connect(out);
        // A phone may pause it when the sound moves (headphones plugged in, Bluetooth, a call).
        context.onstatechange = () => {
          if (context.state === 'suspended' || context.state === 'interrupted') context.resume().catch(() => {});
        };
        const sent = out.stream.getAudioTracks()[0];
        running.set(sent, { context, gate, voice });
        // Muting stops this track and keeps the filter, and unmuting starts a new graph. So close this one with its
        // track: otherwise it goes on cleaning silence, at full cost, for as long as you are muted.
        const end = sent.stop.bind(sent);
        sent.stop = () => { end(); window.destinovaNoise.stop(sent); };
        return sent;
      } catch (e) {
        context.close().catch(() => {});
        throw e;
      }
    },

    /** The join sound has finished. The gate can now open for confirmed speech. */
    chimeDone(sent) {
      running.get(sent)?.gate.port.postMessage('chimeDone');
    },

    /** Changes settings in place, without reconnecting the graph. */
    set(sent, settings) {
      const graph = running.get(sent);
      if (!graph) return;
      graph.voice.port.postMessage(settings?.chain ?? {});
      graph.gate.port.postMessage({ strength: strengthOf(settings) });
    },

    stop(sent) {
      const graph = running.get(sent);
      if (!graph) return;
      running.delete(sent); // before stopping the track, which calls this too
      sent.stop();
      graph.gate.port.postMessage('destroy');
      graph.context.close().catch(() => {});
    },
  };
})();
