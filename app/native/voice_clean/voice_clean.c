/* See voice_clean.h. The gate is the same as the browser version's (web/noise/gate-worklet.js):
 * - it looks a few milliseconds ahead (the sound is delayed by DELAY blocks), so words aren't cut at the start;
 * - it only opens on sound that lasts (`need` blocks in a row above `open`), so a key press or a click doesn't open it;
 * - it fades in and out instead of switching, so opening and closing don't click;
 * - for the first seconds it asks for louder sound: RNNoise needs a moment to learn your noise. */
#include "voice_clean.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>

#include "rnnoise.h"

#define RN_FRAME 480 /* RNNoise works on 10 ms at 48 kHz */
#define PASSES 2
#define DELAY 4                 /* blocks of look-ahead */
#define MAX_BLOCK 240           /* samples in a block: 2.5 ms, up to 96 kHz */
#define RING (MAX_BLOCK * DELAY) /* the delay line */
#define WARM_SECONDS 3
#define WARM_DB (-32.0f)

typedef struct {
  float open_db, close_db;
  int hold_ms, min_blocks;
} GateLevels;

/* For strengths 1 to 3, in dB of the cleaned-up sound (as in web/noise/noise.js). */
static const GateLevels kGates[4] = {
    {-48, -58, 400, 3}, {-48, -58, 400, 3}, {-42, -52, 350, 4}, {-37, -48, 300, 4}};

struct VoiceClean {
  /* Wanted settings (changed from another thread; read once per 10 ms). */
  volatile int want_strength;
  volatile float want_volume;

  int strength;
  int rate;
  float volume; /* smoothed towards want_volume */
  DenoiseState *rnnoise[PASSES];
  float frame[RN_FRAME];

  /* Gate. */
  int block;     /* samples per block */
  int in_block;  /* samples counted in the block so far */
  double sum;    /* their energy */
  int above, hold, hold_blocks, need, is_open;
  float open_level, close_level, gain, attack, release;
  long warm_left; /* samples of warm-up left */
  float ring[RING];
  int ring_pos;
};

static float level_of(float db) { return powf(10.0f, db / 20.0f); }

static void configure_gate(VoiceClean *vc) {
  const GateLevels *g = &kGates[vc->strength < 1 ? 2 : vc->strength > 3 ? 3 : vc->strength];
  vc->open_level = level_of(g->open_db);
  vc->close_level = level_of(g->close_db);
  vc->need = g->min_blocks < 1 ? 1 : g->min_blocks > DELAY ? DELAY : g->min_blocks;
  vc->hold_blocks = (int)((g->hold_ms / 1000.0f) * vc->rate / vc->block + 0.5f);
}

VoiceClean *voice_clean_create(void) {
  VoiceClean *vc = (VoiceClean *)calloc(1, sizeof(VoiceClean));
  if (!vc) return NULL;
  for (int i = 0; i < PASSES; i++) vc->rnnoise[i] = rnnoise_create(NULL);
  vc->want_strength = 2;
  vc->want_volume = 1;
  vc->volume = 1;
  voice_clean_reset(vc, 48000);
  return vc;
}

void voice_clean_destroy(VoiceClean *vc) {
  if (!vc) return;
  for (int i = 0; i < PASSES; i++)
    if (vc->rnnoise[i]) rnnoise_destroy(vc->rnnoise[i]);
  free(vc);
}

void voice_clean_set(VoiceClean *vc, int strength, float volume) {
  if (!vc) return;
  vc->want_strength = strength < 0 ? 0 : strength > 3 ? 3 : strength;
  vc->want_volume = volume < 0 ? 0 : volume > 2 ? 2 : volume;
}

void voice_clean_reset(VoiceClean *vc, int sample_rate) {
  if (!vc) return;
  if (sample_rate < 8000) sample_rate = 48000;
  vc->rate = sample_rate;
  vc->strength = vc->want_strength;
  for (int i = 0; i < PASSES; i++)
    if (vc->rnnoise[i]) rnnoise_init(vc->rnnoise[i], NULL);
  vc->block = sample_rate / 400;
  if (vc->block > MAX_BLOCK) vc->block = MAX_BLOCK;
  if (vc->block < 1) vc->block = 1;
  vc->in_block = 0;
  vc->sum = 0;
  vc->above = 0;
  vc->hold = 0;
  vc->is_open = 0;
  vc->gain = 0;
  vc->attack = 1.0f - expf(-1.0f / (0.003f * sample_rate));
  vc->release = 1.0f - expf(-1.0f / (0.08f * sample_rate));
  vc->warm_left = (long)WARM_SECONDS * sample_rate;
  memset(vc->ring, 0, sizeof(vc->ring));
  vc->ring_pos = 0;
  configure_gate(vc);
}

/* Decides once a block whether the gate is open, from the block's loudness (0-1 scale). */
static void gate_block(VoiceClean *vc, float rms) {
  const int warm = vc->warm_left > 0;
  const float warm_open = level_of(WARM_DB);
  const float open_at = warm && warm_open > vc->open_level ? warm_open : vc->open_level;
  const float close_at = warm && warm_open / 2 > vc->close_level ? warm_open / 2 : vc->close_level;
  vc->above = rms > open_at ? vc->above + 1 : 0;
  if (!vc->is_open) {
    if (vc->above >= vc->need) {
      vc->is_open = 1;
      vc->hold = vc->hold_blocks;
    }
  } else if (rms > close_at) {
    vc->hold = vc->hold_blocks;
  } else if (--vc->hold <= 0) {
    vc->is_open = 0;
  }
}

static void gate(VoiceClean *vc, float *s, int n) {
  const int delay = vc->block * DELAY;
  for (int i = 0; i < n; i++) {
    const float x = s[i] / 32768.0f;
    vc->sum += (double)x * x;
    if (++vc->in_block >= vc->block) {
      gate_block(vc, (float)sqrt(vc->sum / vc->in_block));
      vc->sum = 0;
      vc->in_block = 0;
    }
    /* Into the delay line, and out comes the sample from `delay` samples ago. */
    const float late = vc->ring[vc->ring_pos];
    vc->ring[vc->ring_pos] = s[i];
    if (++vc->ring_pos >= delay) vc->ring_pos = 0;
    const float target = vc->is_open ? 1.0f : 0.0f;
    vc->gain += (target - vc->gain) * (target > vc->gain ? vc->attack : vc->release);
    s[i] = late * vc->gain;
  }
  if (vc->warm_left > 0) vc->warm_left -= n;
}

void voice_clean_process(VoiceClean *vc, float *samples, int frames, int sample_rate) {
  if (!vc || !samples || frames <= 0) return;
  if (sample_rate != vc->rate) voice_clean_reset(vc, sample_rate);

  const int strength = vc->want_strength;
  if (strength != vc->strength) {
    const int passes_before = vc->strength >= 2 ? 2 : vc->strength;
    const int passes_now = strength >= 2 ? 2 : strength;
    /* A pass that starts again starts fresh, rather than from where it stopped. */
    for (int i = passes_before; i < passes_now; i++)
      if (vc->rnnoise[i]) rnnoise_init(vc->rnnoise[i], NULL);
    if (vc->strength == 0) vc->warm_left = (long)WARM_SECONDS * vc->rate;
    vc->strength = strength;
    configure_gate(vc);
  }

  /* Input volume, eased so a change doesn't click. */
  const float want = vc->want_volume;
  const float ease = 1.0f - expf(-1.0f / (0.02f * vc->rate));
  for (int i = 0; i < frames; i++) {
    vc->volume += (want - vc->volume) * ease;
    float x = samples[i] * vc->volume;
    samples[i] = x > 32767.0f ? 32767.0f : x < -32768.0f ? -32768.0f : x;
  }
  if (strength == 0) return;

  /* RNNoise, once for light and twice for normal and strong (the second pass takes out most of what the first one
   * leaves). Only at 48 kHz, in whole 10 ms frames, which is what the voice engine hands over. */
  const int passes = strength >= 2 ? 2 : 1;
  if (sample_rate == 48000 && frames % RN_FRAME == 0) {
    for (int at = 0; at < frames; at += RN_FRAME) {
      for (int p = 0; p < passes; p++) {
        if (!vc->rnnoise[p]) continue;
        rnnoise_process_frame(vc->rnnoise[p], vc->frame, samples + at);
        memcpy(samples + at, vc->frame, sizeof(vc->frame));
      }
    }
  }
  gate(vc, samples, frames);
}
