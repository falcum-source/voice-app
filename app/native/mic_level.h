// Windows speaking indicator. One audio writer, lock-free reads from Dart
// and the platform channel. No microphone samples cross the Flutter bridge.
#pragma once
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstddef>
#include <cstdint>

#ifdef DESTINOVA_DFN
extern "C" int mic_loud_rs(const float* samples, size_t count);
#endif

class MicLevel {
 public:
  using Clock = std::chrono::steady_clock;
  struct Reading {
    int64_t loud_ago_ms, heard_ago_ms;
    // -1 means the mic is active but no speech yet. -2 defers to WebRTC.
    int64_t ForDart() const {
      return heard_ago_ms < 0 || heard_ago_ms > 300 ? -2 : loud_ago_ms;
    }
  };

  // Called under the same processor lock as Listen when a device changes.
  void Reset() {
    previous_loud_ = false;
    loud_ms_.store(0, std::memory_order_relaxed);
    heard_ms_.store(0, std::memory_order_release);
  }

  void Listen(const float* samples, size_t count, Clock::time_point now) {
#ifdef DESTINOVA_DFN
    const bool loud = mic_loud_rs(samples, count) != 0;
#else
    double sum = 0;
    for (size_t i = 0; i < count; ++i) sum += static_cast<double>(samples[i]) * samples[i];
    const bool loud = std::sqrt(sum / count) / 32768.0 >= 0.012f;
#endif
    // Require two consecutive loud blocks so a click doesn't light the ring.
    const int64_t ms = Milliseconds(now);
    if (loud && previous_loud_) loud_ms_.store(ms, std::memory_order_relaxed);
    previous_loud_ = loud;
    heard_ms_.store(ms, std::memory_order_release);
  }

  Reading Read(Clock::time_point now = Clock::now()) const {
    const int64_t heard = heard_ms_.load(std::memory_order_acquire);
    const int64_t loud = loud_ms_.load(std::memory_order_relaxed);
    const int64_t ms = Milliseconds(now);
    return {loud == 0 ? -1 : (ms < loud ? 0 : ms - loud), heard == 0 ? -1 : ms - heard};
  }

 private:
  static int64_t Milliseconds(Clock::time_point now) {
    return std::chrono::duration_cast<std::chrono::milliseconds>(now.time_since_epoch()).count() + 1;
  }
  std::atomic<int64_t> loud_ms_{0}, heard_ms_{0};
  bool previous_loud_ = false;
};
