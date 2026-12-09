// Checks the iPhone's noise removal engines through native/mic_denoise.h, as ios/Runner/MicCleanup.m runs them:
// Standard (DeepFilterNet 3 first, RNNoise only listening), Speed (RNNoise) and Test (DeepFilterNet's low-latency model,
// then RNNoise), at the rates the voice engine may use. Reads a noisy recording and the clean one (raw 16-bit mono at
// 48 kHz), and prints how clear the voice stays while talking and how quiet the pauses get. Build DeepFilterNet first
// (in native/dfn: cargo build --release, after build-ios.sh has fetched vendor/), then, from app/native:
//   cc -O2 -I. test/run_dfn.c rnnoise2_all.c dfn/target/release/libdestinova_dfn.a -lpthread -ldl -lm -o /tmp/run_dfn
//   /tmp/run_dfn noisy.raw clean.raw
// Exits 1 if an engine leaves the voice less clear than Speed does, or the pauses louder than the noisy recording.
#include <stdio.h>
#include <stdlib.h>
#include "dfn/dfn.h"
#include "mic_denoise.h"

static float *readRaw(const char *path, int *n) {
  FILE *f = fopen(path, "rb");
  if (f == NULL) return NULL;
  fseek(f, 0, SEEK_END);
  *n = (int)(ftell(f) / 2);
  fseek(f, 0, SEEK_SET);
  short *raw = malloc(sizeof(short) * *n);
  float *x = malloc(sizeof(float) * *n);
  if (fread(raw, 2, *n, f) != (size_t)*n) return NULL;
  for (int i = 0; i < *n; i++) x[i] = raw[i];
  fclose(f);
  free(raw);
  return x;
}

static Dfn *dfn;
static int filter(void *ctx, float *frame) {
  for (int i = 0; i < 480; i++) frame[i] /= 32768;
  const float snr = dfn_process(dfn, frame, frame);
  for (int i = 0; i < 480; i++) frame[i] *= 32768;
  return snr == snr;
}

// 48 kHz to [rate] and back: every [step]th sample after averaging (rate divides 48000).
static void down(const float *x, int n, float *y, int step) {
  for (int i = 0; i < n / step; i++) {
    float s = 0;
    for (int k = 0; k < step; k++) s += x[i * step + k];
    y[i] = s / step;
  }
}

int main(int argc, char **argv) {
  if (argc < 3) return 2;
  int n, m;
  float *noisy = readRaw(argv[1], &n), *clean = readRaw(argv[2], &m);
  if (noisy == NULL || clean == NULL) return 2;
  if (m < n) n = m;
  const char *names[3] = {"Standard", "Speed", "Test"};
  int bad = 0;
  for (int rate = 48000; rate >= 16000; rate /= 3) {
    const int step = 48000 / rate, len = n / step, block = rate / 100;
    float *in = malloc(sizeof(float) * len), *ref = malloc(sizeof(float) * len), *out = malloc(sizeof(float) * len);
    down(noisy, n, in, step);
    down(clean, n, ref, step);
    double speedClarity = 0;
    for (int engine = 1; engine <= 3; engine++) {
      const int e = engine % 3; // Speed first, then Test, then Standard
      dfn = e == 1 ? NULL : dfn_create(e == 2 ? DFN_LOW_LATENCY : DFN_STANDARD, 100);
      MicDenoise d;
      mic_denoise_init(&d);
      mic_denoise_set(&d, 1);
      if (dfn != NULL) mic_denoise_set_filter(&d, filter, NULL, e == 2);
      memcpy(out, in, sizeof(float) * len);
      for (int i = 0; i + block <= len; i += block) mic_denoise_process(&d, out + i, block);
      mic_denoise_free(&d);
      dfn_free(dfn);
      // Lined up with the clean recording (the engines hold the sound back), then: the voice's share of what comes out
      // while talking, and the level in the pauses.
      int best = 0;
      double bestDot = -1e300;
      for (int lag = 0; lag < rate / 20; lag++) {
        double dot = 0;
        for (int i = 0; i + lag < len; i += 4) dot += (double)ref[i] * out[i + lag];
        if (dot > bestDot) bestDot = dot, best = lag;
      }
      double rr = 0, ro = 0;
      for (int i = 0; i + best < len; i++) rr += (double)ref[i] * ref[i], ro += (double)ref[i] * out[i + best];
      const double a = ro / rr;
      double sig = 0, err = 0, quiet = 0;
      int quietN = 0;
      for (int i = 0; i + block + best < len; i += block) {
        double c = 0, s = 0, q = 0, o = 0;
        for (int k = i; k < i + block; k++) {
          const double y = out[k + best], r = a * ref[k];
          c += (double)ref[k] * ref[k];
          s += r * r;
          q += (y - r) * (y - r);
          o += y * y;
        }
        c /= block;
        if (c > 1e6) sig += s, err += q;
        if (c < 3e4) quiet += q / block, quietN++;
      }
      const double clarity = 10 * log10(sig / err), pause = 10 * log10(quiet / quietN / 32768 / 32768);
      if (e == 1) speedClarity = clarity;
      const int ok = pause < -40 && (e == 2 || clarity >= speedClarity - 1);
      if (!ok) bad = 1;
      printf("%-8s %5d Hz: held back %4.1f ms, voice clarity %5.1f dB, pauses %6.1f dB  %s\n", names[e], rate,
             best * 1000.0 / rate, clarity, pause, ok ? "ok" : "FAIL");
    }
    free(in), free(ref), free(out);
  }
  return bad;
}
