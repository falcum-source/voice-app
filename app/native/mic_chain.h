// The microphone's sound chain in the apps, run on every 10 ms block of the microphone before it's sent:
//   1. Boost: 100% to 500% (your own steady volume).
//   2. Equaliser: three bands (low shelf at 200 Hz, a peak at 2.5 kHz, high shelf at 6 kHz).
//   3. Automatic volume (when on):
//      - an expander that turns sound below a level down further, so the room and hiss stay quiet between words,
//      - a leveller that slowly turns your voice up or down to the same loudness (only while you talk, so it never
//        turns silence up),
//   4. Compressor (when on): evens out loud and quiet words.
//   5. Limiter (always): nothing goes over -1 dB, so a boost or a shout never clips.
//
// These settings are shared with the Rust processor (mic_chain_rs.h). The C implementation is
// the reference and the Windows fallback. Android and web have Java and JavaScript fallbacks.
// Keep changes in sync across all implementations (native/test checks their output).
//
// Plain C (C99) and C++. Not thread safe: the caller keeps settings changes and processing apart.
#ifndef DESTINOVA_MIC_CHAIN_H
#define DESTINOVA_MIC_CHAIN_H

#include <math.h>
#include <string.h>

#ifdef __cplusplus
extern "C" {
#endif

#define MIC_CHAIN_MAX_LOOKAHEAD 256 /* limiter look-ahead, in samples (1.5 ms at up to 96 kHz, rounded up) */

typedef struct {
  float boost;          /* 1 to 5 */
  int eq;               /* equaliser on */
  float eq_low_db;      /* -12 to 12 */
  float eq_mid_db;
  float eq_high_db;
  int level;            /* automatic volume on */
  float level_target_db;/* the loudness your voice is brought to, dB below full scale (-30 to -12) */
  float level_max_db;   /* the most it turns you up (0 to 24) */
  float gate_db;        /* below this the expander turns sound down (-75 to -35) */
  int comp;             /* compressor on */
  float comp_threshold_db; /* -40 to -6 */
  float comp_ratio;     /* 1.5 to 10 */
} MicChainSettings;

static inline MicChainSettings mic_chain_defaults(void) {
  MicChainSettings s;
  s.boost = 1;
  s.eq = 1;
  s.eq_low_db = -2;
  s.eq_mid_db = 2;
  s.eq_high_db = 1;
  s.level = 0;
  s.level_target_db = -20;
  s.level_max_db = 12;
  s.gate_db = -55;
  s.comp = 0;
  s.comp_threshold_db = -24;
  s.comp_ratio = 3;
  return s;
}

typedef struct {
  float b0, b1, b2, a1, a2;
  float x1, x2, y1, y2;
} MicBiquad;

typedef struct {
  MicChainSettings s;
  float rate;
  float scale; /* full scale of the samples: 32768 for the voice engine's 16-bit values held as floats, 1 in a browser */
  MicBiquad low, mid, high;
  /* expander */
  float exp_env, exp_gain_db, exp_hold;
  /* leveller */
  float lev_env, lev_gain_db;
  /* compressor */
  float comp_env_db, comp_gain_db;
  /* limiter */
  float la[MIC_CHAIN_MAX_LOOKAHEAD];
  int la_len, la_pos;
  float lim_gain, peak;
  /* time constants (per-sample smoothing factors) */
  float k_exp_env, k_exp_open, k_exp_close, k_lev_env, k_comp_att, k_comp_rel, k_lim_att, k_lim_rel;
  float exp_hold_samples, lev_up_db, lev_down_db;
} MicChain;

static inline float mic_db_to_lin(float db) { return powf(10.0f, db / 20.0f); }
static inline float mic_clamp(float v, float lo, float hi) { return v < lo ? lo : (v > hi ? hi : v); }
static inline float mic_coef(float seconds, float rate) { return 1.0f - expf(-1.0f / (seconds * rate)); }

/* RBJ audio EQ cookbook filters. kind: 0 low shelf, 1 peak, 2 high shelf. */
static inline void mic_biquad_set(MicBiquad *f, int kind, float hz, float q, float db, float rate) {
  const double A = pow(10.0, db / 40.0);
  if (hz > rate * 0.45f) hz = rate * 0.45f;
  const double w = 2 * 3.14159265358979323846 * hz / rate, cw = cos(w), sw = sin(w);
  double b0, b1, b2, a0, a1, a2;
  if (kind == 1) {
    const double alpha = sw / (2 * q);
    b0 = 1 + alpha * A;
    b1 = -2 * cw;
    b2 = 1 - alpha * A;
    a0 = 1 + alpha / A;
    a1 = -2 * cw;
    a2 = 1 - alpha / A;
  } else {
    const double alpha = sw / 2 * sqrt(2.0); /* shelf slope 1 */
    const double sa = 2 * sqrt(A) * alpha;
    if (kind == 0) {
      b0 = A * ((A + 1) - (A - 1) * cw + sa);
      b1 = 2 * A * ((A - 1) - (A + 1) * cw);
      b2 = A * ((A + 1) - (A - 1) * cw - sa);
      a0 = (A + 1) + (A - 1) * cw + sa;
      a1 = -2 * ((A - 1) + (A + 1) * cw);
      a2 = (A + 1) + (A - 1) * cw - sa;
    } else {
      b0 = A * ((A + 1) + (A - 1) * cw + sa);
      b1 = -2 * A * ((A - 1) + (A + 1) * cw);
      b2 = A * ((A + 1) + (A - 1) * cw - sa);
      a0 = (A + 1) - (A - 1) * cw + sa;
      a1 = 2 * ((A - 1) - (A + 1) * cw);
      a2 = (A + 1) - (A - 1) * cw - sa;
    }
  }
  f->b0 = (float)(b0 / a0);
  f->b1 = (float)(b1 / a0);
  f->b2 = (float)(b2 / a0);
  f->a1 = (float)(a1 / a0);
  f->a2 = (float)(a2 / a0);
}

static inline float mic_biquad_run(MicBiquad *f, float x) {
  const float y = f->b0 * x + f->b1 * f->x1 + f->b2 * f->x2 - f->a1 * f->y1 - f->a2 * f->y2;
  f->x2 = f->x1;
  f->x1 = x;
  f->y2 = f->y1;
  // Let a decaying filter reach zero before it enters the subnormal range.
  f->y1 = fabsf(y) < 1e-18f ? 0 : y;
  return f->y1;
}

static inline void mic_chain_clean(MicChainSettings *s) {
  s->boost = mic_clamp(s->boost, 1, 5);
  s->eq_low_db = mic_clamp(s->eq_low_db, -12, 12);
  s->eq_mid_db = mic_clamp(s->eq_mid_db, -12, 12);
  s->eq_high_db = mic_clamp(s->eq_high_db, -12, 12);
  s->level_target_db = mic_clamp(s->level_target_db, -30, -12);
  s->level_max_db = mic_clamp(s->level_max_db, 0, 24);
  s->gate_db = mic_clamp(s->gate_db, -75, -35);
  s->comp_threshold_db = mic_clamp(s->comp_threshold_db, -40, -6);
  s->comp_ratio = mic_clamp(s->comp_ratio, 1.5f, 10);
}

/* New settings; the sound carries on without a click. */
static inline void mic_chain_set(MicChain *c, const MicChainSettings *s) {
  c->s = *s;
  mic_chain_clean(&c->s);
  mic_biquad_set(&c->low, 0, 200, 0.707f, c->s.eq_low_db, c->rate);
  mic_biquad_set(&c->mid, 1, 2500, 0.9f, c->s.eq_mid_db, c->rate);
  mic_biquad_set(&c->high, 2, 6000, 0.707f, c->s.eq_high_db, c->rate);
}

/* Starts (again) at [rate] Hz with [scale] as full scale. */
static inline void mic_chain_init(MicChain *c, float rate, float scale, const MicChainSettings *s) {
  memset(c, 0, sizeof(*c));
  c->rate = rate;
  c->scale = scale;
  c->exp_env = 1e-9f;
  c->exp_gain_db = 0;
  c->lev_env = -1; /* not measured yet */
  c->lev_gain_db = 0;
  c->comp_env_db = -120;
  c->lim_gain = 1;
  c->la_len = (int)(rate * 0.0015f);
  if (c->la_len < 1) c->la_len = 1;
  if (c->la_len > MIC_CHAIN_MAX_LOOKAHEAD) c->la_len = MIC_CHAIN_MAX_LOOKAHEAD;
  c->k_exp_env = mic_coef(0.010f, rate);
  c->k_exp_open = mic_coef(0.002f, rate);
  c->k_exp_close = mic_coef(0.080f, rate);
  c->exp_hold_samples = 0.200f * rate;
  c->k_lev_env = mic_coef(0.400f, rate);
  c->lev_up_db = 4.0f / rate;    /* turns you up at most 4 dB a second */
  c->lev_down_db = 12.0f / rate; /* and down at most 12 dB a second */
  c->k_comp_att = mic_coef(0.005f, rate);
  c->k_comp_rel = mic_coef(0.150f, rate);
  c->k_lim_att = 1.0f - expf(-5.0f / (float)c->la_len); /* all the way down within the look-ahead */
  c->k_lim_rel = mic_coef(0.080f, rate);
  mic_chain_set(c, s);
}

/* Processes [n] samples in place (one channel). */
static inline void mic_chain_process(MicChain *c, float *samples, int n) {
  const MicChainSettings *s = &c->s;
  const float inv = 1.0f / c->scale;
  const float gate_pow = mic_db_to_lin(s->gate_db) * mic_db_to_lin(s->gate_db);
  const float voice_pow = gate_pow * 4; /* 6 dB above the gate counts as talking, for the leveller */
  const float ceiling = 0.891f;         /* -1 dB */
  for (int i = 0; i < n; i++) {
    float x = samples[i] * inv * s->boost;

    if (s->eq) {
      x = mic_biquad_run(&c->low, x);
      x = mic_biquad_run(&c->mid, x);
      x = mic_biquad_run(&c->high, x);
    }

    if (s->level) {
      /* Expander: 1:4 below the gate, at most 30 dB down; opens fast, holds, then closes slowly. */
      /* The gate compares the sound as it came in (before the boost), so boosting doesn't open it for hiss. */
      const float p = x * x;
      c->exp_env += c->k_exp_env * (p / (s->boost * s->boost) - c->exp_env);
      float want = 0;
      if (c->exp_env > gate_pow) {
        c->exp_hold = c->exp_hold_samples;
      } else if (c->exp_hold > 0) {
        c->exp_hold -= 1;
      } else {
        const float below = 10.0f * log10f(c->exp_env + 1e-12f) - s->gate_db; /* negative */
        want = below * 3 < -30 ? -30 : below * 3;
      }
      c->exp_gain_db += (want > c->exp_gain_db ? c->k_exp_open : c->k_exp_close) * (want - c->exp_gain_db);

      /* Leveller: follows the loudness only while you talk, and moves the gain slowly towards the target. */
      if (c->exp_env > voice_pow) {
        c->lev_env = c->lev_env < 0 ? p : c->lev_env + c->k_lev_env * (p - c->lev_env);
        const float level_db = 10.0f * log10f(c->lev_env + 1e-12f);
        const float target = mic_clamp(s->level_target_db - level_db, -12, s->level_max_db);
        const float step = target - c->lev_gain_db;
        c->lev_gain_db += mic_clamp(step, -c->lev_down_db, c->lev_up_db);
      }
      x *= mic_db_to_lin(c->exp_gain_db + c->lev_gain_db);
    }

    if (s->comp) {
      /* Compressor with a 6 dB soft knee, and half the gain it takes off loud sound given back. */
      const float a = fabsf(x);
      const float in_db = 20.0f * log10f(a + 1e-9f);
      c->comp_env_db += (in_db > c->comp_env_db ? c->k_comp_att : c->k_comp_rel) * (in_db - c->comp_env_db);
      const float over = c->comp_env_db - s->comp_threshold_db;
      const float slope = 1.0f - 1.0f / s->comp_ratio;
      float cut;
      if (over <= -3) cut = 0;
      else if (over < 3) cut = slope * (over + 3) * (over + 3) / 12.0f;
      else cut = slope * over;
      const float makeup = -s->comp_threshold_db * slope * 0.5f;
      x *= mic_db_to_lin((makeup > 12 ? 12 : makeup) - cut);
    }

    /* Limiter: looks 1.5 ms ahead, so it turns down before a peak instead of clipping it. */
    const float out = c->la[c->la_pos];
    c->la[c->la_pos] = x;
    c->la_pos = (c->la_pos + 1) % c->la_len;
    /* Only rescan when the limiting peak leaves the window. Below the ceiling the target is always unity. */
    const float a = fabsf(x);
    if (a >= c->peak) {
      c->peak = a;
    } else if (c->peak > ceiling && fabsf(out) >= c->peak) {
      c->peak = 0;
      for (int j = 0; j < c->la_len; j++) {
        const float v = fabsf(c->la[j]);
        if (v > c->peak) c->peak = v;
      }
    }
    const float want = c->peak > ceiling ? ceiling / c->peak : 1;
    c->lim_gain += (want < c->lim_gain ? c->k_lim_att : c->k_lim_rel) * (want - c->lim_gain);
    float y = out * c->lim_gain;
    y = mic_clamp(y, -ceiling, ceiling);
    samples[i] = y * c->scale;
  }
}

#ifdef __cplusplus
}
#endif

#endif
