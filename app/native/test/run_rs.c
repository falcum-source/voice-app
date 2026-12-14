// Runs the Rust chain (dfn/src/mic_chain.rs) and the C one (mic_chain.h) over the test signal with several settings,
// in blocks of 10 ms, and fails if any sample differs. Built and run by run_rs.sh.
#include <stdio.h>
#include <string.h>
#include "../mic_chain_rs.h"
#include "signal.h"
static float in[96000 * 8], a[96000 * 8], b[96000 * 8];
static int run(float rate, MicChainSettings s, const char *name) {
  const int n = (int)(rate * 8), block = (int)(rate / 100);
  test_seed = 1;
  for (int i = 0; i < n; i++) in[i] = a[i] = b[i] = test_signal(i, rate) * 32768;
  MicChain c;
  mic_chain_init(&c, rate, 32768, &s);
  MicChainRs *r = mic_chain_rs_new(48000, 32768, NULL);
  mic_chain_rs_reset(r, rate, &s);
  if (mic_chain_rs_rate(r) != rate) return 1;
  for (int i = 0; i + block <= n; i += block) {
    if (i == n / 4) {
      // A route change clears the delay and all filters but retains the controls.
      mic_chain_init(&c, rate, 32768, &s);
      mic_chain_rs_reset(r, rate, NULL);
    }
    if (i == n / 2) { s.eq_mid_db = 6; mic_chain_set(&c, &s); mic_chain_rs_set(r, &s); }  // a settings change mid-way
    mic_chain_process(&c, a + i, block);
    mic_chain_rs_process(r, b + i, block);
  }
  mic_chain_rs_free(r);
  int diff = 0; float worst = 0;
  for (int i = 0; i < n; i++) if (a[i] != b[i]) { diff++; if (fabsf(a[i] - b[i]) > worst) worst = fabsf(a[i] - b[i]); }
  printf("%-28s %6.0f Hz: %d of %d samples differ (largest %g)\n", name, rate, diff, n, worst);
  return diff != 0;
}
// Check the new two-slot gate against the original three-slot ring with the same fades.
static int gate(int n) {
  float ring[3 * 960] = {0}, slots[2 * 960] = {0}, samples[960], gain = 0, rust_gain = 0;
  const float attack = 1 - expf(-1 / (0.003f * n * 100)), release = 1 - expf(-1 / (0.06f * n * 100));
  for (int block = 0; block < 200; block++) {
    const float target = (block / 7) % 2;
    for (int i = 0; i < n; i++) samples[i] = ring[(block % 3) * n + i] = test_signal(block * n + i, n * 100) * 32768;
    rust_gain = mic_gate_rs_process(samples, slots + (block % 2) * n, n, rust_gain, target, attack, release);
    for (int i = 0; i < n; i++) {
      gain += (target - gain) * (target > gain ? attack : release);
      if (samples[i] != ring[((block + 1) % 3) * n + i] * gain) return 1;
    }
    if (gain != rust_gain) return 1;
  }
  return 0;
}

int main(void) {
  int bad = 0;
  const float rates[] = {8000, 16000, 32000, 44100, 48000, 96000};
  for (int k = 0; k < 6; k++) {
    bad |= gate((int)rates[k] / 100);
    MicChainSettings s = mic_chain_defaults();
    bad |= run(rates[k], s, "defaults");
    s.boost = 2; s.level = 1; s.comp = 1;
    bad |= run(rates[k], s, "boost, auto volume, comp");
    s.eq = 0; s.comp_ratio = 10; s.comp_threshold_db = -40; s.gate_db = -35;
    bad |= run(rates[k], s, "no eq, hard comp, high gate");
    s = mic_chain_defaults();
    s.boost = 5;
    bad |= run(rates[k], s, "boost 500%");
    s.eq = 0;
    bad |= run(rates[k], s, "call mode boost only");
  }
  puts(bad ? "DIFFERENT" : "same sound");
  return bad;
}
