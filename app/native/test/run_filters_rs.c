// Compare each filtered sample and each gate energy with the C fallback.
#include "../mic_filters.h"
#include "../mic_chain_rs.h"
#include "signal.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>
#include <time.h>

extern void mic_cut_rs(MicFilter *, float *, size_t);
extern double mic_band_rs(MicFilter *, MicFilter *, const float *, size_t, double *);

static double bench(int rust, int silence) {
  MicFilter cut = mic_filter_make(1, 120, 48000);
  MicFilter low = mic_filter_make(1, 200, 48000), high = mic_filter_make(0, 4000, 48000);
  float x[480], input[480];
  for (int i = 0; i < 480; i++) input[i] = silence ? 0 : test_signal(i, 48000) * 32768;
  double sum = 0;
  clock_t start = clock();
  for (int b = 0; b < 6000; b++) {
    memcpy(x, input, sizeof x);
    double all;
    if (rust) {
      mic_cut_rs(&cut, x, 480);
      sum += mic_band_rs(&low, &high, x, 480, &all);
    } else {
      mic_filter_cut(&cut, x, 480);
      sum += mic_filter_band(&low, &high, x, 480, &all);
    }
    sum += all;
  }
  assert(silence ? sum == 0 : sum > 0);
  return 1000.0 * (clock() - start) / CLOCKS_PER_SEC;
}

// iOS hiss cut followed by the 50 ms chime/volume-key fade. Compare
// with the six-slot ring and two interleaved filter stages it replaced.
static void phone(int rate) {
  const int n = rate / 100;
  const float step = 1 - expf(-1 / (0.005f * rate));
  float old[6 * 960] = {0}, slots[5 * 960] = {0}, x[960], y[960];
  float gain = 1, gain_rs = 1;
  MicFilter a = mic_filter_make(0, fmin(6500.0, rate * 0.45), rate), b = a, ra = a, rb = b;
  for (int j = 0; j < 200; j++) {
    float target = (j / 17) % 2;
    for (int i = 0; i < n; i++) {
      x[i] = test_signal(j * n + i, rate) * 32768;
      old[(j % 6) * n + i] = mic_filter_run(&b, mic_filter_run(&a, x[i]));
      gain += (target - gain) * step;
      y[i] = old[((j + 1) % 6) * n + i] * gain;
    }
    mic_cut_rs(&ra, x, n);
    mic_cut_rs(&rb, x, n);
    gain_rs = mic_gate_rs_process(x, slots + (j % 5) * n, n, gain_rs, target, step, step);
    assert(gain == gain_rs && !memcmp(x, y, n * sizeof(float)));
  }
}

int main(void) {
  const int rates[] = {8000, 16000, 32000, 44100, 48000, 96000};
  for (int k = 0; k < 6; k++) {
    int rate = rates[k], n = rate / 100;
    phone(rate);
    MicFilter cut = mic_filter_make(1, 120, rate), cut_rs = cut;
    MicFilter low = mic_filter_make(1, 200, rate), low_rs = low;
    MicFilter high = mic_filter_make(0, 4000, rate), high_rs = high;
    float x[960], y[960];
    for (int b = 0; b < 800; b++) {
      for (int i = 0; i < n; i++) {
        x[i] = y[i] = b % 100 < 10 ? 0 : test_signal(b * n + i, rate) * 32768;
      }
      mic_filter_cut(&cut, x, n);
      mic_cut_rs(&cut_rs, y, n);
      assert(!memcmp(x, y, n * sizeof(float)));
      double all, all_rs;
      double voice = mic_filter_band(&low, &high, x, n, &all);
      double voice_rs = mic_band_rs(&low_rs, &high_rs, y, n, b % 2 ? &all_rs : NULL);
      assert(voice == voice_rs && (!(b % 2) || all == all_rs));
    }
  }
  for (int silent = 0; silent <= 1; silent++) {
    double c = bench(0, silent), rust = bench(1, silent);
    printf("Filters CPU ms/min (%s): C %.2f, Rust %.2f\n", silent ? "silence" : "continuous", c, rust);
  }
}
