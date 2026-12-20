// Build once for baseline ARM64 with Clang. Run the same binary on both
// CPU types. See optimizations/15-mobile-calls.md for the QEMU commands.
#include "../../ios/Runner/RNNoise.c"
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

#ifndef PHONE_DOT_DISPATCH
#error Use ARM64 Clang with -march=armv8-a to test both paths
#endif

int main(int argc, char **argv) {
  const int detected = phone_has_dotprod;
  const char *cpu = detected ? "dotprod" : "neon";
  if (argc != 2 || strcmp(argv[1], cpu) != 0) {
    fprintf(stderr, "Expected the detected CPU feature as argument (%s)\n", cpu);
    return 2;
  }
  DenoiseState *reference = rnnoise_create(NULL);
  DenoiseState *phone = rnnoise_create(NULL);
  assert(reference && phone);
  uint32_t seed = 41;
  float a[480], b[480];
  double energy = 0;
  for (int block = 0; block < 500; ++block) {
    for (int i = 0; i < 480; ++i) {
      seed = 1664525u * seed + 1013904223u;
      float noise = (int)(seed >> 16) - 32768;
      float tone = sinf((480 * block + i) * .057f);
      switch ((block / 25) % 5) {
        case 0: a[i] = 0; break;
        case 1: a[i] = 140.f * tone + noise / 1024; break;
        case 2: a[i] = 12000.f * tone + noise / 32; break;
        case 3: a[i] = noise; break;
        default: a[i] = i == 30 ? 32767.f : 0;
      }
    }
    memcpy(b, a, sizeof(a));
    // Both models see exactly the same input and maintain their own
    // recurrent state. Only the single-threaded test changes the flag.
    phone_has_dotprod = 0;
    float expected = rnnoise_process_frame(reference, a, a);
    phone_has_dotprod = detected;
    float actual = rnnoise_process_frame(phone, b, b);
    assert(isfinite(actual) && actual == expected);
    assert(memcmp(a, b, sizeof(a)) == 0);
    for (int i = 0; i < 480; ++i) energy += (double)b[i] * b[i];
  }
  assert(isfinite(energy) && energy > 0);
  printf("%s matched NEON for 500 speech probabilities and 240000 samples\n", cpu);
  rnnoise_destroy(reference);
  rnnoise_destroy(phone);
  return 0;
}
