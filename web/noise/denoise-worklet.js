// The browser gives us small render blocks (usually 128 samples). RNNoise works on
// 480 samples. Run both passes and the gate on each complete frame, so there's
// just one block-size conversion and no extra queue between passes.
// Keep the optional Rust audio engine available to voice-worklet.js.
import './gate-worklet.js';
import { RNNoise } from './rnnoise-worklet.js?v=2';

const FRAME = 480; // 10 ms at 48 kHz
const SETTLE = 200; // Without a confirmed end to the chime keep the full two seconds.
const MIN_START = 12; // 120 ms of audio for the denoiser and echo cancellation
const HIGH = 1 - Math.exp(-2 * Math.PI * 4000 / 48000);
const LOW = 1 - Math.exp(-2 * Math.PI * 200 / 48000);
const level = db => 32767 * 10 ** (db / 20);
const gates = [
  null,
  { open: level(-48), close: level(-58), chance: 0.50, hold: 40 },
  { open: level(-42), close: level(-52), chance: 0.60, hold: 35 },
  { open: level(-37), close: level(-48), chance: 0.70, hold: 30 },
];

class DestinovaDenoise extends AudioWorkletProcessor {
  constructor({ processorOptions: options }) {
    super();
    this.frame = new Float32Array(FRAME);
    this.output = new Float32Array(FRAME);
    this.attack = 1 - Math.exp(-1 / (0.003 * sampleRate));
    this.release = 1 - Math.exp(-1 / (0.06 * sampleRate));
    this.joining = options.joining;
    this.chimeDone = false;
    this.frames = 0;
    this.strength = options.strength;
    this.passes = [];
    this.port.onmessage = ({ data }) => {
      if (data === 'destroy') {
        this.destroyed = true;
        this.free();
      } else if (data === 'chimeDone') {
        this.chimeDone = true;
      } else if (data.strength !== this.strength) {
        this.strength = data.strength;
        if (this.model) this.configure();
      }
    };
    RNNoise.loadBinary(options.wasmBinary).then(model => {
      if (this.destroyed) return;
      if (model.frameSize !== FRAME || sampleRate !== 48000) throw Error('Unsupported RNNoise frame size or rate');
      this.model = model;
      this.configure();
      this.port.postMessage('ready');
    }).catch(() => this.port.postMessage('failed'));
  }

  free() {
    for (const pass of this.passes) pass.destroy();
    this.passes.length = 0;
  }

  configure() {
    const count = Math.min(this.strength, 2);
    if (this.passes.length === count && this.at !== undefined) return;
    // On a change of path, discard any pending samples and model history. Otherwise
    // switching clean-up back on can replay a fragment from before it was off.
    this.free();
    while (this.passes.length < count) this.passes.push(this.model.createDenoiseState());
    this.output.fill(0);
    this.at = this.above = this.hold = this.gain = 0;
    this.high = this.low = this.previous = this.older = 0;
  }

  clean() {
    const x = this.frame;
    // Measure the voice band (roughly 200 Hz to 4 kHz) *before* denoising.
    // A key click spans the spectrum, but its residual can sound voice-like.
    let high = this.high, low = this.low, band = 0, below4k = 0, total = 0;
    for (let i = 0; i < FRAME; i++) {
      high += HIGH * (x[i] - high);
      low += LOW * (high - low);
      below4k += high * high;
      band += (high - low) * (high - low);
      total += x[i] * x[i];
    }
    this.high = high;
    this.low = low;
    // Use the first pass's voice probability. A second pass on already cleaned
    // hiss can mistake what's left for speech. The estimate sees the input a
    // frame or two ahead of the cleaned output, giving the gate its lookahead.
    const chance = this.passes[0].processFrame(x);
    if (this.passes.length === 2) this.passes[1].processFrame(x);
    // Each pass delays sound by a frame. Compare the output with its own
    // input, so a sudden increase in volume doesn't hide the start of a word.
    const original = this.passes.length === 2 ? this.older : this.previous;
    this.older = this.previous;
    this.previous = total;
    const warm = this.frames < SETTLE;
    this.frames++;
    if (this.joining && warm && (!this.chimeDone || this.frames < MIN_START)) {
      this.output.fill(0);
      return;
    }

    let energy = 0;
    for (let i = 0; i < FRAME; i++) energy += x[i] * x[i];
    const rms = Math.sqrt(energy / FRAME);
    const gate = gates[this.strength];
    // Require sustained speech, particularly while the microphone settles.
    // Once open, keep quiet consonants and short pauses. Steady hiss alone
    // mustn't keep the gate open after someone stops talking.
    // Clicks over hiss can drive confidence close to 100%. Even with very
    // high confidence require low frequencies, allowing a deep voice whose
    // fundamental falls below the usual 200 Hz cutoff.
    const speechBand = band > total * 0.34 || (chance > 0.95 && below4k > total * 0.72);
    this.above = speechBand && total > gate.open * gate.open * FRAME ? this.above + 1 : 0;
    const speech = this.above >= 2 && chance >= (warm ? 0.88 : gate.chance);
    // If the model removed almost all the energy, don't open on the residual
    // noise. Allow more attenuation when the model runs twice.
    const clear = energy > original * (this.strength === 1 ? 0.32 : 0.08);
    if ((speech && rms > gate.open && clear) ||
        (this.hold && chance >= 0.20 && rms > gate.close && band > total * 0.30)) {
      this.hold = gate.hold;
    } else if (this.hold) {
      this.hold--;
    }

    const target = this.hold ? 1 : 0;
    const step = target ? this.attack : this.release;
    let gain = this.gain;
    for (let i = 0; i < FRAME; i++) {
      gain += (target - gain) * step;
      this.output[i] = x[i] * gain / 32767;
    }
    this.gain = gain < 1e-5 ? 0 : gain;
  }

  process(inputs, outputs) {
    if (this.destroyed) return false;
    const input = inputs[0]?.[0], out = outputs[0]?.[0];
    // Empty worklet inputs (for instance while the mic is stopped) don't
    // count toward startup. The browser has already zeroed the output.
    if (!input || !out || !this.model) return true;
    for (let i = 0; i < out.length; i++) {
      const sample = input[i];
      if (this.strength) {
        out[i] = this.output[this.at];
        this.frame[this.at] = sample * 32767;
      } else if (!this.joining || this.frames >= SETTLE) {
        out[i] = sample;
      }
      if (++this.at === FRAME) {
        this.at = 0;
        if (this.strength) this.clean();
        else this.frames++;
      }
    }
    return true;
  }
}

registerProcessor('destinova-denoise', DestinovaDenoise);
