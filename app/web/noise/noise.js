// Microphone clean-up for the browser version: RNNoise (a small neural network that takes out background noise such as
// fans, hiss and typing while keeping the voice clear) and then a noise gate that sends real silence between words.
// The app calls window.destinovaNoise.start(track) with the microphone and sends the track it gets back.
// The worklets and RNNoise itself are from @sapphi-red/web-noise-suppressor 0.4.2 (MIT, see LICENSE-web-noise-suppressor).
(() => {
  const here = new URL('noise/', document.baseURI);
  const simd = () => WebAssembly.validate(new Uint8Array([0, 97, 115, 109, 1, 0, 0, 0, 1, 5, 1, 96, 0, 1, 123, 3, 2, 1, 0,
    10, 10, 1, 8, 0, 65, 0, 253, 15, 253, 98, 11]));
  let wasm; // RNNoise, downloaded once
  const loadWasm = () => wasm ??= fetch(new URL(simd() ? 'rnnoise_simd.wasm' : 'rnnoise.wasm', here))
    .then(r => { if (!r.ok) throw new Error('RNNoise ' + r.status); return r.arrayBuffer(); })
    .catch(e => { wasm = undefined; throw e; });

  // Gate levels, in dB of the cleaned-up sound: it opens when you speak and closes a moment after you stop.
  const GATE = { openThreshold: -43, closeThreshold: -54, holdMs: 350 };
  const running = new Map(); // the track sent → its audio graph

  function wire(graph) {
    const { source, rnnoise, gate, out } = graph;
    for (const node of [source, rnnoise, gate]) node.disconnect();
    if (graph.on) {
      source.connect(rnnoise); rnnoise.connect(gate); gate.connect(out);
    } else {
      source.connect(out);
    }
  }

  window.destinovaNoise = {
    /** Cleans up [track] (a microphone MediaStreamTrack); resolves to the track to send instead. */
    async start(track, on) {
      const binary = await loadWasm();
      const context = new AudioContext({ sampleRate: 48000, latencyHint: 'interactive' }); // RNNoise works at 48 kHz
      await context.audioWorklet.addModule(new URL('rnnoise-worklet.js', here));
      await context.audioWorklet.addModule(new URL('noise-gate-worklet.js', here));
      const source = context.createMediaStreamSource(new MediaStream([track]));
      const rnnoise = new AudioWorkletNode(context, '@sapphi-red/web-noise-suppressor/rnnoise',
        { processorOptions: { maxChannels: 1, wasmBinary: binary.slice(0) }, channelCount: 1, channelCountMode: 'explicit' });
      const gate = new AudioWorkletNode(context, '@sapphi-red/web-noise-suppressor/noise-gate',
        { processorOptions: { ...GATE, maxChannels: 1 }, channelCount: 1, channelCountMode: 'explicit' });
      const out = context.createMediaStreamDestination();
      out.channelCount = 1;
      const graph = { context, source, rnnoise, gate, out, on: on !== false };
      wire(graph);
      if (context.state !== 'running') await context.resume().catch(() => {});
      const sent = out.stream.getAudioTracks()[0];
      running.set(sent, graph);
      return sent;
    },

    /** Turns the clean-up on or off for a track [start] gave, without reopening anything. */
    setOn(sent, on) {
      const graph = running.get(sent);
      if (!graph || graph.on === on) return;
      graph.on = on;
      wire(graph);
    },

    /** Stops the clean-up of a track [start] gave. */
    stop(sent) {
      const graph = running.get(sent);
      if (!graph) return;
      running.delete(sent);
      sent.stop();
      graph.rnnoise.port.postMessage('destroy');
      graph.context.close().catch(() => {});
    },
  };
})();
