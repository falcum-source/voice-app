// Exercise the shared ABI, irregular block sizes, counter wrap and the click detector.
#include "../mic_declick.h"
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <time.h>

extern size_t mic_declick_rs_size(void);
extern void mic_declick_rs_process(MicDeclick *, float *, int, int, int);

static double bench(void (*process)(MicDeclick *, float *, int, int, int), int pauses) {
  MicDeclick d;
  mic_declick_init(&d, 48000);
  float x[480], input[480];
  for (int i = 0; i < 480; i++) input[i] = 1200 * sin(i * 0.3) + i % 13;
  clock_t start = clock();
  for (int j = 0; j < 6000; j++) {
    memcpy(x, input, sizeof x);
    if (pauses && (j % 100) >= 50) memset(x, 0, sizeof x);
    if (j % 29 == 0) x[333] = 24000;
    process(&d, x, 480, j % 3, j % 2);
  }
  assert(d.clicks > 0);
  return 1000.0 * (clock() - start) / CLOCKS_PER_SEC;
}

int main(void) {
  assert(sizeof(MicDeclick) == mic_declick_rs_size());
  const int rates[] = {8000, 16000, 22050, 32000, 44100, 48000, 96000};
  const int sizes[] = {1, 13, 64, 119, 128, 256, 441, 480, 960};
  int total = 0;
  for (unsigned k = 0; k < sizeof rates / sizeof *rates; k++) {
    MicDeclick c, rust;
    mic_declick_init(&c, rates[k]);
    rust = c;
    float x[960], y[960];
    for (int frame = 0, pos = 0; frame < 6000; frame++) {
      int n = sizes[frame % 9];
      for (int i = 0; i < n; i++, pos++) {
        int phase = pos % rates[k];
        x[i] = phase < rates[k] / 2 ? 1000 * sin(pos * 0.12) : 0;
        if (phase % (c.step * 73) == 0) x[i] += 28000;
      }
      memcpy(y, x, n * sizeof(float));
      int voice = (frame / 41) % 2, touch = (frame / 17) % 2;
      mic_declick_process(&c, x, n, voice, touch);
      mic_declick_rs_process(&rust, y, n, voice, touch);
      assert(!memcmp(x, y, n * sizeof(float)));
      assert(c.clicks == rust.clicks);
      total += n;
    }
    assert(c.clicks > 0);
    // Shift the counter by whole rings. Audio must remain continuous through wrap.
    rust.w = UINT32_MAX - (MIC_DECLICK_RING - 1) + c.w % MIC_DECLICK_RING;
    for (int j = 0; j < 5; j++) {
      for (int i = 0; i < 960; i++) x[i] = y[i] = 200;
      mic_declick_process(&c, x, 960, 1, 0);
      mic_declick_rs_process(&rust, y, 960, 1, 0);
      assert(!memcmp(x, y, sizeof x));
    }
  }
  printf("Declick: %d exact samples, %zu bytes per state\n", total, sizeof(MicDeclick));
  for (int pauses = 0; pauses <= 1; pauses++) {
    double c = bench(mic_declick_process, pauses);
    double rust = bench(mic_declick_rs_process, pauses);
    printf("Declick CPU ms/min (%s): C %.2f, Rust %.2f\n", pauses ? "pauses" : "continuous", c, rust);
  }
}
