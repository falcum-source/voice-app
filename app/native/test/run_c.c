// Runs the chain over the test signal (settings: boost 200%, automatic volume and compressor on) and prints each
// input and output sample (for comparing with the other copies), or a summary with "summary".
#include <stdio.h>
#include <string.h>
#include "../mic_chain.h"
#include "signal.h"
int main(int argc, char **argv) {
  const float rate = 48000, scale = 32768;
  MicChainSettings s = mic_chain_defaults();
  s.boost = 2; s.level = 1; s.comp = 1;
  MicChain c;
  mic_chain_init(&c, rate, scale, &s);
  const int n = (int)(rate * 8), block = 480;
  static float buf[48000 * 8], in[48000 * 8];
  for (int i = 0; i < n; i++) in[i] = buf[i] = test_signal(i, rate) * scale;
  for (int i = 0; i < n; i += block) mic_chain_process(&c, buf + i, block);
  if (argc > 1 && !strcmp(argv[1], "summary")) {
    const float spans[][2] = {{0.2f, 0.9f}, {2, 3}, {3.5f, 4.8f}, {5.5f, 6}, {6, 6.2f}, {6.5f, 7}};
    float maxabs = 0;
    for (int i = 0; i < n; i++) if (fabsf(buf[i]) > maxabs) maxabs = fabsf(buf[i]);
    printf("peak %.2f dBFS\n", 20 * log10f(maxabs / scale));
    for (int k = 0; k < 6; k++) {
      double e = 0, ein = 0; int a = (int)(spans[k][0] * rate), b = (int)(spans[k][1] * rate);
      for (int i = a; i < b; i++) { e += (double)buf[i] / scale * buf[i] / scale; float x = test_signal(i, rate); ein += x * x; }
      printf("%.1f-%.1fs: in %6.1f dB -> out %6.1f dB\n", spans[k][0], spans[k][1], 10 * log10(ein / (b - a) + 1e-20), 10 * log10(e / (b - a) + 1e-20));
    }
  } else {
    for (int i = 0; i < n; i++) printf("%.9g %.9g\n", in[i] / scale, buf[i] / scale);
  }
}
