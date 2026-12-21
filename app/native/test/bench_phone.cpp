// Linux host comparison for the cleanup and automatic level stages only.
// See optimizations/15-mobile-calls.md for the two RNNoise configurations.
#include "../mic_cleanup_rs.h"
#include "../mic_auto_level.h"
#include <cassert>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <ctime>
#include <vector>

static double cpuMs() {
  timespec t;
  clock_gettime(CLOCK_THREAD_CPUTIME_ID, &t);
  return t.tv_sec * 1000.0 + t.tv_nsec / 1e6;
}

static void measure(const std::vector<int16_t>& words, double rms, int n, bool ios, bool call) {
#ifdef DISABLE_DEBUG_FLOAT
  const int engine = 1; // Speed
#else
  const int engine = ios ? 2 : 0; // Standard on iOS, Lighter on ARM64 Android
#endif
  const bool standard = engine == 2;
  Dfn* model = engine == 1 ? nullptr : dfn_create(standard ? DFN_LOW_LATENCY : DFN_STANDARD,
                                                  mic_denoise_attenuation(2, standard && !call));
  assert(engine == 1 || model);
  MicCleanupRs* mic = mic_cleanup_new(ios);
  assert(mic);
  MicAutoLevelSettings settings{1, -20, ios ? 15.f : 12.f, -55, 1};
  MicAutoLevel level{};
  uint32_t seed = 1;
  double ms = 0, total = 0;
  int active = 0;
  for (int db : {-40, -30}) {
    const double scale = 32768 * std::pow(10., db / 20.) / rms;
    int heard = 0;
    for (int b = 0; b < 640; ++b) {
      // Start with 250 ms of hiss. Leave the last second for the filter
      // to release. Use identical input in both binaries at each rate.
      float x[480];
      for (int i = 0; i < n; ++i) {
        const int j = ((b - 25) * n + i) * 480 / n;
        const float v = j >= 0 && j < int(words.size()) ? words[j] * scale : 0;
        seed = 1664525u * seed + 1013904223u;
        x[i] = v + 57.f * (float(seed >> 8) / 8388608 - 1);
      }
      const double before = cpuMs();
      const float speech = mic_cleanup_process(mic, x, n, 2, b == 0 && db == -40, 0,
                                                model, standard, call, 0, b < 10);
      mic_auto_level_process(&level, &settings, speech, x, n);
      const double elapsed = cpuMs() - before;
      total += elapsed;
      // A loaded host can trigger the real-time overload guard. Count
      // exactly how many blocks used the requested engine.
      if (!mic_cleanup_limited(mic)) {
        ms += elapsed;
        ++active;
      }
      double energy = 0;
      for (int i = 0; i < n; ++i) {
        assert(std::isfinite(x[i]));
        if (b < 10) assert(x[i] == 0);
        energy += double(x[i]) * x[i];
      }
      if (b >= 25 && b < 525 && energy > 32768. * 32768. * 1e-6 * n) ++heard;
    }
    assert(heard > 0);
  }
  assert(active > 0);
  std::printf("%s %d Hz %s  %.5f ms per 10 ms block overall, %.5f ms on %d/1280 before fallback\n",
              call ? "iOS call" : ios ? "iOS game" : "Android", n * 100,
              standard ? "Standard" : engine == 1 ? "Speed" : "Lighter", total / 1280, ms / active, active);
  mic_cleanup_free(mic);
  dfn_free(model);
}

int main(int argc, char** argv) {
  if (argc != 2) return 2;
  FILE* f = std::fopen(argv[1], "rb");
  if (!f) return 1;
  std::vector<int16_t> words(5 * 48000);
  words.resize(std::fread(words.data(), sizeof(int16_t), words.size(), f));
  std::fclose(f);
  if (words.size() < 48000) return 1;
  double energy = 0;
  for (int16_t sample : words) energy += double(sample) * sample;
  if (!energy) return 1;
  const double rms = std::sqrt(energy / words.size());
  measure(words, rms, 480, true, true);
  measure(words, rms, 480, false, false);
  measure(words, rms, 480, true, false);
  measure(words, rms, 160, true, true);
  measure(words, rms, 80, true, true);
}
