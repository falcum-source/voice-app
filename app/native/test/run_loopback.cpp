// Exercise the Windows mixer without WASAPI. Keep the former 500 ms queue
// as an independent reference for exact comparisons and timing.
#include "../../../native/flutter_webrtc/loopback_buffer.h"
#include <array>
#include <cassert>
#include <cstdio>
#include <ctime>
#include <random>
#include <vector>

using namespace flutter_webrtc_plugin;
using Mix = std::array<int32_t, 960>;
using Output = std::array<int16_t, 960>;

struct Original {
  std::vector<int16_t> ring = std::vector<int16_t>(48000);
  size_t write = 0, read = 0, avail = 0;
  bool prebuffering = true;

  void Write(const int16_t* in, size_t frames) {
    const size_t capacity = ring.size() / 2;
    for (size_t f = 0; f < frames; ++f) {
      if (avail >= capacity) {
        read = (read + 1) % capacity;
        --avail;
      }
      for (int c = 0; c < 2; ++c) ring[write * 2 + c] = in ? in[f * 2 + c] : 0;
      write = (write + 1) % capacity;
      ++avail;
    }
  }

  void Mix(int32_t* mix, size_t frames, size_t target, size_t maximum) {
    const size_t capacity = ring.size() / 2;
    if (avail > maximum) {
      read = (read + avail - maximum) % capacity;
      avail = maximum;
    }
    if (prebuffering && avail < target) return;
    prebuffering = false;
    const size_t take = std::min(frames, avail);
    for (size_t f = 0; f < take; ++f) {
      for (int c = 0; c < 2; ++c) mix[f * 2 + c] += ring[read * 2 + c];
      read = (read + 1) % capacity;
    }
    avail -= take;
    if (!avail) prebuffering = true;
  }
};

template <class Queue>
double bench(const int16_t* input) {
  Queue q;
  int64_t sum = 0;
  auto start = std::clock();
  for (int i = 0; i < 6000; ++i) {
    Mix mix{};
    q.Write(input + (i % 41) * 2, 480);
    q.Mix(mix.data(), 480, 3840, 5760);
    for (auto v : mix) sum += v;
  }
  assert(sum != 0);
  return 1000. * (std::clock() - start) / CLOCKS_PER_SEC;
}

int main() {
  std::mt19937 rnd(789);
  std::vector<int16_t> pcm(60000);
  for (auto& sample : pcm) sample = static_cast<int16_t>(rnd());
  Original original[3];
  LoopbackBuffer current[3];
  for (int tick = 0; tick < 5000; ++tick) {
    Mix a{}, b{};
    for (int i = 0; i < 3; ++i) {
      size_t n = tick % 101 == 0 ? 29000 : rnd() % 1100;
      if ((tick + i * 7) % 80 < 20) n = 0;
      const int16_t* input = rnd() % 5 == 0 ? nullptr : pcm.data() + rnd() % 900;
      original[i].Write(input, n);
      current[i].Write(input, n);
      original[i].Mix(a.data(), 480, 3840, 5760);
      current[i].Mix(b.data(), 480, 3840, 5760);
    }
    assert(a == b);
    Output out{};
    loopback_finish(b.data(), out.data(), out.size());
    for (size_t i = 0; i < out.size(); ++i) assert(out[i] == std::clamp(a[i], -32768, 32767));
  }
  auto before = bench<Original>(pcm.data()), after = bench<LoopbackBuffer>(pcm.data());
  std::printf("Loopback: 4800000 exact samples, %.2f -> %.2f ms per minute per source\n", before, after);
}
