// Automatic microphone level for calls. Measure the cleaned voice in 10 ms
// blocks before manual boost, EQ and limiting. No extra buffering or lookahead.
#pragma once

#include <math.h>
#include <string.h>

typedef struct {
  int on;
  float targetDb, maxDb, floorDb, boost;
} MicAutoLevelSettings;

typedef struct {
  float speechPower, gainDb;
  int voiced, quiet;
} MicAutoLevel;

static inline void mic_auto_level_reset(MicAutoLevel *s) {
  memset(s, 0, sizeof(*s));
}

// 16-bit samples held as floats. A high level alone (fan, keyboard, music)
// must never be enough to turn up the room. Speech probability comes from
// the same pass of RNNoise the microphone already runs.
static inline void mic_auto_level_process(MicAutoLevel *s, const MicAutoLevelSettings *settings, float probability,
                                     float *samples, int n) {
  if (!settings->on) {
    mic_auto_level_reset(s);
    return;
  }
  double energy = 0;
  float peak = 0;
  for (int i = 0; i < n; i++) {
    const float x = samples[i] / 32768.0f;
    energy += (double)x * x;
    if (fabsf(x) > peak) peak = fabsf(x);
  }
  const float power = (float)(energy / n);
  const float floorPower = powf(10, settings->floorDb * 0.1f);
  const int speech = probability > 0.65f && power > 2 * floorPower;
  if (speech) {
    // Learn the first 100 ms of speech quickly, then average across syllables
    // (~0.5 s). Follow a large jump in loudness sooner. Ignore pauses.
    const float speed = s->voiced < 10 ? 1.0f / (s->voiced + 1) : power > 9 * s->speechPower ? 0.1f : 0.02f;
    s->speechPower += (power - s->speechPower) * speed;
    if (s->voiced < 100) s->voiced++;
    s->quiet = 0;
  } else {
    if (s->quiet < 200) s->quiet++;
    if (s->voiced == 1 || s->quiet >= 150) s->voiced = 0;
  }

  // Give consonants and short gaps a little room. Fade back to unity in
  // pauses instead of keeping a quiet speaker's boost on background sound.
  float wanted = 0;
  if (s->voiced >= 2 && s->quiet < 12) {
    const float boosted = s->speechPower * settings->boost * settings->boost;
    wanted = settings->targetDb - 10 * log10f(boosted + 1e-12f);
    // Keep an already well-levelled voice natural. Leave a small margin for stressed syllables.
    if (wanted < 0) wanted = fminf(0, wanted + 2.0f);
    wanted = fminf(settings->maxDb, fmaxf(-8, wanted));
    if (wanted > 0) {
      // Leave space for the next peak and for any manual mic boost.
      const float headroom = 20 * log10f(0.85f / (peak * settings->boost + 1e-9f));
      wanted = fminf(wanted, fmaxf(0, headroom));
      if (!speech) wanted = fminf(wanted, fmaxf(0, s->gainDb));
    }
  }
  if (wanted == 0 && s->gainDb == 0) return;
  const float before = s->gainDb;
  const float up = s->voiced < 20 || wanted - before > 4 ? 1.5f : 0.12f;
  s->gainDb += fminf(up, fmaxf(-1.5f, wanted - before));
  // Interpolate over the current block to avoid gain steps at the boundaries.
  const float from = powf(10, before * 0.05f);
  const float step = (powf(10, s->gainDb * 0.05f) - from) / n;
  for (int i = 0; i < n; i++) samples[i] *= from + step * (i + 1);
}
