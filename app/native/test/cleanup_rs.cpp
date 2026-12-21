// Run the fallback and Rust pipelines side by side with the same RNNoise.
// Also exercise the iPhone's separate call mode and touch attenuation.
#include "mic_cleanup.h"
#include "mic_cleanup_rs.h"
#include <cassert>
#include <cstdio>

int main() {
  MicCleanup fallback;
  MicCleanupRs* rust = mic_cleanup_new(0);
  float a[960], b[960];
  int heard = 0;
  for (int n : {80, 160, 320, 441, 480, 960}) {
    for (int block = 0; block < 240; ++block) {
      int strength = block < 80 ? 1 : block < 160 ? 2 : 3;
      bool reset = block == 0 || block == 195;
      if (reset) fallback.Reset();
      fallback.Set(strength, 1, "");
      for (int i = 0; i < n; ++i) {
        float t = (block * n + i) / (100.f * n);
        float y = block % 80 < 40 ? 8000 * std::sin(1900 * t) : 0;
        a[i] = b[i] = block % 20 == 5 && i == 17 ? 31000 : y;
      }
      const bool chime = block < 4;
      assert(fallback.Process(a, n, chime));
      mic_cleanup_process(rust, b, n, strength, reset, 0, nullptr, 0, 0, 0, chime);
      for (int i = 0; i < n; ++i) {
        if (a[i] != b[i]) {
          std::fprintf(stderr, "%d Hz block %d sample %d: %g != %g\n", n * 100, block, i, a[i], b[i]);
          return 1;
        }
        heard += a[i] != 0;
      }
    }
  }
  assert(heard > 0);

  // Turning off suppression should immediately leave an ongoing capture
  // alone. A route change, on the other hand, should arm a fresh guard.
  MicStartup startup{};
  fallback.Set(0, 1, "");
  std::fill_n(a, 480, 321.f);
  assert(!fallback.Process(a, 480));
  assert(!mic_cleanup_startup(&startup, rust, a, 480, 0, 0));
  for (int i = 0; i < 480; ++i) assert(a[i] == 321.f);
  for (int n : {80, 160, 441, 480, 960}) {
    int passed = 0;
    for (int block = 0; block < 270; ++block) {
      // Reset mid-chime as if a headset connected. No old audio should leak.
      const bool restart = block == 0 || block == 20;
      const bool chime = block < 30;
      if (restart) fallback.Reset();
      for (int i = 0; i < n; ++i) {
        // A speaker cue, a short pause and a vowel with two moving formants.
        const double t = ((block - 20) * n + i) / (n * 100.0);
        const double p = 6.28318530718 * (178 * t + 1.12 * std::sin(15 * t));
        double vowel = 0;
        for (int k = 1; k <= 15; ++k) {
          const double low = (k - 4 - std::sin(23 * t)) / 1.2;
          const double high = (k - 9 - 2 * std::sin(26 * t)) / 1.2;
          vowel += std::sin(k * p) * (1.0 / k + 1.2 * std::exp(-low * low) + 0.4 * std::exp(-high * high));
        }
        a[i] = b[i] = chime ? static_cast<float>(5000 * std::sin(2100 * t))
            : block < 40 ? 0.f
            : block < 105 ? static_cast<float>(3000 * (1 + 0.9 * std::sin(27 * t)) * vowel) : 50.f;
      }
      const bool guarded = fallback.Process(a, n, chime);
      assert(guarded == (mic_cleanup_startup(&startup, rust, b, n, restart, chime) != 0));
      assert(guarded == (block < 224));
      for (int i = 0; i < n; ++i) {
        assert(a[i] == b[i]);
        if (chime) assert(a[i] == 0);
        if (!guarded) assert(a[i] == 50.f);
        if (block >= 40 && block < 105 && std::abs(a[i]) > 50) ++passed;
      }
    }
    assert(passed > n);
  }
  mic_cleanup_free(rust);

  rust = mic_cleanup_new(1);
  MicDeclick clicks;
  mic_declick_init(&clicks, 48000);
  MicDenoise noise;
  mic_denoise_init(&noise);
  mic_denoise_set(&noise, 1);
  int voice = 0;
  float gain = 1;
  int drained = 0, asleep = 0;
  for (int block = 0; block < 610; ++block) {
    // An established call stays open across a two-second software mute.
    // Compare with the ungated reference on the very first block back.
    const bool muted = block >= 340 && block < 540;
    if (mic_cleanup_paused(&drained, muted, block == 0)) {
      assert(muted);
      ++asleep;
      continue;
    }
    bool touch = block >= 240 && block < 310;
    for (int i = 0; i < 480; ++i) {
      a[i] = b[i] = muted ? 0 : (block % 25 == 0 && i == 40 ? 30000 : 100 * std::sin(i * 0.1));
    }
    mic_declick_process(&clicks, a, 480, voice > 0, touch);
    mic_denoise_process(&noise, a, 480);
    voice = noise.vad > 0.5f ? 20 : std::max(0, voice - 1);
    float target = touch && !voice ? 0.05f : 1;
    for (int i = 0; i < 480; ++i) {
      gain += (target - gain) * (1 - std::exp(-1 / ((target < gain ? 0.003f : 0.06f) * 48000)));
      a[i] *= gain;
    }
    if (std::abs(gain - 1) < 0.001f) gain = 1;
    mic_cleanup_process(rust, b, 480, 3, block == 0, 0, nullptr, 0, 1, touch, block < 25);
    // During startup the detector keeps the quiet tone and clicks out.
    // Once it hands off, check every sample against the touch attenuator.
    if (block < 200) {
      for (int i = 0; i < 480; ++i) assert(b[i] == 0);
    }
    if (block < 205) continue;
    for (int i = 0; i < 480; ++i) assert(a[i] == b[i]);
  }
  assert(asleep == 200 - 36 && drained == 0);
  for (int i = 0; i < 100; ++i) mic_cleanup_paused(&drained, 1, 0);
  assert(!mic_cleanup_paused(&drained, 1, 1) && drained == 1);
  assert(clicks.clicks > 0);
  mic_denoise_free(&noise);
  mic_cleanup_free(rust);
  // Holding back volume chimes must preserve stereo separation and
  // discard stale audio when re-enabled or switching routes.
  auto* fixes = phone_fixes_new();
  for (int n : {160, 441, 480, 960}) {
    for (int k = 0; k < 15; ++k) {
      std::fill_n(a, n, 100.f);
      std::fill_n(b, n, -75.f);
      if (k == 7) phone_fixes_process(fixes, nullptr, nullptr, 0, 0, 0, 0, 0);
      phone_fixes_process(fixes, a, b, n, k == 13, 0, 1, 0);
      const bool delayed = k < 5 || (k >= 7 && k < 12) || k >= 13;
      for (int i = 0; i < n; ++i) {
        assert(a[i] == (delayed ? 0.f : 100.f));
        assert(b[i] == (delayed ? 0.f : -75.f));
      }
    }
  }
  phone_fixes_free(fixes);
  std::puts("Rust cleanup matches the fallback and iPhone call mode");
}
