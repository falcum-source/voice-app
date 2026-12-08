// A test signal at [rate] Hz: hiss throughout, quiet talking (1-3 s), silence, loud talking with shouts (5-7 s).
#include <math.h>
#include <stdint.h>
static uint32_t test_seed = 1;
static float test_noise(void) { test_seed = test_seed * 1664525u + 1013904223u; return ((test_seed >> 8) / 16777216.0f) * 2 - 1; }
static float test_signal(int i, float rate) {
  const float t = i / rate;
  float v = 0.002f * test_noise(); // hiss, about -60 dB
  float amp = 0;
  if (t >= 1 && t < 3) amp = 0.03f;                // quiet voice
  if (t >= 5 && t < 7) amp = 0.4f;                 // loud voice
  if (t >= 6 && t < 6.2f) amp = 1.6f;              // a shout that would clip
  if (amp > 0) {
    const float syll = 0.5f + 0.5f * sinf(2 * 3.14159265f * 4 * t);  // 4 syllables a second
    v += amp * syll * (0.6f * sinf(2 * 3.14159265f * 180 * t) + 0.3f * sinf(2 * 3.14159265f * 720 * t) + 0.1f * sinf(2 * 3.14159265f * 2600 * t));
  }
  return v;
}
