// Windows startup suppression, after RNNoise. The caller keeps the wall
// clock, gate decisions and filter history across ten-millisecond blocks.
#pragma once

#include <algorithm>
#include <cstddef>

#ifdef DESTINOVA_DFN
extern "C" bool mic_settle_band_rs(const float*, size_t, float*, float*, float, float, double);
extern "C" float mic_settle_fade_rs(float*, const float*, size_t, float, float, float, float);
#define mic_settle_band mic_settle_band_rs
#define mic_settle_fade mic_settle_fade_rs
#else
static inline bool mic_settle_band(const float* x, size_t n, float* low, float* high, float kl, float kh,
                                   double threshold) {
  double all = 0, voice = 0;
  for (size_t i = 0; i < n; i++) {
    *high += kh * (x[i] - *high);
    *low += kl * (*high - *low);
    const float v = *high - *low;
    all += static_cast<double>(x[i]) * x[i];
    voice += static_cast<double>(v) * v;
  }
  return all > 0 && voice / all > threshold;
}

static inline float mic_settle_fade(float* x, const float* raw, size_t n, float gate, float gate_step,
                                    float from, float step) {
  for (size_t i = 0; i < n; i++) {
    gate += gate_step;
    if (raw) {
      const float own = std::min(1.0f, from + step * i);
      x[i] = x[i] * gate * (1.0f - own) + raw[i] * own;
    } else {
      x[i] *= gate;
    }
  }
  return gate;
}
#endif
