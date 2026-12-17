// Checks native/mic_declick.h with RNNoise after it, as the iPhone app runs them at Strong (ios/Runner/MicCleanup.m):
// taps (a nail on the screen, a button's click) between words and during them are taken out, and the voice alone is
// left as it was. The voice is a recording given as raw 16-bit mono at that rate. Run (from app/native):
//   cc -O2 -I. test/run_declick.c rnnoise2_all.c -lm -o /tmp/run_declick   (the iPhone's RNNoise; rnnoise_all.c: the older one)
//   espeak-ng -w /tmp/speech.wav "Hello, can you hear me? I'm talking while I tap on the screen. Stop it, kick the ball."
//   for r in 48000 16000 44100; do
//     ffmpeg -loglevel error -y -i /tmp/speech.wav -ar $r -ac 1 -f s16le /tmp/speech.raw && /tmp/run_declick /tmp/speech.raw $r
//   done
// Exits 1 if something is off.
#include <stdio.h>
#include <stdlib.h>
#include "../mic_declick.h"
#include "../mic_denoise.h"

static unsigned seed = 3;
static float noise(void) { seed = seed * 1664525u + 1013904223u; return ((seed >> 8) / 16777216.0f) * 2 - 1; }

enum { kTapEvery = 370 }; // ms
// A tap: a sharp crack (1.5 ms) and a small knock under it, every 370 ms; every third one a button's double click.
static float tap(int i, float rate) {
  const float t = fmodf(i / rate, kTapEvery / 1000.0f);
  const int n = (int)(i / rate / (kTapEvery / 1000.0f));
  float v = 0;
  const float starts[2] = {0, 0.03f};
  for (int k = 0; k < (n % 3 == 2 ? 2 : 1); k++) {
    const float s = t - starts[k];
    if (s >= 0 && s < 0.012f) v += 0.25f * noise() * expf(-s / 0.0015f) + 0.08f * sinf(2 * 3.14159265f * 180 * s) * expf(-s / 0.004f);
  }
  return v * 32768;
}

static int inTap(int i, float rate) {
  const float t = fmodf(i / rate, kTapEvery / 1000.0f);
  const int n = (int)(i / rate / (kTapEvery / 1000.0f));
  return t < 0.015f || (n % 3 == 2 && t >= 0.03f && t < 0.045f);
}

// Runs the chain on x (n samples) the way MicCleanup.m does: per 10 ms block, the declicker (if on) told whether
// RNNoise heard a voice in the last 200 ms, then RNNoise.
static void chain(float *x, int n, int rate, int declick, int strength) {
  const int block = rate / 100;
  MicDeclick d;
  mic_declick_init(&d, rate);
  MicDenoise r;
  mic_denoise_init(&r);
  mic_denoise_set(&r, strength);
  int voiceLeft = 0;
  for (int i = 0; i + block <= n; i += block) {
    if (declick) mic_declick_process(&d, x + i, block, voiceLeft > 0, 0);
    mic_denoise_process(&r, x + i, block);
    voiceLeft = r.vad > 0.5f ? 20 : voiceLeft - 1;
  }
  mic_denoise_free(&r);
}

static double db(double e) { return 10 * log10(e + 1e-20); }

int main(int argc, char **argv) {
  if (argc < 3) {
    fprintf(stderr, "usage: run_declick speech.raw rate\n");
    return 2;
  }
  const int rate = atoi(argv[2]);
  if (rate < 8000 || rate > 100 * MIC_DENOISE_MAX_BLOCK) return 2;
  FILE *file = fopen(argv[1], "rb");
  if (file == NULL) return 2;
  fseek(file, 0, SEEK_END);
  const int words = (int)(ftell(file) / 2);
  fseek(file, 0, SEEK_SET);
  short *raw = malloc(sizeof(short) * words);
  if (fread(raw, 2, words, file) != (size_t)words) return 2;
  fclose(file);
  const int lead = rate, end = lead + words, lag = rate / 1000 * MIC_DECLICK_AHEAD_MS;
  // Flush both filters and process only full 10 ms blocks. A partial
  // final block would compare the raw inputs at different offsets.
  const int block = rate / 100;
  // Conversion adds half the filter length at each rate. In 8 kHz
  // headset audio that shifts the tap by 19 samples, over 2 ms. The
  // native 48 kHz path bypasses both converters.
  const int halfTaps = MIC_RESAMPLE_TAPS / 2;
  const int conversion = block == MIC_DENOISE_FRAME ? 0
      : halfTaps + (halfTaps * block + MIC_DENOISE_FRAME / 2) / MIC_DENOISE_FRAME;
  const int n = ((end + lag + conversion + block - 1) / block + 2) * block;
  float *voice = calloc(n, sizeof(float));
  double peak = 1;
  for (int i = 0; i < words; i++) peak = fmax(peak, abs(raw[i]));
  for (int i = 0; i < words; i++) voice[lead + i] = raw[i] / peak * 0.3f * 32768 + 30 * noise();
  free(raw);
  for (int i = 0; i < lead; i++) voice[i] = 30 * noise();
  float *plain = malloc(sizeof(float) * n), *declicked = malloc(sizeof(float) * n);
  float *tapsPlain = malloc(sizeof(float) * n), *tapsDeclicked = malloc(sizeof(float) * n);
  int bad = 0;
  for (int strength = 1; strength <= 1; strength++) { // RNNoise once, as the iPhone app runs it
    // Both reach RNNoise at the same moment, including the declicker's lookahead.
    for (int i = 0; i < n; i++) {
      declicked[i] = voice[i];
      // tap() advances the noise generator. Use the same click in both paths.
      tapsDeclicked[i] = voice[i] + (i < end ? tap(i, (float)rate) : 0);
      plain[i] = i >= lag ? voice[i - lag] : 0;
      tapsPlain[i] = i >= lag ? tapsDeclicked[i - lag] : 0;
    }
    chain(plain, n, rate, 0, strength);
    chain(declicked, n, rate, 1, strength);
    chain(tapsPlain, n, rate, 0, strength);
    chain(tapsDeclicked, n, rate, 1, strength);
    // The voice alone: how far the declicker changed it (it should do nothing), as the error's level under the voice.
    double sig = 0, err = 0;
    for (int i = lead; i < n; i++) {
      sig += (double)plain[i] * plain[i];
      const double e = declicked[i] - plain[i];
      err += e * e;
    }
    // The older RNNoise holds back one 10 ms block, the current one two. Align to the clean voice so the
    // measurements include the taps themselves, not the sound just before them.
    int totalLag = lag;
    double best = -1e300;
    for (int frames = 1; frames <= 2; frames++) {
      const int offset = lag + conversion + frames * block;
      double dot = 0;
      for (int i = lead; i + offset < n; i++) dot += (double)voice[i] * plain[i + offset];
      if (dot > best) best = dot, totalLag = offset;
    }
    // The taps: what's left of them (the output with taps less the output without) between words and in words.
    double gapPlain = 0, gapDeclick = 0, wordPlain = 0, wordDeclick = 0;
    for (int i = rate / 4 + totalLag; i < end + totalLag; i++) {
      const int at = i - totalLag;
      if (!inTap(at, (float)rate)) continue;
      // Classify the clean voice over 10 ms around the tap. Two samples
      // can both be zero crossings, and a fixed 400-sample gap ranged
      // from 4 ms to 50 ms depending on the microphone's sample rate.
      const int half = rate / 200;
      double energy = 0;
      for (int j = at - half; j < at + half; j++) energy += (double)voice[j] * voice[j];
      const int talking = energy > 300.0 * 300.0 * 2 * half;
      const double p = tapsPlain[i] - plain[i], q = tapsDeclicked[i] - declicked[i];
      if (talking) wordPlain += p * p, wordDeclick += q * q;
      else gapPlain += p * p, gapDeclick += q * q;
    }
    const double change = db(err) - db(sig);
    // Each as its level under the voice's (the taps, in the 15 ms of each click; in words that includes the voice
    // turned down under the tap).
    const double gapBefore = db(gapPlain) - db(sig), gapAfter = db(gapDeclick) - db(sig);
    const double wordBefore = db(wordPlain) - db(sig), wordAfter = db(wordDeclick) - db(sig);
    // What it does here: the voice alone is left as it was (under -40 dB of change), and the taps end up at least 30 dB
    // under the voice, lower than RNNoise alone leaves them between words (1 to 13 dB, more with the older RNNoise) and
    // no louder in words.
    const int ok = change < -40 && gapAfter < -30 && gapAfter < gapBefore - 0.5 && wordAfter < wordBefore + 1.5;
    if (!ok) bad = 1;
    printf("RNNoise %d, %5d Hz: voice changed %6.1f dB; taps between words %6.1f -> %6.1f dB, in words %6.1f -> %6.1f dB"
           "  %s\n", 1, rate, change, gapBefore, gapAfter, wordBefore, wordAfter, ok ? "ok" : "FAIL");
  }
  free(plain);
  free(declicked);
  free(tapsPlain);
  free(tapsDeclicked);
  free(voice);
  return bad;
}
