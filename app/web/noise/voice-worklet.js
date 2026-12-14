// The microphone's sound chain in the browser, after the noise clean-up: boost, equaliser, automatic volume (expander
// and leveller), compressor and limiter. The same chain as the apps' (app/native/mic_chain.h, where each step is
// explained): keep them the same (app/native/test checks they agree).

class MicChain {
  constructor(rate, scale, settings) {
    this.rate = rate;
    this.scale = scale;
    this.low = MicChain.biquad();
    this.mid = MicChain.biquad();
    this.high = MicChain.biquad();
    this.expEnv = 1e-9;
    this.expGainDb = 0;
    this.expHold = 0;
    this.levEnv = -1;
    this.levGainDb = 0;
    this.compEnvDb = -120;
    this.limGain = 1;
    this.laLen = Math.min(256, Math.max(1, Math.trunc(rate * 0.0015)));
    this.la = new Float32Array(this.laLen);
    this.laPos = 0;
    const coef = s => 1 - Math.exp(-1 / (s * rate));
    this.kExpEnv = coef(0.010);
    this.kExpOpen = coef(0.002);
    this.kExpClose = coef(0.080);
    this.expHoldSamples = 0.200 * rate;
    this.kLevEnv = coef(0.400);
    this.levUpDb = 4 / rate;
    this.levDownDb = 12 / rate;
    this.kCompAtt = coef(0.005);
    this.kCompRel = coef(0.150);
    this.kLimAtt = 1 - Math.exp(-5 / this.laLen);
    this.kLimRel = coef(0.080);
    this.set(settings);
  }

  static defaults() {
    return {
      boost: 1, eq: true, eqLow: -2, eqMid: 2, eqHigh: 1,
      level: false, levelTarget: -20, levelMax: 12, gate: -55,
      comp: false, compThreshold: -24, compRatio: 3,
    };
  }

  static biquad() {
    return { b0: 1, b1: 0, b2: 0, a1: 0, a2: 0, x1: 0, x2: 0, y1: 0, y2: 0 };
  }

  // RBJ audio EQ cookbook filters. kind: 0 low shelf, 1 peak, 2 high shelf.
  static setBiquad(f, kind, hz, q, db, rate) {
    const A = 10 ** (db / 40);
    if (hz > rate * 0.45) hz = rate * 0.45;
    const w = 2 * Math.PI * hz / rate, cw = Math.cos(w), sw = Math.sin(w);
    let b0, b1, b2, a0, a1, a2;
    if (kind === 1) {
      const alpha = sw / (2 * q);
      b0 = 1 + alpha * A; b1 = -2 * cw; b2 = 1 - alpha * A;
      a0 = 1 + alpha / A; a1 = -2 * cw; a2 = 1 - alpha / A;
    } else {
      const alpha = sw / 2 * Math.SQRT2;
      const sa = 2 * Math.sqrt(A) * alpha;
      if (kind === 0) {
        b0 = A * ((A + 1) - (A - 1) * cw + sa); b1 = 2 * A * ((A - 1) - (A + 1) * cw); b2 = A * ((A + 1) - (A - 1) * cw - sa);
        a0 = (A + 1) + (A - 1) * cw + sa; a1 = -2 * ((A - 1) + (A + 1) * cw); a2 = (A + 1) + (A - 1) * cw - sa;
      } else {
        b0 = A * ((A + 1) + (A - 1) * cw + sa); b1 = -2 * A * ((A - 1) + (A + 1) * cw); b2 = A * ((A + 1) + (A - 1) * cw - sa);
        a0 = (A + 1) - (A - 1) * cw + sa; a1 = 2 * ((A - 1) - (A + 1) * cw); a2 = (A + 1) - (A - 1) * cw - sa;
      }
    }
    f.b0 = b0 / a0; f.b1 = b1 / a0; f.b2 = b2 / a0; f.a1 = a1 / a0; f.a2 = a2 / a0;
  }

  static settings(settings) {
    const d = MicChain.defaults();
    const n = (v, fallback, lo, hi) => Math.max(lo, Math.min(hi, Number.isFinite(Number(v)) ? Number(v) : fallback));
    const s = settings || {};
    return {
      boost: n(s.boost, d.boost, 1, 5),
      eq: s.eq ?? d.eq,
      eqLow: n(s.eqLow, d.eqLow, -12, 12),
      eqMid: n(s.eqMid, d.eqMid, -12, 12),
      eqHigh: n(s.eqHigh, d.eqHigh, -12, 12),
      level: s.level ?? d.level,
      levelTarget: n(s.levelTarget, d.levelTarget, -30, -12),
      levelMax: n(s.levelMax, d.levelMax, 0, 24),
      gate: n(s.gate, d.gate, -75, -35),
      comp: s.comp ?? d.comp,
      compThreshold: n(s.compThreshold, d.compThreshold, -40, -6),
      compRatio: n(s.compRatio, d.compRatio, 1.5, 10),
    };
  }

  set(settings) {
    this.s = MicChain.settings(settings);
    MicChain.setBiquad(this.low, 0, 200, 0.707, this.s.eqLow, this.rate);
    MicChain.setBiquad(this.mid, 1, 2500, 0.9, this.s.eqMid, this.rate);
    MicChain.setBiquad(this.high, 2, 6000, 0.707, this.s.eqHigh, this.rate);
  }

  static run(f, x) {
    const y = f.b0 * x + f.b1 * f.x1 + f.b2 * f.x2 - f.a1 * f.y1 - f.a2 * f.y2;
    f.x2 = f.x1; f.x1 = x; f.y2 = f.y1; f.y1 = y;
    return y;
  }

  // Processes [input] into [output] (Float32Arrays of the same length; may be the same array).
  process(input, output) {
    const s = this.s;
    const inv = 1 / this.scale;
    const gatePow = 10 ** (s.gate / 10);
    const voicePow = gatePow * 4;
    const ceiling = 0.891;
    const lin = db => 10 ** (db / 20);
    for (let i = 0; i < input.length; i++) {
      let x = input[i] * inv * s.boost;

      if (s.eq) {
        x = MicChain.run(this.low, x);
        x = MicChain.run(this.mid, x);
        x = MicChain.run(this.high, x);
      }

      if (s.level) {
        const p = x * x;
        this.expEnv += this.kExpEnv * (p / (s.boost * s.boost) - this.expEnv);
        let want = 0;
        if (this.expEnv > gatePow) {
          this.expHold = this.expHoldSamples;
        } else if (this.expHold > 0) {
          this.expHold -= 1;
        } else {
          const below = 10 * Math.log10(this.expEnv + 1e-12) - s.gate;
          want = below * 3 < -30 ? -30 : below * 3;
        }
        this.expGainDb += (want > this.expGainDb ? this.kExpOpen : this.kExpClose) * (want - this.expGainDb);

        if (this.expEnv > voicePow) {
          this.levEnv = this.levEnv < 0 ? p : this.levEnv + this.kLevEnv * (p - this.levEnv);
          const levelDb = 10 * Math.log10(this.levEnv + 1e-12);
          const target = Math.max(-12, Math.min(s.levelMax, s.levelTarget - levelDb));
          const step = target - this.levGainDb;
          this.levGainDb += Math.max(-this.levDownDb, Math.min(this.levUpDb, step));
        }
        x *= lin(this.expGainDb + this.levGainDb);
      }

      if (s.comp) {
        const inDb = 20 * Math.log10(Math.abs(x) + 1e-9);
        this.compEnvDb += (inDb > this.compEnvDb ? this.kCompAtt : this.kCompRel) * (inDb - this.compEnvDb);
        const over = this.compEnvDb - s.compThreshold;
        const slope = 1 - 1 / s.compRatio;
        const cut = over <= -3 ? 0 : over < 3 ? slope * (over + 3) * (over + 3) / 12 : slope * over;
        const makeup = -s.compThreshold * slope * 0.5;
        x *= lin((makeup > 12 ? 12 : makeup) - cut);
      }

      const out = this.la[this.laPos];
      this.la[this.laPos] = x;
      this.laPos = (this.laPos + 1) % this.laLen;
      let peak = 0;
      for (let j = 0; j < this.laLen; j++) {
        const a = Math.abs(this.la[j]);
        if (a > peak) peak = a;
      }
      const target = peak > ceiling ? ceiling / peak : 1;
      this.limGain += (target < this.limGain ? this.kLimAtt : this.kLimRel) * (target - this.limGain);
      const y = Math.max(-ceiling, Math.min(ceiling, out * this.limGain));
      output[i] = y * this.scale;
    }
  }
}

// The app compiles this module off the audio thread. Only the current block crosses
// the boundary. All state, including the limiter look-ahead, stays in Rust.
class RustChain {
  constructor(module, rate, settings) {
    const wasm = this.wasm = new WebAssembly.Instance(module).exports;
    this.handle = wasm.mic_chain_rs_new(rate, 1, 0);
    this.address = wasm.mic_web_buffer();
    this.block = new Float32Array(wasm.memory.buffer, this.address, 128);
    this.set(settings);
  }

  set(settings) {
    const s = MicChain.settings(settings);
    this.wasm.mic_web_settings(this.handle, s.boost, +!!s.eq, s.eqLow, s.eqMid, s.eqHigh,
      +!!s.level, s.levelTarget, s.levelMax, s.gate, +!!s.comp, s.compThreshold, s.compRatio);
  }

  process(input, output) {
    const block = this.block;
    if (input.length === block.length) {
      block.set(input);
      this.wasm.mic_chain_rs_process(this.handle, this.address, block.length);
      output.set(block);
      return;
    }
    // Render quanta other than 128. Never write past the fixed WebAssembly buffer.
    for (let at = 0; at < input.length; at += block.length) {
      const n = Math.min(input.length - at, block.length);
      for (let i = 0; i < n; i++) block[i] = input[at + i];
      this.wasm.mic_chain_rs_process(this.handle, this.address, n);
      for (let i = 0; i < n; i++) output[at + i] = block[i];
    }
  }
}

if (typeof AudioWorkletProcessor === 'function') {
  class DestinovaVoice extends AudioWorkletProcessor {
    constructor(options) {
      super();
      const settings = options.processorOptions;
      if (settings?.rustModule) {
        try { this.chain = new RustChain(settings.rustModule, sampleRate, settings); }
        catch (_) { /* WebAssembly unavailable in this worklet. */ }
      }
      this.chain ??= new MicChain(sampleRate, 1, settings);
      this.port.onmessage = event => this.chain.set(event.data);
    }

    process(inputs, outputs) {
      const input = inputs[0]?.[0];
      const output = outputs[0]?.[0];
      if (!output) return true;
      if (input) this.chain.process(input, output);
      else output.fill(0);
      return true;
    }
  }
  registerProcessor('destinova-voice', DestinovaVoice);
}

if (typeof module === 'object') module.exports = { MicChain, RustChain };
