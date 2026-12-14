// Compare the Rust rate conversion to the original C loops, before and
// after filtering, including changes in block length and fractional joins.
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <stdint.h>
#include <string.h>
#include <time.h>

void mic_to_48_rs(const float*, size_t, float, float*);
void mic_from_48_rs(const float*, float*, size_t);

static void to48(const float* x, size_t n, float last, float* frame) {
  for (int i = 0; i < 480; ++i) {
    const float at = (float)(i + 1) * n / 480 - 1;
    const int k = (int)floorf(at);
    const float a = k < 0 ? last : x[k];
    const float b = k + 1 < (int)n ? x[k + 1] : x[n - 1];
    frame[i] = a + (b - a) * (at - k);
  }
}

static void from48(const float* frame, float* x, size_t n) {
  for (int k = 0; k < (int)n; ++k) {
    const int a = k * 480 / (int)n, b = (k + 1) * 480 / (int)n;
    float sum = 0;
    for (int i = a; i < b; ++i) sum += frame[i];
    x[k] = b > a ? sum / (b - a) : frame[a];
  }
}

static uint32_t seed = 41;
static float sample(void) {
  seed = 1664525u * seed + 1013904223u;
  return (float)(seed >> 8) / 256 - 32768;
}

int main(void) {
  float src[960], a[480], b[480], first[960], second[960];
  for (int pass = 0; pass < 8; ++pass) {
    for (int n = 1; n <= 960; ++n) {
      for (int i = 0; i < n; ++i) src[i] = pass ? sample() : -0.0f;
      const float last = sample();
      to48(src, n, last, a);
      mic_to_48_rs(src, n, last, b);
      assert(!memcmp(a, b, sizeof(a)));
      for (int i = 0; i < 480; ++i) a[i] = pass ? sample() : -0.0f;
      from48(a, first, n);
      mic_from_48_rs(a, second, n);
      assert(!memcmp(first, second, n * sizeof(float)));
    }
  }
  puts("Resampling: all 960 block lengths exact in both directions");
  const int rates[] = {80, 160, 240, 320, 441, 960, 220};
  for (int r = 0; r < 7; ++r) {
    const int n = rates[r];
    printf("%d Hz, CPU ms/min:", n * 100);
    for (int rust = 0; rust < 2; ++rust) {
      void (*up)(const float*, size_t, float, float*) = rust ? mic_to_48_rs : to48;
      void (*down)(const float*, float*, size_t) = rust ? mic_from_48_rs : from48;
      const clock_t t = clock();
      for (int i = 0; i < 30000; ++i) {
        up(src, n, src[i % n], a);
        down(a, first, n);
      }
      printf(" %s %.2f", rust ? "Rust" : "C", 200.0 * (clock() - t) / CLOCKS_PER_SEC);
    }
    puts("");
  }
}
