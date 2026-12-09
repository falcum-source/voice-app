// "Tune to my voice" (iPhone app, Settings → Voice & audio): picks the microphone clean-up's settings for one person,
// from about 15 seconds of their microphone in a call (talking, a quiet moment, a few taps on the phone).
//
// It runs the recording through the same clean-up as ios/Runner/MicCleanup.m (low cut, RNNoise, the voice gate with
// its 20 ms hold-back) at every strength and gate level, and keeps the one that lets the fewest noises through while
// keeping (nearly) all of the words. What counts as a word and what as noise comes from RNNoise's own guess on the
// recording (its voice chance), so the person doesn't have to follow a script.
//
// It finds:
//  - the gate's levels (where it opens and closes), from the person's voice and room,
//  - the strength (light, normal or strong: RNNoise once or twice, and how sure it must be of a voice),
//  - the low cut: higher when the room rumbles and the voice doesn't reach that low, lower for a deep voice,
//  - a mic boost when the voice comes in quiet.
//
// Keep the gate here the same as MicCleanup.m's (kNeedBlocks, kHoldBlocks, kDelayBlocks, kVoiceShare, the voice range
// 200 Hz to 4 kHz, and the voice chance per strength). Checked by native/test/run_tune.c.
//
// Plain C (C99). Allocates while it runs (not for the audio thread).
#ifndef DESTINOVA_MIC_TUNE_H
#define DESTINOVA_MIC_TUNE_H

#include <math.h>
#include <stdlib.h>
#include <string.h>

#include "mic_denoise.h"

#ifdef __cplusplus
extern "C" {
#endif

enum {
  MIC_TUNE_OK = 0,
  MIC_TUNE_TOO_SHORT = 1, /* under 4 seconds */
  MIC_TUNE_NO_VOICE = 2,  /* under 1.5 seconds of talking */
  MIC_TUNE_NO_QUIET = 3,  /* under half a second without talking */
};

typedef struct {
  int error;           /* MIC_TUNE_* */
  /* The settings it picked. */
  int strength;        /* 1 light, 2 normal, 3 strong */
  float low_cut_hz;    /* 80 to 160 */
  float open_db;       /* the gate opens above this (voice range level, dB below full scale) */
  float close_db;      /* and closes below this */
  float boost;         /* 1 to 2 (1: leave the boost as it is) */
  /* What it heard, for showing the person. */
  float voice_db;      /* the voice's level (voice range) */
  float room_db;       /* the room between words (voice range) */
  float taps_db;       /* the loudest noises (taps, knocks); room_db if there were none */
  float voice_kept;    /* 0 to 1: share of the talking that gets through with these settings */
  float noise_out;     /* 0 to 1: share of the noise that friends would still hear */
  int voice_blocks, quiet_blocks, tap_blocks; /* 10 ms blocks of each */
} MicTuneResult;

/* The gate, as MicCleanup.m's. */
#define MIC_TUNE_NEED 3        /* kNeedBlocks */
#define MIC_TUNE_HOLD 30       /* kHoldBlocks */
#define MIC_TUNE_DELAY 2       /* kDelayBlocks */
#define MIC_TUNE_SHARE 0.4f    /* kVoiceShare */
#define MIC_TUNE_GAP 8.0f      /* the gate closes this many dB below where it opens */
static const float mic_tune_chance[4] = {0, 0, 0.3f, 0.5f}; /* kVoiceChance */

typedef struct {
  double b0, b1, b2, a1, a2, x1, x2, y1, y2;
} MicTuneFilter;

static inline void mic_tune_filter(MicTuneFilter *f, int high_pass, double hz, double rate) {
  const double w = 2 * 3.14159265358979 * hz / rate, cw = cos(w), alpha = sin(w) / (2 * 0.70710678118654752);
  const double a0 = 1 + alpha;
  memset(f, 0, sizeof(*f));
  if (high_pass) {
    f->b0 = (1 + cw) / 2 / a0;
    f->b1 = -(1 + cw) / a0;
  } else {
    f->b0 = (1 - cw) / 2 / a0;
    f->b1 = (1 - cw) / a0;
  }
  f->b2 = f->b0;
  f->a1 = -2 * cw / a0;
  f->a2 = (1 - alpha) / a0;
}

static inline float mic_tune_run(MicTuneFilter *f, float x) {
  const double y = f->b0 * x + f->b1 * f->x1 + f->b2 * f->x2 - f->a1 * f->y1 - f->a2 * f->y2;
  f->x2 = f->x1;
  f->x1 = x;
  f->y2 = f->y1;
  f->y1 = y;
  return (float)y;
}

static inline float mic_tune_db(double energy) { return (float)(10 * log10(energy / (32768.0 * 32768.0) + 1e-12)); }

/* Per 10 ms block, after the low cut and [passes] of RNNoise: the voice range's level (dB), its share of the energy
   and RNNoise's voice chance; and before RNNoise (optional): the voice range's level, the level below 200 Hz and the
   whole level. */
typedef struct {
  float *voice_db, *share, *vad, *raw_db, *low_db, *all_db;
} MicTuneBlocks;

static inline void mic_tune_measure(const float *x, int blocks, int n, int rate, float low_cut, int passes,
                                    MicTuneBlocks *out) {
  MicTuneFilter cut, vlow, vhigh, rlow, rhigh, lowband;
  const double top = rate * 0.45 < 4000 ? rate * 0.45 : 4000;
  mic_tune_filter(&cut, 1, low_cut, rate);
  mic_tune_filter(&vlow, 1, 200, rate);
  mic_tune_filter(&vhigh, 0, top, rate);
  mic_tune_filter(&rlow, 1, 200, rate);
  mic_tune_filter(&rhigh, 0, top, rate);
  mic_tune_filter(&lowband, 0, 200, rate);
  MicDenoise denoise;
  mic_denoise_init(&denoise);
  mic_denoise_set(&denoise, passes <= 0 ? 0 : passes == 1 ? 1 : 3);
  float block[MIC_DENOISE_MAX_BLOCK];
  for (int b = 0; b < blocks; b++) {
    double all = 0, low = 0, raw = 0;
    for (int i = 0; i < n; i++) {
      const float y = mic_tune_run(&cut, x[b * n + i]);
      const float l = mic_tune_run(&lowband, y);
      const float v = mic_tune_run(&rhigh, mic_tune_run(&rlow, y));
      all += (double)y * y;
      low += (double)l * l;
      raw += (double)v * v;
      block[i] = y;
    }
    if (out->raw_db != NULL) out->raw_db[b] = mic_tune_db(raw / n);
    if (out->low_db != NULL) out->low_db[b] = mic_tune_db(low / n);
    if (out->all_db != NULL) out->all_db[b] = mic_tune_db(all / n);
    const int denoised = mic_denoise_process(&denoise, block, n);
    double e = 0, v = 0;
    for (int i = 0; i < n; i++) {
      const float s = mic_tune_run(&vhigh, mic_tune_run(&vlow, block[i]));
      e += (double)block[i] * block[i];
      v += (double)s * s;
    }
    out->voice_db[b] = mic_tune_db(v / n);
    out->share[b] = e > 0 ? (float)(v / e) : 0;
    out->vad[b] = denoised ? denoise.vad : 1;
  }
  mic_denoise_free(&denoise);
}

static int mic_tune_cmp(const void *a, const void *b) {
  const float x = *(const float *)a, y = *(const float *)b;
  return x < y ? -1 : x > y;
}

/* The [p]th fraction (0 to 1) of [count] values picked by [use] (or all, if [use] is NULL). */
static inline float mic_tune_pick(const float *values, const unsigned char *use, int count, float p, float fallback) {
  float *tmp = (float *)malloc(sizeof(float) * (count > 0 ? count : 1));
  int m = 0;
  for (int i = 0; i < count; i++) {
    if (use == NULL || use[i]) tmp[m++] = values[i];
  }
  float r = fallback;
  if (m > 0) {
    qsort(tmp, m, sizeof(float), mic_tune_cmp);
    int k = (int)(p * (m - 1) + 0.5f);
    r = tmp[k < 0 ? 0 : k >= m ? m - 1 : k];
  }
  free(tmp);
  return r;
}

/* Runs the gate over the blocks; passed[b] is 1 if block b comes out (the gate as it is 20 ms later, when that block
   leaves the hold-back). */
static inline void mic_tune_gate(const MicTuneBlocks *m, int blocks, float open_db, float close_db, float chance,
                                 int denoised, unsigned char *passed) {
  int above = 0, hold = 0, open = 0;
  unsigned char *state = passed; /* written ahead, read back below */
  for (int b = 0; b < blocks; b++) {
    const int like = m->voice_db[b] > open_db && m->share[b] > MIC_TUNE_SHARE && (!denoised || m->vad[b] >= chance);
    above = like ? above + 1 : 0;
    if (!open) {
      if (above >= MIC_TUNE_NEED) {
        open = 1;
        hold = MIC_TUNE_HOLD;
      }
    } else if (m->voice_db[b] > close_db) {
      hold = MIC_TUNE_HOLD;
    } else if (--hold <= 0) {
      open = 0;
    }
    state[b] = (unsigned char)open;
  }
  for (int b = 0; b < blocks; b++) passed[b] = state[b + MIC_TUNE_DELAY < blocks ? b + MIC_TUNE_DELAY : blocks - 1];
}

/* The share of the talking blocks that get through, and (into [noise_out], if given) the share of the noise that
   does: each noise block that gets through counts by how loud RNNoise leaves it (voice range, after vs before), so a
   noise it has mostly taken out counts for little. */
static inline float mic_tune_score(const MicTuneBlocks *m, const MicTuneBlocks *ref, const unsigned char *kind,
                                   const unsigned char *passed, int blocks, float *noise_out) {
  int kept = 0, voice = 0, noise = 0;
  double out = 0;
  for (int b = 0; b < blocks; b++) {
    if (kind[b] == 1) {
      voice++;
      kept += passed[b];
    } else if (kind[b] >= 2) {
      noise++;
      if (passed[b]) {
        const float left = m->voice_db[b] - ref->raw_db[b];
        out += left >= 0 ? 1 : pow(10, left / 10);
      }
    }
  }
  if (noise_out != NULL) *noise_out = noise > 0 ? (float)(out / noise) : 0;
  return voice > 0 ? (float)kept / voice : 0;
}

/* Tunes from [n] samples at [rate] Hz (16-bit values held as floats, as the voice engine gives them, one channel). */
static inline MicTuneResult mic_tune(const float *x, int n, int rate) {
  MicTuneResult r;
  memset(&r, 0, sizeof(r));
  r.strength = 2;
  r.low_cut_hz = 120;
  r.open_db = -46;
  r.close_db = -54;
  r.boost = 1;
  const int block = rate / 100;
  const int blocks = block > 0 ? n / block : 0;
  if (block <= 0 || block > MIC_DENOISE_MAX_BLOCK || blocks < 400) {
    r.error = MIC_TUNE_TOO_SHORT;
    return r;
  }

  /* 1. What's talking and what's noise: RNNoise's voice chance on the sound with only a gentle low cut. */
  MicTuneBlocks ref;
  float *mem = (float *)calloc((size_t)blocks * 6, sizeof(float));
  ref.voice_db = mem;
  ref.share = mem + blocks;
  ref.vad = mem + 2 * blocks;
  ref.raw_db = mem + 3 * blocks;
  ref.low_db = mem + 4 * blocks;
  ref.all_db = mem + 5 * blocks;
  mic_tune_measure(x, blocks, block, rate, 60, 1, &ref);
  /* The voice chance of a block and its neighbours: RNNoise's guess jumps around within a word. */
  float *chance = (float *)malloc(sizeof(float) * blocks);
  for (int b = 0; b < blocks; b++) {
    float v = ref.vad[b];
    if (b > 0 && ref.vad[b - 1] > v) v = (v + ref.vad[b - 1]) / 2;
    if (b + 1 < blocks && ref.vad[b + 1] > v) v = (v + ref.vad[b + 1]) / 2;
    chance[b] = v;
  }
  unsigned char *kind = (unsigned char *)calloc(blocks, 1); /* 0 unsure, 1 voice, 2 quiet, 3 tap */
  unsigned char *pick = (unsigned char *)calloc(blocks, 1);
  for (int b = 0; b < blocks; b++) pick[b] = chance[b] < 0.25f;
  const float floor_db = mic_tune_pick(ref.raw_db, pick, blocks, 0.3f, -90);
  const float floor_all = mic_tune_pick(ref.all_db, pick, blocks, 0.3f, -90);
  for (int b = 0; b < blocks; b++) {
    if (chance[b] >= 0.7f && ref.raw_db[b] > floor_db + 6) {
      kind[b] = 1;
    } else if (chance[b] < 0.25f) {
      kind[b] = ref.all_db[b] > floor_all + 10 ? 3 : 2;
    }
  }
  /* A tap's tail rings on for a moment: the blocks right after one count as the tap. */
  for (int b = 1; b < blocks; b++) {
    if (kind[b] == 2 && kind[b - 1] == 3 && ref.all_db[b] > floor_all + 4) kind[b] = 3;
  }
  for (int b = 0; b < blocks; b++) {
    if (kind[b] == 1) r.voice_blocks++;
    if (kind[b] == 2) r.quiet_blocks++;
    if (kind[b] == 3) r.tap_blocks++;
  }

  for (int b = 0; b < blocks; b++) pick[b] = kind[b] == 1;
  r.voice_db = mic_tune_pick(ref.raw_db, pick, blocks, 0.5f, -90);
  const float voice_all = mic_tune_pick(ref.all_db, pick, blocks, 0.5f, -90);
  for (int b = 0; b < blocks; b++) pick[b] = kind[b] == 2;
  r.room_db = mic_tune_pick(ref.raw_db, pick, blocks, 0.5f, floor_db);
  for (int b = 0; b < blocks; b++) pick[b] = kind[b] == 3;
  r.taps_db = r.tap_blocks > 0 ? mic_tune_pick(ref.raw_db, pick, blocks, 0.9f, r.room_db) : r.room_db;

  if (r.voice_blocks < 150 || r.quiet_blocks + r.tap_blocks < 50) {
    r.error = r.voice_blocks < 150 ? MIC_TUNE_NO_VOICE : MIC_TUNE_NO_QUIET;
    free(mem);
    free(chance);
    free(kind);
    free(pick);
    return r;
  }

  /* 2. The low cut: how much of the voice and of the noise is below 200 Hz. */
  double vlow = 0, vall = 0, nlow = 0, nall = 0;
  for (int b = 0; b < blocks; b++) {
    const double low = pow(10, ref.low_db[b] / 10), all = pow(10, ref.all_db[b] / 10);
    if (kind[b] == 1) vlow += low, vall += all;
    if (kind[b] >= 2) nlow += low, nall += all;
  }
  const double voice_low = vall > 0 ? vlow / vall : 0, noise_low = nall > 0 ? nlow / nall : 0;
  r.low_cut_hz = noise_low > 0.5 && voice_low < 0.25 ? 160 : voice_low > 0.4 && noise_low < 0.5 ? 80 : 120;

  /* 3. Every strength and gate level on the recording, through the same clean-up as in a call. */
  MicTuneBlocks runs[2];
  float *mem2 = (float *)calloc((size_t)blocks * 6, sizeof(float));
  for (int p = 0; p < 2; p++) {
    runs[p].voice_db = mem2 + (3 * p) * blocks;
    runs[p].share = mem2 + (3 * p + 1) * blocks;
    runs[p].vad = mem2 + (3 * p + 2) * blocks;
    runs[p].raw_db = NULL;
    runs[p].low_db = NULL;
    runs[p].all_db = NULL;
    mic_tune_measure(x, blocks, block, rate, r.low_cut_hz, p + 1, &runs[p]);
  }
  unsigned char *passed = (unsigned char *)malloc(blocks);
  unsigned char *voice_pick = (unsigned char *)malloc(blocks), *room_pick = (unsigned char *)malloc(blocks);
  for (int b = 0; b < blocks; b++) voice_pick[b] = kind[b] == 1, room_pick[b] = kind[b] == 2;
  /* For each strength: the highest gate level that still keeps nearly all of the words (the higher, the fewer noises
     open it; a level only just under the voice is what holds up best in a call), and how much noise gets through
     there. Then the strength that lets the least through. */
  float best_score = 1e9f, best_open = -62;
  int best_strength = 0;
  float fallback_kept = -1, fallback_open = -62;
  int fallback_strength = 2;
  for (int strength = 1; strength <= 3; strength++) {
    const MicTuneBlocks *m = &runs[strength >= 3 ? 1 : 0];
    float top = 0, top_out = 1;
    int found = 0;
    for (float open = -62; open <= -20.01f; open += 1) {
      mic_tune_gate(m, blocks, open, open - MIC_TUNE_GAP, mic_tune_chance[strength], 1, passed);
      const float k = mic_tune_score(m, &ref, kind, passed, blocks, NULL);
      if (k > fallback_kept + 0.001f) fallback_kept = k, fallback_open = open, fallback_strength = strength;
      if (k < 0.98f) break; /* keeps fewer words from here up */
      found = 1;
      top = open;
    }
    if (!found) continue;
    /* Not too near the voice: a recording of a few seconds doesn't show how softly someone can talk, so the gate
       stays 10 dB under the quietest tenth of the voice, and 4 dB under the highest level that kept the words. But
       above the room as the clean-up leaves it (its loud tenth), so the room never opens it. */
    float voice_soft = mic_tune_pick(m->voice_db, voice_pick, blocks, 0.1f, top);
    float room_loud = mic_tune_pick(m->voice_db, room_pick, blocks, 0.9f, -90);
    float use = top - 4 < voice_soft - 10 ? top - 4 : voice_soft - 10;
    if (use < room_loud + 6) use = room_loud + 6 < top ? room_loud + 6 : top;
    if (use < -62) use = -62;
    mic_tune_gate(m, blocks, use, use - MIC_TUNE_GAP, mic_tune_chance[strength], 1, passed);
    mic_tune_score(m, &ref, kind, passed, blocks, &top_out);
    /* Two RNNoise passes can make a voice sound watery: strong only when it clearly does better. Light (no voice
       check) only when it's as good. */
    const float score = top_out + (strength == 3 ? 0.03f : 0) + (strength == 1 ? 0.01f : 0);
    if (score < best_score) best_score = score, best_open = use, best_strength = strength;
  }
  if (best_strength == 0) {
    best_strength = fallback_strength;
    best_open = fallback_open;
  }
  const float open = best_open;
  r.strength = best_strength;
  r.open_db = open;
  r.close_db = open - MIC_TUNE_GAP;
  {
    const MicTuneBlocks *m = &runs[best_strength >= 3 ? 1 : 0];
    mic_tune_gate(m, blocks, r.open_db, r.close_db, mic_tune_chance[best_strength], 1, passed);
    r.voice_kept = mic_tune_score(m, &ref, kind, passed, blocks, &r.noise_out);
  }

  /* 4. A quiet voice (under -32 dB) gets a boost towards -28 dB. */
  if (voice_all < -32) {
    const float boost = powf(10, (-28 - voice_all) / 20);
    r.boost = boost > 2 ? 2 : boost;
  }

  free(passed);
  free(voice_pick);
  free(room_pick);
  free(mem2);
  free(mem);
  free(chance);
  free(kind);
  free(pick);
  return r;
}

#ifdef __cplusplus
}
#endif

#endif
