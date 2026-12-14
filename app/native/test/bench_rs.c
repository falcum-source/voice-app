// Times the C and Rust chains on identical minutes of audio at 48 kHz.
#include <stdio.h>
#include <time.h>
#include "../mic_chain_rs.h"
#include "signal.h"
static float buf[48000 * 60];
static double now(void) { struct timespec t; clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &t); return t.tv_sec + t.tv_nsec / 1e9; }
int main(void) {
  const int n = 48000 * 60;
  MicChainSettings s = mic_chain_defaults();
  for (int round = 0; round < 4; round++) {
    if (round == 2) { s.boost = 2; s.level = 1; s.comp = 1; }
    test_seed = 1;
    for (int i = 0; i < n; i++) buf[i] = test_signal(i % (48000 * 8), 48000) * 32768;
    double t = now();
    if (round % 2 == 0) {
      MicChain c; mic_chain_init(&c, 48000, 32768, &s);
      for (int i = 0; i < n; i += 480) mic_chain_process(&c, buf + i, 480);
    } else {
      MicChainRs *r = mic_chain_rs_new(48000, 32768, &s);
      for (int i = 0; i < n; i += 480) mic_chain_rs_process(r, buf + i, 480);
      mic_chain_rs_free(r);
    }
    const double elapsed = now() - t;
    printf("%s (%s): %.1f ms CPU per minute (%.2f us per 10 ms block)\n", round % 2 ? "Rust" : "C   ",
           round < 2 ? "defaults" : "boost, auto volume, compressor", elapsed * 1e3, elapsed * 1e6 / (n / 480));
    if (round % 2 && elapsed > 30) return 1;
  }
}
