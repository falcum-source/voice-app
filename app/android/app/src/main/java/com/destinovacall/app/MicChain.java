package com.destinovacall.app;

/**
 * The microphone's sound chain in the Android app: boost, equaliser, automatic volume (expander and leveller),
 * compressor and limiter. The same chain as the other apps' (app/native/mic_chain.h, where each step is explained):
 * keep them the same (app/native/test checks they agree). Not thread safe: {@link MicChainPlugin} keeps settings
 * changes and processing apart.
 */
public final class MicChain {
  public static final class Settings {
    public float boost = 1;
    public boolean eq = true;
    public float eqLow = -2, eqMid = 2, eqHigh = 1;
    public boolean level = false;
    public float levelTarget = -20, levelMax = 12, gate = -55;
    public boolean comp = false;
    public float compThreshold = -24, compRatio = 3;

    void clean() {
      boost = clamp(boost, 1, 5);
      eqLow = clamp(eqLow, -12, 12);
      eqMid = clamp(eqMid, -12, 12);
      eqHigh = clamp(eqHigh, -12, 12);
      levelTarget = clamp(levelTarget, -30, -12);
      levelMax = clamp(levelMax, 0, 24);
      gate = clamp(gate, -75, -35);
      compThreshold = clamp(compThreshold, -40, -6);
      compRatio = clamp(compRatio, 1.5f, 10);
    }

    Settings copy() {
      Settings s = new Settings();
      s.boost = boost; s.eq = eq; s.eqLow = eqLow; s.eqMid = eqMid; s.eqHigh = eqHigh;
      s.level = level; s.levelTarget = levelTarget; s.levelMax = levelMax; s.gate = gate;
      s.comp = comp; s.compThreshold = compThreshold; s.compRatio = compRatio;
      return s;
    }
  }

  private static final class Biquad {
    float b0 = 1, b1, b2, a1, a2, x1, x2, y1, y2;

    // RBJ audio EQ cookbook filters. kind: 0 low shelf, 1 peak, 2 high shelf.
    void set(int kind, float hz, float q, float db, float rate) {
      final double A = Math.pow(10, db / 40.0);
      if (hz > rate * 0.45f) hz = rate * 0.45f;
      final double w = 2 * Math.PI * hz / rate, cw = Math.cos(w), sw = Math.sin(w);
      double b0, b1, b2, a0, a1, a2;
      if (kind == 1) {
        final double alpha = sw / (2 * q);
        b0 = 1 + alpha * A; b1 = -2 * cw; b2 = 1 - alpha * A;
        a0 = 1 + alpha / A; a1 = -2 * cw; a2 = 1 - alpha / A;
      } else {
        final double alpha = sw / 2 * Math.sqrt(2.0);
        final double sa = 2 * Math.sqrt(A) * alpha;
        if (kind == 0) {
          b0 = A * ((A + 1) - (A - 1) * cw + sa); b1 = 2 * A * ((A - 1) - (A + 1) * cw); b2 = A * ((A + 1) - (A - 1) * cw - sa);
          a0 = (A + 1) + (A - 1) * cw + sa; a1 = -2 * ((A - 1) + (A + 1) * cw); a2 = (A + 1) + (A - 1) * cw - sa;
        } else {
          b0 = A * ((A + 1) + (A - 1) * cw + sa); b1 = -2 * A * ((A - 1) + (A + 1) * cw); b2 = A * ((A + 1) + (A - 1) * cw - sa);
          a0 = (A + 1) - (A - 1) * cw + sa; a1 = 2 * ((A - 1) - (A + 1) * cw); a2 = (A + 1) - (A - 1) * cw - sa;
        }
      }
      this.b0 = (float) (b0 / a0); this.b1 = (float) (b1 / a0); this.b2 = (float) (b2 / a0);
      this.a1 = (float) (a1 / a0); this.a2 = (float) (a2 / a0);
    }

    float run(float x) {
      final float y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2;
      x2 = x1; x1 = x; y2 = y1;
      y1 = Math.abs(y) < 1e-18f ? 0 : y;
      return y1;
    }
  }

  static float clamp(float v, float lo, float hi) { return v < lo ? lo : (v > hi ? hi : v); }
  private static float lin(float db) { return (float) Math.pow(10, db / 20.0); }
  private static float coef(float seconds, float rate) { return 1 - (float) Math.exp(-1 / (seconds * rate)); }

  private Settings s;
  private final float rate, scale;
  private final Biquad low = new Biquad(), mid = new Biquad(), high = new Biquad();
  private float expEnv = 1e-9f, expGainDb = 0, expHold = 0, levEnv = -1, levGainDb = 0, compEnvDb = -120, limGain = 1;
  private final float[] la;
  private int laPos = 0;
  private float peak = 0;
  private final float kExpEnv, kExpOpen, kExpClose, expHoldSamples, kLevEnv, levUpDb, levDownDb, kCompAtt, kCompRel,
      kLimAtt, kLimRel;

  /** Starts at [rate] Hz with [scale] as full scale (32768 for the voice engine's 16-bit values held as floats). */
  public MicChain(float rate, float scale, Settings settings) {
    this.rate = rate;
    this.scale = scale;
    la = new float[Math.min(256, Math.max(1, (int) (rate * 0.0015f)))];
    kExpEnv = coef(0.010f, rate);
    kExpOpen = coef(0.002f, rate);
    kExpClose = coef(0.080f, rate);
    expHoldSamples = 0.200f * rate;
    kLevEnv = coef(0.400f, rate);
    levUpDb = 4.0f / rate;
    levDownDb = 12.0f / rate;
    kCompAtt = coef(0.005f, rate);
    kCompRel = coef(0.150f, rate);
    kLimAtt = 1 - (float) Math.exp(-5.0f / la.length);
    kLimRel = coef(0.080f, rate);
    set(settings);
  }

  public float rate() { return rate; }

  /** New settings; the sound carries on without a click. */
  public void set(Settings settings) {
    s = settings.copy();
    s.clean();
    low.set(0, 200, 0.707f, s.eqLow, rate);
    mid.set(1, 2500, 0.9f, s.eqMid, rate);
    high.set(2, 6000, 0.707f, s.eqHigh, rate);
  }

  /** Processes [n] samples of [samples] in place (one channel). */
  public void process(float[] samples, int n) {
    final float inv = 1.0f / scale;
    final float gatePow = lin(s.gate) * lin(s.gate);
    final float voicePow = gatePow * 4;
    final float ceiling = 0.891f;
    for (int i = 0; i < n; i++) {
      float x = samples[i] * inv * s.boost;

      if (s.eq) {
        x = low.run(x);
        x = mid.run(x);
        x = high.run(x);
      }

      if (s.level) {
        final float p = x * x;
        expEnv += kExpEnv * (p / (s.boost * s.boost) - expEnv);
        float want = 0;
        if (expEnv > gatePow) {
          expHold = expHoldSamples;
        } else if (expHold > 0) {
          expHold -= 1;
        } else {
          final float below = 10.0f * (float) Math.log10(expEnv + 1e-12f) - s.gate;
          want = below * 3 < -30 ? -30 : below * 3;
        }
        expGainDb += (want > expGainDb ? kExpOpen : kExpClose) * (want - expGainDb);

        if (expEnv > voicePow) {
          levEnv = levEnv < 0 ? p : levEnv + kLevEnv * (p - levEnv);
          final float levelDb = 10.0f * (float) Math.log10(levEnv + 1e-12f);
          final float target = clamp(s.levelTarget - levelDb, -12, s.levelMax);
          levGainDb += clamp(target - levGainDb, -levDownDb, levUpDb);
        }
        x *= lin(expGainDb + levGainDb);
      }

      if (s.comp) {
        final float inDb = 20.0f * (float) Math.log10(Math.abs(x) + 1e-9f);
        compEnvDb += (inDb > compEnvDb ? kCompAtt : kCompRel) * (inDb - compEnvDb);
        final float over = compEnvDb - s.compThreshold;
        final float slope = 1.0f - 1.0f / s.compRatio;
        final float cut = over <= -3 ? 0 : over < 3 ? slope * (over + 3) * (over + 3) / 12.0f : slope * over;
        final float makeup = -s.compThreshold * slope * 0.5f;
        x *= lin((makeup > 12 ? 12 : makeup) - cut);
      }

      final float out = la[laPos];
      la[laPos] = x;
      laPos = (laPos + 1) % la.length;
      // Only rescan when the limiting peak leaves the window. Below the ceiling the target is always unity.
      final float a = Math.abs(x);
      if (a >= peak) {
        peak = a;
      } else if (peak > ceiling && Math.abs(out) >= peak) {
        peak = 0;
        for (float v : la) peak = Math.max(peak, Math.abs(v));
      }
      final float target = peak > ceiling ? ceiling / peak : 1;
      limGain += (target < limGain ? kLimAtt : kLimRel) * (target - limGain);
      samples[i] = clamp(out * limGain, -ceiling, ceiling) * scale;
    }
  }
}
