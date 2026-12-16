// With suppression off, protect only a newly opened capture device. Let
// speech through while the voice engine learns the room from real audio.
#pragma once

enum { MIC_GATE_START_BLOCKS = 200 };

typedef struct {
  int size, blocks, fade;
} MicStartup;

// Settings changes alone never start the guard. Use audio blocks instead
// of a wall clock so a slow permission prompt can't use up the protection.
static inline int mic_startup_begin(MicStartup *s, int n, int reset) {
  if (!reset && !s->blocks) return 0;
  if (reset || n != s->size) {
    s->size = n;
    s->blocks = s->fade = 0;
  }
  return 1;
}

// Prefer a pause between words for the 40 ms transition to unfiltered
// capture. A continuous speaker can defer the transition by at most 1 s.
static inline void mic_startup_blend(MicStartup *s, float *x, const float *clean, int inWord, int blocked) {
  if (s->blocks <= MIC_GATE_START_BLOCKS + 100) ++s->blocks;
  if (blocked || s->blocks <= MIC_GATE_START_BLOCKS ||
      (!s->fade && inWord && s->blocks <= MIC_GATE_START_BLOCKS + 100)) {
    for (int i = 0; i < s->size; ++i) x[i] = clean[i];
    return;
  }
  const float step = 0.25f / s->size;
  for (int i = 0; i < s->size; ++i) {
    const float raw = s->fade * 0.25f + (i + 1) * step;
    x[i] = clean[i] + raw * (x[i] - clean[i]);
  }
  if (++s->fade == 4) s->blocks = 0;
}
