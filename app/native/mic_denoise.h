// RNNoise for the apps' microphone: the same small neural network the website uses (web/noise/), which takes out
// fans, hiss, typing, clicks and handling noise while keeping the voice. Like the website:
//   strength 1 (light): one pass, 2 (normal) and 3 (strong): two passes (the second takes out most of what the first
//   leaves). The caller's noise gate runs after it, on the cleaned-up sound.
//
// It takes the voice engine's 10 ms blocks (16-bit values held as floats, one channel) at any rate the engine uses:
// RNNoise itself works on 10 ms at 48 kHz, so other rates are brought up to 48 kHz and back. No delay is added on top
// of RNNoise's own at 48 kHz. At other rates conversion adds 16 samples at each rate (e.g. 0.7 ms at 44.1 kHz).
//
// The RNNoise source: the 2025 one in native/rnnoise2/, built from native/rnnoise2_all.c (all the apps), or the older
// native/rnnoise/ (xiph/rnnoise 1cbdbcf, BSD, see native/rnnoise/COPYING), from native/rnnoise_all.c (now only in
// tests). Same functions.
//
// Another cleaner can run first on each 48 kHz frame (mic_denoise_set_filter): the apps' DeepFilterNet (native/dfn;
// ios/Runner/MicCleanup.m, native/mic_cleanup.h). RNNoise then either runs after it on the sound, or only listens to say whether it's a voice (vad).
//
// Plain C (C99) and C++. Not thread safe: the caller keeps strength changes and processing apart.
#ifndef DESTINOVA_MIC_DENOISE_H
#define DESTINOVA_MIC_DENOISE_H

#include <math.h>
#include <string.h>

#include "mic_resample.h"
#include "rnnoise/rnnoise.h"

#ifdef __cplusplus
extern "C" {
#endif

#define MIC_DENOISE_FRAME 480 /* RNNoise's 10 ms at 48 kHz */
#define MIC_DENOISE_MAX_BLOCK 960

typedef struct {
  DenoiseState *pass[2];
  int strength;   /* 0 off, 1 light, 2 normal, 3 strong */
  int block;      /* samples per 10 ms at the engine's rate; 0 until the first block */
  MicResampler to48, from48;
  float vad;      /* RNNoise's last guess (0 to 1) that the block holds voice */
  /* Another cleaner run first on each 48 kHz frame (in place, 16-bit values held as floats; returns 0 if it couldn't,
     and RNNoise then cleans instead), and whether RNNoise then runs on the sound (1) or only listens for a voice (0). */
  int (*filter)(void *ctx, float *frame);
  void *filterCtx;
  int filterThenClean;
  int filtered; /* whether the other cleaner ran on the last block */
  float listen[MIC_DENOISE_FRAME]; /* a copy RNNoise listens to */
  float frame[MIC_DENOISE_FRAME];
} MicDenoise;

static inline void mic_denoise_init(MicDenoise *d) {
  memset(d, 0, sizeof(*d));
}

static inline void mic_denoise_free(MicDenoise *d) {
  for (int p = 0; p < 2; p++) {
    if (d->pass[p] != NULL) rnnoise_destroy(d->pass[p]);
    d->pass[p] = NULL;
  }
}

/// Sets the strength (0 to 3). Passes that are turned on start fresh.
static inline void mic_denoise_set(MicDenoise *d, int strength) {
  if (strength < 0) strength = 0;
  if (strength > 3) strength = 3;
  const int passes = strength == 0 ? 0 : strength == 1 ? 1 : 2;
  for (int p = 0; p < 2; p++) {
    if (p < passes && d->pass[p] == NULL) d->pass[p] = rnnoise_create(NULL);
    if (p >= passes && d->pass[p] != NULL) {
      rnnoise_destroy(d->pass[p]);
      d->pass[p] = NULL;
    }
  }
  d->strength = strength;
  if (strength == 0) {
    d->vad = 1;
    d->filtered = d->block = 0;
  }
}

/// Sets the cleaner run first on each 48 kHz frame (NULL: none), and whether RNNoise then also cleans (1) or only
/// listens for a voice (0). RNNoise must be on ([mic_denoise_set] above 0) either way.
static inline void mic_denoise_set_filter(MicDenoise *d, int (*filter)(void *, float *), void *ctx, int thenClean) {
  d->filter = filter;
  d->filterCtx = ctx;
  d->filterThenClean = thenClean;
}

/// Cleans up one 10 ms block ([n] samples, so the rate is n × 100) in place. Returns 0 if it left it as it was.
static inline int mic_denoise_process(MicDenoise *d, float *x, int n) {
  if (d->strength == 0 || !d->pass[0] || n <= 0 || n > MIC_DENOISE_MAX_BLOCK) return 0;
  if (n != d->block) {
    d->block = n;
    if (n != MIC_DENOISE_FRAME) {
      mic_resample_init(&d->to48, n, MIC_DENOISE_FRAME);
      mic_resample_init(&d->from48, MIC_DENOISE_FRAME, n);
    }
  }
  // At 48 kHz we can process the caller's frame in place.
  float *f = x;
  if (n != MIC_DENOISE_FRAME) {
    f = d->frame;
    mic_resample(&d->to48, x, n, f, MIC_DENOISE_FRAME);
  }
  float vad = 0;
  const int filtered = d->filter != NULL && d->filter(d->filterCtx, f);
  d->filtered = filtered;
  if (filtered && !d->filterThenClean && d->pass[0] != NULL) {
    memcpy(d->listen, f, sizeof(d->listen));
    vad = rnnoise_process_frame(d->pass[0], d->listen, d->listen);
  }
  for (int p = 0; p < 2 && (!filtered || d->filterThenClean); p++) {
    if (d->pass[p] == NULL) continue;
    const float v = rnnoise_process_frame(d->pass[p], f, f);
    if (p == 0) vad = v;
  }
  d->vad = vad;
  if (n != MIC_DENOISE_FRAME) {
    mic_resample(&d->from48, f, MIC_DENOISE_FRAME, x, n);
  }
  return 1;
}

#ifdef __cplusplus
}
#endif

#endif
