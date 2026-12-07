// The noise gate: lets your voice through and sends real silence between words.
// - It looks a few milliseconds ahead (the sound is delayed by DELAY blocks), so words aren't cut at the start.
// - It only opens on sound that lasts (`minBlocks` in a row above `openDb`), so a key press or a click doesn't open it.
// - It fades in and out instead of switching, so opening and closing don't click.
// - For the first `warmMs` it asks for louder sound (`warmDb`): RNNoise needs a moment to learn your noise.
const BLOCK = 128;
const DELAY = 4; // blocks, about 11 ms at 48 kHz

class DestinovaGate extends AudioWorkletProcessor {
  constructor(options) {
    super();
    this.ring = new Float32Array(BLOCK * (DELAY + 1));
    this.write = 0;
    this.above = 0;
    this.isOpen = false;
    this.hold = 0;
    this.gain = 0;
    this.attack = 1 - Math.exp(-1 / (0.003 * sampleRate));
    this.release = 1 - Math.exp(-1 / (0.08 * sampleRate));
    this.warmUntil = 0;
    this.configure(options.processorOptions);
    this.port.onmessage = event => this.configure(event.data);
  }

  configure({ openDb, closeDb, holdMs, minBlocks, warmMs, warmDb }) {
    const level = db => 10 ** (db / 20);
    this.open = level(openDb);
    this.close = level(closeDb);
    this.need = Math.max(1, Math.min(DELAY, minBlocks));
    this.holdBlocks = Math.round((holdMs / 1000) * sampleRate / BLOCK);
    if (warmMs) {
      this.warmUntil = currentTime + warmMs / 1000;
      this.warmOpen = level(warmDb);
    }
  }

  process(inputs, outputs) {
    const input = inputs[0]?.[0];
    const output = outputs[0];
    if (!output?.[0]) return true;
    const n = output[0].length;

    let sum = 0;
    if (input) for (let i = 0; i < n; i++) sum += input[i] * input[i];
    const rms = input ? Math.sqrt(sum / n) : 0;
    const warm = currentTime < this.warmUntil;
    const openAt = warm ? Math.max(this.open, this.warmOpen) : this.open;
    const closeAt = warm ? Math.max(this.close, this.warmOpen / 2) : this.close;

    this.above = rms > openAt ? this.above + 1 : 0;
    if (!this.isOpen) {
      if (this.above >= this.need) { this.isOpen = true; this.hold = this.holdBlocks; }
    } else if (rms > closeAt) {
      this.hold = this.holdBlocks;
    } else if (--this.hold <= 0) {
      this.isOpen = false;
    }

    // Into the delay line, and out comes the block from DELAY blocks ago.
    const size = this.ring.length;
    for (let i = 0; i < n; i++) this.ring[(this.write + i) % size] = input ? input[i] : 0;
    const read = (this.write + size - DELAY * BLOCK) % size;
    this.write = (this.write + n) % size;

    const target = this.isOpen ? 1 : 0;
    const out = output[0];
    for (let i = 0; i < n; i++) {
      this.gain += (target - this.gain) * (target > this.gain ? this.attack : this.release);
      out[i] = this.ring[(read + i) % size] * this.gain;
    }
    for (let c = 1; c < output.length; c++) output[c].set(out);
    return true;
  }
}

registerProcessor('destinova-gate', DestinovaGate);
