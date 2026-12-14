// Original iOS mono loop versus the shared Rust mixer.
#include "../mic_chain_rs.h"
#include "signal.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>
#include <time.h>

static float ring[48000];
static double reference(const float *pcm, uint64_t written, double read, float *x, int n, int rate) {
  const double step = 48000.0 / rate;
  for (int i = 0; i < n; i++) {
    const uint64_t at = (uint64_t)read;
    if (at + 1 >= written) break;
    const float f = (float)(read - at);
    const float a = pcm[at % 48000], b = pcm[(at + 1) % 48000];
    const float v = x[i] + (a + (b - a) * f) * 0.6f;
    x[i] = fmaxf(-32768.0f, fminf(32767.0f, v));
    read += step;
  }
  return read;
}

static double bench(double (*fn)(const float *, uint64_t, double, float *, int, int)) {
  float block[480] = {0};
  double read = 0;
  clock_t start = clock();
  for (int i = 0; i < 6000; ++i) {
    read = fn(ring, (uint64_t)(i + 2) * 480, read, block, 480, 48000);
  }
  assert(read == 6000 * 480 && block[0] != 0);
  return 1000. * (clock() - start) / CLOCKS_PER_SEC;
}

int main(void) {
  for (int i = 0; i < 48000; ++i) ring[i] = test_noise() * 32768;
  float x[960], y[960];
  int rates[] = {48000, 44100, 16000, 32000, 8000, 96000, 48000};
  int total = 0;
  for (int j = 0; j < 7; ++j) {
    int rate = rates[j], frames = rate / 100;
    for (int i = 0; i < 600; i++) {
      double read = 47990 + i * 480 + (i % 2 ? 0.3125 : 0.0);
      if (i > 300) read += (uint64_t)1 << 32;
      uint64_t written = (uint64_t)read + (i % 5 == 0 ? 13 : 2400);
      for (int k = 0; k < frames; k++) x[k] = y[k] = test_noise() * 32768;
      double next = reference(ring, written, read, x, frames, rate);
      double got = screen_audio_mono_rs(ring, written, read, y, frames, rate);
      assert(next == got && !memcmp(x, y, frames * sizeof(float)));
      total += frames;
    }
  }
  double before = bench(reference), after = bench(screen_audio_mono_rs);
  printf("Screen sound: %d exact samples, %.2f -> %.2f ms per minute\n", total, before, after);
}
