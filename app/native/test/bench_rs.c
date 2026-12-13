// Times the C and Rust chains on a minute of sound at 48 kHz (boost, automatic volume, compressor on).
#include <stdio.h>
#include <time.h>
#include "../mic_chain_rs.h"
#include "signal.h"
static float buf[48000 * 60];
static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec / 1e9; }
int main(void) {
  const int n = 48000 * 60;
  MicChainSettings s = mic_chain_defaults();
  s.boost = 2; s.level = 1; s.comp = 1;
  for (int round = 0; round < 2; round++) {
    for (int i = 0; i < n; i++) buf[i] = test_signal(i % (48000 * 8), 48000) * 32768;
    double t = now();
    if (round == 0) {
      MicChain c; mic_chain_init(&c, 48000, 32768, &s);
      for (int i = 0; i < n; i += 480) mic_chain_process(&c, buf + i, 480);
    } else {
      MicChainRs *r = mic_chain_rs_new(48000, 32768, &s);
      for (int i = 0; i < n; i += 480) mic_chain_rs_process(r, buf + i, 480);
      mic_chain_rs_free(r);
    }
    const double seconds = now() - t;
    printf("%s: %.1f ms for a minute of sound (%.2f us per 10 ms block)\n", round ? "Rust" : "C   ", seconds * 1e3, seconds * 1e6 / (n / 480));
    // Keep at least 2x real-time headroom on a shared runner.
    if (round && seconds > 30) return 1;
  }
}
