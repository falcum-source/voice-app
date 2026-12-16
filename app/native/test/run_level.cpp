#include "../mic_level.h"

#include <algorithm>
#include <cassert>
#include <cstdio>
#include <ctime>
#include <random>

using namespace std::chrono_literals;

static bool Reference(const float* x, size_t n) {
  double sum = 0;
  for (size_t i = 0; i < n; ++i) sum += static_cast<double>(x[i]) * x[i];
  return std::sqrt(sum / n) / 32768.0 >= 0.012f;
}

int main() {
  MicLevel level;
  const auto start = MicLevel::Clock::time_point{};
  const float loud[] = {1000}, quiet[] = {0};
  assert(level.Read(start).ForDart() == -2);
  level.Listen(loud, 1, start);
  assert(level.Read(start).ForDart() == -1);
  level.Listen(quiet, 1, start + 10ms);
  level.Listen(loud, 1, start + 20ms);
  assert(level.Read(start + 20ms).ForDart() == -1);
  level.Listen(loud, 1, start + 30ms);
  assert(level.Read(start + 30ms).ForDart() == 0);
  level.Listen(quiet, 1, start + 40ms);
  assert(level.Read(start + 340ms).ForDart() == 310);
  assert(level.Read(start + 341ms).ForDart() == -2);
  level.Listen(loud, 1, start + 350ms);
  level.Reset();
  assert(level.Read(start + 350ms).ForDart() == -2);
  level.Listen(loud, 1, start + 360ms);
  assert(level.Read(start + 360ms).ForDart() == -1);

  std::mt19937 random(31);
  float x[960];
  for (int b = 0; b < 100000; ++b) {
    const size_t n = 1 + random() % 960;
    const float amplitude = b % 2 ? 0.012f * 32768 : static_cast<float>(random() % 2000);
    for (size_t i = 0; i < n; ++i) {
      x[i] = b % 2 ? amplitude : (static_cast<int>(random() % 2001) - 1000) * amplitude / 1000;
    }
    if (b % 2) x[0] = std::nextafter(x[0], b % 3 ? 0.f : 1000.f);
    MicLevel probe;
    probe.Listen(loud, 1, start);
    probe.Listen(x, n, start + 10ms);
    assert(probe.Read(start + 10ms).ForDart() == (Reference(x, n) ? 0 : -1));
  }

  std::fill_n(x, 480, 0.f);
  const auto begin = std::clock();
  int detected = 0;
  for (int i = 0; i < 600000; ++i) {
    x[i % 480] = static_cast<float>(i % 1000);
    const auto now = start + i * 10ms;
    level.Listen(x, 480, now);
    detected += level.Read(now).ForDart() == 0;
  }
  std::printf("Mic level: 100000 blocks match, %d active, %.3f ms CPU/min\n", detected,
              10.0 * (std::clock() - begin) / CLOCKS_PER_SEC);
}
