// Microphone clean-up for the browser version. The microphone goes through:
//   RNNoise (a small neural network that takes out hiss, fans and typing while keeping the voice)
//   → a noise gate that sends real silence between words (gate-worklet.js)
//   → the sound chain: mic boost, equaliser, automatic volume, compressor and limiter (voice-worklet.js, the same
//     chain as the apps').
// How strong it is: 0 off, 1 light (RNNoise once), 2 normal (RNNoise twice), 3 strong (twice, and a stricter gate).
// The app calls window.destinovaNoise.start(track, settings) with the microphone and sends the track it gets back.
// RNNoise and its worklet are from @sapphi-red/web-noise-suppressor 0.4.2 (MIT, see LICENSE-web-noise-suppressor).
(() => {
  const here = new URL('noise/', document.baseURI);
  const simd = () => WebAssembly.validate(new Uint8Array([0, 97, 115, 109, 1, 0, 0, 0, 1, 5, 1, 96, 0, 1, 123, 3, 2, 1, 0,
    10, 10, 1, 8, 0, 65, 0, 253, 15, 253, 98, 11]));
  let wasm; // RNNoise, downloaded once
  const loadWasm = () => wasm ??= fetch(new URL(simd() ? 'rnnoise_simd.wasm' : 'rnnoise.wasm', here))
    .then(r => { if (!r.ok) throw new Error('RNNoise ' + r.status); return r.arrayBuffer(); })
    .catch(e => { wasm = undefined; throw e; });

  // Compile alongside RNNoise. Never delay opening the mic for an optional accelerator.
  let voiceModule, loadingVoice;
  function prepareVoice() {
    loadingVoice ??= fetch(new URL('mic-chain.wasm', here))
      .then(r => { if (!r.ok) throw new Error('Voice ' + r.status); return r.arrayBuffer(); })
      .then(bytes => WebAssembly.compile(bytes))
      .then(module => { voiceModule = module; })
      .catch(() => { loadingVoice = undefined; });
  }

  function voiceNode(context, settings) {
    const create = processorOptions => new AudioWorkletNode(context, 'destinova-voice',
      { processorOptions, channelCount: 1, channelCountMode: 'explicit' });
    if (voiceModule) {
      try { return create({ ...settings, rustModule: voiceModule }); }
      catch (_) { /* Some engines cannot clone a WebAssembly.Module into the worklet. */ }
    }
    return create(settings);
  }

  // The gate for each strength, in dB of the cleaned-up sound: it opens when you speak (for at least minBlocks × 2.7 ms,
  // so key presses don't open it) and closes holdMs after you stop.
  const GATES = {
    1: { openDb: -48, closeDb: -58, holdMs: 400, minBlocks: 3 },
    2: { openDb: -42, closeDb: -52, holdMs: 350, minBlocks: 4 },
    3: { openDb: -37, closeDb: -48, holdMs: 300, minBlocks: 4 },
  };
  // For the first seconds RNNoise is still learning your noise, so only clearly louder sound (talking) gets through.
  const WARM = { warmMs: 3000, warmDb: -32 };
  const running = new Map(); // the track sent → its audio graph

  const rnnoiseNode = (context, binary) => new AudioWorkletNode(context, '@sapphi-red/web-noise-suppressor/rnnoise',
    { processorOptions: { maxChannels: 1, wasmBinary: binary.slice(0) }, channelCount: 1, channelCountMode: 'explicit' });

  function wire(graph) {
    const { context, source, gate, voice, out, strength } = graph;
    for (const node of [source, gate, voice, ...graph.rnnoise]) node.disconnect();
    voice.connect(out);
    if (!strength) { source.connect(voice); return; }
    // Normal and strong run RNNoise twice: the second pass takes out most of the hiss and typing the first one leaves.
    const passes = strength >= 2 ? 2 : 1;
    while (graph.rnnoise.length < passes) graph.rnnoise.push(rnnoiseNode(context, graph.binary));
    const chain = [source, ...graph.rnnoise.slice(0, passes), gate, voice];
    for (let i = 0; i + 1 < chain.length; i++) chain[i].connect(chain[i + 1]);
    gate.port.postMessage(GATES[strength]);
  }

  const strengthOf = s => Math.max(0, Math.min(3, Math.round(Number(s?.strength ?? 2))));

  window.destinovaNoise = {
    /** Cleans up [track] (a microphone MediaStreamTrack); resolves to the track to send instead. */
    async start(track, settings) {
      prepareVoice();
      const binary = await loadWasm();
      const context = new AudioContext({ sampleRate: 48000, latencyHint: 'interactive' }); // RNNoise works at 48 kHz
      try {
        await context.audioWorklet.addModule(new URL('rnnoise-worklet.js', here));
        await context.audioWorklet.addModule(new URL('gate-worklet.js', here));
        await context.audioWorklet.addModule(new URL('voice-worklet.js', here));
        const source = context.createMediaStreamSource(new MediaStream([track]));
        const voice = voiceNode(context, settings?.chain ?? {});
        const strength = strengthOf(settings);
        const gate = new AudioWorkletNode(context, 'destinova-gate',
          { processorOptions: { ...GATES[strength || 2], ...WARM }, channelCount: 1, channelCountMode: 'explicit' });
        const out = context.createMediaStreamDestination();
        out.channelCount = 1;
        const graph = { context, binary, source, rnnoise: [], gate, voice, out, strength };
        wire(graph);
        // Some phone browsers won't start the sound processing (or take long): then the microphone is sent as it
        // is, rather than silence nobody can hear.
        if (context.state !== 'running') {
          await Promise.race([context.resume().catch(() => {}), new Promise(resolve => setTimeout(resolve, 1500))]);
        }
        if (context.state !== 'running') throw new Error('The browser did not start the audio processing (' + context.state + ')');
        // A phone may pause it when the sound moves (headphones plugged in, Bluetooth, a call): start it again.
        context.onstatechange = () => {
          if (context.state === 'suspended' || context.state === 'interrupted') context.resume().catch(() => {});
        };
        const sent = out.stream.getAudioTracks()[0];
        running.set(sent, graph);
        return sent;
      } catch (e) {
        context.close().catch(() => {});
        throw e;
      }
    },

    /** Changes the strength and the sound chain for a track [start] gave, without reopening anything. */
    set(sent, settings) {
      const graph = running.get(sent);
      if (!graph) return;
      graph.voice.port.postMessage(settings?.chain ?? {});
      const strength = strengthOf(settings);
      if (strength === graph.strength) return;
      graph.strength = strength;
      wire(graph);
    },

    /** Stops the clean-up of a track [start] gave. */
    stop(sent) {
      const graph = running.get(sent);
      if (!graph) return;
      running.delete(sent);
      sent.stop();
      for (const node of graph.rnnoise) node.port.postMessage('destroy');
      graph.context.close().catch(() => {});
    },
  };
})();
