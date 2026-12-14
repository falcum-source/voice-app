#include "../mic_settle.h"
#include <cassert>
#include <cmath>
#include <cstdio>
#include <random>

int main() {
  std::mt19937 rng(91);
  float x[960], raw[960], expected[960];
  float low = 0, high = 0, gate = 0;
  float ref_low = 0, ref_high = 0, ref_gate = 0;
  int samples = 0;
  for (int n : {80, 160, 220, 320, 441, 480, 960}) {
    const float kl = 1.0f - std::exp(-2.0f * 3.14159265f * 300.0f / (100 * n));
    const float kh = 1.0f - std::exp(-2.0f * 3.14159265f * 3400.0f / (100 * n));
    for (int j = 0; j < 1000; j++) {
      double all = 0, voice = 0;
      for (int i = 0; i < n; i++) {
        raw[i] = static_cast<int>(rng() & 65535) - 32768;
        const float v = j % 13 == 0 ? 0.0f : j % 7 == 0 ? raw[i] : 18000.0f * std::sin(i * 0.1f);
        x[i] = expected[i] = v;
        ref_high += kh * (v - ref_high);
        ref_low += kl * (ref_high - ref_low);
        const float band = ref_high - ref_low;
        all += static_cast<double>(v) * v;
        voice += static_cast<double>(band) * band;
      }
      const bool valid = mic_settle_band(x, n, &low, &high, kl, kh, 0.4f);
      assert(valid == (all > 0 && voice / all > 0.4f));
      assert(low == ref_low && high == ref_high);
      const float target = valid && (j % 80) < 60 ? 1.0f : 0.0f;
      const float delta = (target - ref_gate) / n * (target > ref_gate ? 1.0f : 0.2f);
      const double left = 2.5 - (j % 250) * 0.01 - 0.005;
      const float from = left >= 0.5 ? 0.0f : static_cast<float>(1.0 - left / 0.5);
      const float step = left >= 0.5 ? 0.0f : 0.02f / n;
      gate = mic_settle_fade(x, left < 0.5 ? raw : nullptr, n, gate, delta, from, step);
      for (int i = 0; i < n; i++) {
        ref_gate += delta;
        const float own = std::min(1.0f, from + step * i);
        assert(x[i] == expected[i] * ref_gate * (1.0f - own) + raw[i] * own);
      }
      assert(gate == ref_gate);
      samples += n;
    }
  }
  std::printf("Windows startup: %d matching samples\n", samples);
}
