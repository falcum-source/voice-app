// Low cut and voice-band energy for the microphone gate. Each instance holds
// one channel's history, with the layout of Biquad in dfn/src/mic_chain.rs.
#pragma once
#include <math.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
  float b0, b1, b2, a1, a2;
  float x1, x2, y1, y2;
} MicFilter;

static inline MicFilter mic_filter_make(int high_pass, double hz, double rate) {
  const double w = 2 * 3.14159265358979323846 * hz / rate;
  const double cw = cos(w), alpha = sin(w) / (2 * 0.70710678118654752440);
  const double a0 = 1 + alpha;
  MicFilter f;
  f.b0 = (float)((high_pass ? 1 + cw : 1 - cw) / 2 / a0);
  f.b1 = (float)((high_pass ? -(1 + cw) : 1 - cw) / a0);
  f.b2 = f.b0;
  f.a1 = (float)(-2 * cw / a0);
  f.a2 = (float)((1 - alpha) / a0);
  f.x1 = f.x2 = f.y1 = f.y2 = 0;
  return f;
}

static inline float mic_filter_run(MicFilter *f, float x) {
  const float y = f->b0 * x + f->b1 * f->x1 + f->b2 * f->x2 - f->a1 * f->y1 - f->a2 * f->y2;
  f->x2 = f->x1;
  f->x1 = x;
  f->y2 = f->y1;
  // Let a decaying filter reach zero before it enters the subnormal range.
  f->y1 = fabsf(y) < 1e-18f ? 0 : y;
  return f->y1;
}

#if defined(DESTINOVA_DFN) || defined(DESTINOVA_RUST_CHAIN)
void mic_cut_rs(MicFilter *cut, float *x, size_t n);
double mic_band_rs(MicFilter *low, MicFilter *high, const float *x, size_t n, double *all);
#define mic_filter_cut mic_cut_rs
#define mic_filter_band mic_band_rs
#else
static inline void mic_filter_cut(MicFilter *cut, float *x, size_t n) {
  for (size_t i = 0; i < n; i++) x[i] = mic_filter_run(cut, x[i]);
}

static inline double mic_filter_band(MicFilter *low, MicFilter *high, const float *x, size_t n, double *all) {
  double total = 0, voice = 0;
  for (size_t i = 0; i < n; i++) {
    const float v = mic_filter_run(high, mic_filter_run(low, x[i]));
    total += (double)x[i] * x[i];
    voice += (double)v * v;
  }
  if (all) *all = total;
  return voice;
}
#endif

#ifdef __cplusplus
}
#endif
