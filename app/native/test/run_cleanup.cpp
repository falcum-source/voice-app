// Runs the Windows and Android apps' microphone clean-up (native/mic_cleanup.h) at every strength and noise removal,
// at 48 and 16 kHz, with DeepFilterNet set up as the apps do it (on its own thread, taken by the audio thread when it's
// ready). On a recording of someone talking (raw 16-bit mono at 48 kHz, the first argument) with hiss added, or without
// one on the test signal (signal.h, whose tones the noise removal doesn't take for a voice: only the hiss is checked).
// Also checks the first two seconds with the built-in fallback and after reopening a mic mid-word.
// Prints the level of the hiss in the pauses and of the talking, before and after. Exits 1 if anything comes out as
// NaN or louder than it went in, or (with a recording) the talking loses more than 6 dB or the pauses don't get
// 20 dB quieter. From app/native, after DeepFilterNet is built (native/dfn: cargo build --release, once build-ios.sh or
// build-apps.sh has fetched vendor/):
//   cc -O2 -c rnnoise2_all.c -o /tmp/rnnoise2.o
//   c++ -std=c++17 -O2 -DDESTINOVA_DFN -I. test/run_cleanup.cpp /tmp/rnnoise2.o dfn/target/release/libdestinova_dfn.a
//     -lpthread -ldl -lm -o /tmp/run_cleanup
//   /tmp/run_cleanup talking.raw
// (without DeepFilterNet: leave out -DDESTINOVA_DFN and the library.)
#include <chrono>
#include <cstdio>
#include <thread>
#include <vector>

#define DESTINOVA_TEST_MODEL_LOAD
#include "mic_cleanup.h"
#include "mic_gate.h"
#include "test/signal.h"

static double Db(double energy) { return 10 * std::log10(energy / 32768 / 32768 + 1e-20); }

// Some headset microphones resume from digital silence with a low fan
// and its harmonics. RNNoise can score this as continuous speech.
static bool FanAfterMute(int rate) {
  const int block = rate / 100;
  MicCleanup mic;
  mic.Set(2, 1, "");
  float x[480] = {};
  for (int b = 0; b < 65; b++) mic.Process(x, block);

  test_seed = 1;
  float room = 0;
  for (int b = 0; b < 250; b++) {
    for (int i = 0; i < block; i++) {
      const double t = (b * block + i) / static_cast<double>(rate);
      const double w = 6.28318530718 * (0.67 + 125 * t);
      room += 0.1f * (test_noise() - room);
      const float fan = static_cast<float>(std::sin(w) + 0.52 * std::sin(2 * w) +
                                           0.08 * std::sin(3 * w) + 0.19 * std::sin(4 * w));
      x[i] = 32768 * (0.005f * test_noise() + (b < 11 ? 0 : 0.14f * (fan + 0.15f * room)));
    }
    mic.Process(x, block, b < 11);
    for (int i = 0; i < block; i++) {
      if (x[i] != 0) {
        std::fprintf(stderr, "%d Hz fan escaped at %d ms\n", rate, b * 10);
        return false;
      }
    }
  }
  return true;
}

static bool QuietStart(MicCleanup& mic, int rate, int strength, bool chime) {
  const int block = rate / 100;
  float x[480];
  mic.Reset();
  test_seed = 1;
  for (int b = 0; b < 200; b++) {
    for (int i = 0; i < block; i++) {
      const float t = (b * block + i) / static_cast<float>(rate);
      float sample = (0.12f * std::exp(-2 * t) + 0.005f) * test_noise();
      if (chime && b < 50) sample += 0.25f * std::sin(2 * 3.14159265f * 880 * t);
      x[i] = sample * 32768;
    }
    if (!mic.Process(x, block, chime && b < 65)) return false;
    for (int i = 0; i < block; i++) {
      if (x[i] != 0) {
        std::fprintf(stderr, "%d Hz strength %d: %s escaped at %d ms\n", rate, strength,
                     chime ? "join sound or hiss" : "hiss", b * 10);
        return false;
      }
    }
  }
  if (!strength) {
    // Let the voice engine take over in a pause. The transition should be
    // continuous, and turning suppression off must leave the later audio alone.
    float last = 0;
    for (int b = 0; b < 5; b++) {
      std::fill_n(x, block, 100.0f);
      if (mic.Process(x, block) != (b < 4)) return false;
      for (int i = 0; i < block; i++) {
        if (x[i] < last || x[i] > last + 1 || x[i] > 100) return false;
        last = x[i];
      }
    }
    if (last != 100 || mic.Running() != 0) return false;
  }
  return true;
}

static std::vector<float> ReadRaw(const char* path) {
  std::vector<float> x;
  FILE* f = std::fopen(path, "rb");
  if (f == nullptr) return x;
  short s;
  while (std::fread(&s, 2, 1, f) == 1) x.push_back(s);
  std::fclose(f);
  return x;
}

// Changing from Normal to Light while speaking uses the same RNNoise pass.
// It must keep its buffered samples and not cut 20 ms out of the word.
static bool LiveStrength(const std::vector<float>& speech) {
  MicCleanup fixed, changing;
  fixed.Set(2, 1, "");
  changing.Set(2, 1, "");
  int following = 0;
  for (size_t i = 0; i + 480 <= speech.size(); i += 480) {
    float a[480], b[480];
    std::copy_n(speech.data() + i, 480, a);
    std::copy_n(a, 480, b);
    fixed.Process(a, 480);
    changing.Process(b, 480);
    if (following) {
      if (!std::equal(a, a + 480, b)) return false;
      if (--following == 0) return true;
    } else if (mic_gate_energy(a, 480) > 480 * 100.0 * 100.0) {
      changing.Set(1, 1, "");
      following = 5;
    }
  }
  return false;
}

int main(int argc, char** argv) {
  const char* engines[3] = {"Lighter", "Speed", "Standard"};
  std::vector<float> talk48 = argc > 1 ? ReadRaw(argv[1]) : std::vector<float>();
  if (argc > 1 && talk48.empty()) return 2;
  const bool real = !talk48.empty();
  int bad = 0;
  if (real && !LiveStrength(talk48)) {
    std::fprintf(stderr, "Changing noise suppression interrupted speech\n");
    bad = 1;
  }
  for (int rate : {8000, 12000, 16000, 24000, 32000, 44100, 48000}) {
    if (!FanAfterMute(rate)) bad = 1;
    for (int strength = 0; strength <= 3; strength++) {
      MicCleanup mic;
      mic.Set(strength, 1, "");
      for (bool chime : {false, true}) {
        if (!QuietStart(mic, rate, strength, chime)) bad = 1;
      }
    }
  }
  for (int rate : {48000, 16000}) {
    const int step = 48000 / rate, block = rate / 100;
    // The talking alone (a recording, or the test signal's tones) and what goes in: with hiss (about -52 dB).
    std::vector<float> clean, in;
    test_seed = 1;
    if (real) {
      for (size_t i = 0; i + step <= talk48.size(); i += step) {
        float sum = 0;
        for (int k = 0; k < step; k++) sum += talk48[i + k];
        clean.push_back(sum / step);
      }
      for (float v : clean) in.push_back(v + 0.005f * 32768 * test_noise());
    } else {
      for (int i = 0; i < rate * 8; i++) in.push_back(test_signal(i, static_cast<float>(rate)) * 32768);
      for (int i = 0; i < rate * 8; i++) {
        const float t = static_cast<float>(i) / rate;
        clean.push_back((t >= 1 && t < 3) || (t >= 5 && t < 7) ? 32768.0f : 0.0f);
      }
    }
    const int len = static_cast<int>(in.size()) / block * block;
    // Measure clear speech above -30 dB. A pause must be 350 ms from even a quiet syllable
    // (-38 dB), otherwise the end of a word in the clean recording gets counted as hiss.
    std::vector<int> kind(len / block, 0);
    for (int b = 0; b < len / block; b++) {
      double e = 0;
      for (int i = b * block; i < (b + 1) * block; i++) e += static_cast<double>(clean[i]) * clean[i];
      const double db = Db(e / block);
      kind[b] = db > -30 ? 1 : db < -38 ? 2 : 3;
    }
    for (int b = 0; b < len / block; b++) {
      if (kind[b] != 1 && kind[b] != 3) continue;
      for (int k = std::max(0, b - 35); k < std::min(len / block, b + 35); k++) {
        if (kind[k] == 2) kind[k] = 0;
      }
    }
    for (int b = 0; b < 100 && b < len / block; b++) kind[b] = 0;
    if (std::count(kind.begin(), kind.end(), 1) == 0 || std::count(kind.begin(), kind.end(), 2) == 0) {
      std::fprintf(stderr, "Need a recording with both speech and pauses after the first second.\n");
      return 2;
    }
    auto levels = [&](const std::vector<float>& x, int lag, double* talking, double* pauses) {
      double t = 0, p = 0;
      int tn = 0, pn = 0;
      for (int b = 0; b < len / block; b++) {
        for (int i = b * block; i < (b + 1) * block && i + lag < len; i++) {
          const double v = x[i + lag];
          if (kind[b] == 1) t += v * v, tn++;
          if (kind[b] == 2) p += v * v, pn++;
        }
      }
      *talking = Db(t / std::max(1, tn));
      *pauses = Db(p / std::max(1, pn));
    };
    double inTalk, inPause;
    levels(in, 0, &inTalk, &inPause);
    std::printf("%5d Hz input:                talking %6.1f dB, pauses %6.1f dB\n", rate, inTalk, inPause);
    for (int engine = 0; engine < 3; engine++) {
      for (int strength = 1; strength <= 3; strength++) {
        MicCleanup cleanup;
        cleanup.Set(strength, engine, "dfn/vendor/DeepFilterNet/models"); // as fetched for the build
#ifdef DESTINOVA_DFN
        // Model compilation can take longer on a busy builder. Wait for the
        // actual handoff so the entire recording exercises the chosen model.
        const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(30);
        while (engine != 1 && !cleanup.ModelReady() && std::chrono::steady_clock::now() < deadline) {
          std::this_thread::sleep_for(std::chrono::milliseconds(10));
        }
        if (engine != 1 && !cleanup.ModelReady()) {
          std::fprintf(stderr, "%s did not load at %d Hz (check model files)\n", engines[engine], rate);
          return 1;
        }
#endif
        std::vector<float> out(in.begin(), in.begin() + len);
        for (int i = 0; i + block <= len; i += block) cleanup.Process(out.data() + i, block);
#ifdef DESTINOVA_DFN
        const int expected = engine == 0 ? 2 : engine == 2 ? 3 : 1;
        if (cleanup.Running() != expected) {
          std::fprintf(stderr, "%s did not activate at %d Hz (check model files)\n", engines[engine], rate);
          bad = 1;
        }
#endif
        bool nan = false;
        for (float v : out) nan = nan || !std::isfinite(v);
        // Lined up with what went in (the clean-up holds the sound back).
        int lag = 0;
        double best = -1e300;
        for (int l = 0; l < rate / 10; l += std::max(1, rate / 8000)) {
          double dot = 0;
          for (int i = 0; i + l < len; i += 2) dot += static_cast<double>(clean[i]) * out[i + l];
          if (dot > best) best = dot, lag = l;
        }
        double talk, pause;
        levels(out, lag, &talk, &pause);
        // Stop at a loud block, then reopen without unloading the model. The previous
        // voice mustn't open the gate on the new mic's background noise.
        const auto peak = std::max_element(in.begin(), in.begin() + len,
            [](float a, float b) { return std::abs(a) < std::abs(b); });
        const int end = (static_cast<int>(peak - in.begin()) / block + 1) * block;
        const int start = std::max(0, end - rate);
        std::vector<float> word(in.begin() + start, in.begin() + end);
        for (int i = 0; i < end - start; i += block) cleanup.Process(word.data() + i, block);
        const bool ok = QuietStart(cleanup, rate, strength, false) && !nan && pause <= inPause + 0.5 &&
                        (!real || (talk > inTalk - 6 && pause < inPause - 20));
        if (!ok) bad = 1;
        std::printf("%5d Hz %-8s strength %d: talking %6.1f dB, pauses %6.1f dB, held back %4.1f ms  %s\n", rate,
                    engines[engine], strength, talk, pause, lag * 1000.0 / rate, ok ? "ok" : "FAIL");
      }
    }
  }
  return bad;
}
