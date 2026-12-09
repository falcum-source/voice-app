// Checks native/mic_denoise.h at a rate the voice engine may use: noise alone (hiss, typing-like clicks, thumps) is
// taken out, and a voice stays. As in the iPhone app (ios/Runner/MicCleanup.m), a low cut at 120 Hz comes first: it
// takes the thumps, RNNoise the rest. The voice is a recording given as raw 16-bit mono at that rate. Run (from app/native):
//   cc -O2 -I. test/run_denoise.c rnnoise2_all.c -lm -o /tmp/run_denoise   (the iPhone's RNNoise; rnnoise_all.c: the older one)
//   espeak-ng -w /tmp/speech.wav "Hello, can you hear me? I'm typing while I talk."
//   for r in 48000 16000 32000 44100; do
//     ffmpeg -loglevel error -y -i /tmp/speech.wav -ar $r -ac 1 -f s16le /tmp/speech.raw && /tmp/run_denoise /tmp/speech.raw $r
//   done
// Exits 1 if something is off.
#include <stdio.h>
#include <stdlib.h>
#include "../mic_denoise.h"

static unsigned seed = 7;
static float noise(void) { seed = seed * 1664525u + 1013904223u; return ((seed >> 8) / 16777216.0f) * 2 - 1; }

// Hiss, a key click every 170 ms and a thump (a finger on the phone) every 0.9 s.
static float room(int i, float rate) {
  const float t = i / rate;
  float v = 0.003f * noise();
  const float c = fmodf(t, 0.17f);
  if (c < 0.005f) v += 0.2f * noise() * (1 - c / 0.005f);
  const float b = fmodf(t, 0.9f);
  if (b < 0.03f) v += 0.3f * sinf(2 * 3.14159265f * 70 * b) * (1 - b / 0.03f);
  return v * 32768;
}

// The low cut (a 120 Hz high-pass, as MicCleanup.m's).
static void low_cut(float *x, int n, float rate) {
  const double w = 2 * 3.14159265358979 * 120 / rate, cw = cos(w), alpha = sin(w) / (2 * 0.70710678);
  const double a0 = 1 + alpha, b0 = (1 + cw) / 2 / a0, b1 = -(1 + cw) / a0, a1 = -2 * cw / a0, a2 = (1 - alpha) / a0;
  double x1 = 0, x2 = 0, y1 = 0, y2 = 0;
  for (int i = 0; i < n; i++) {
    const double y = b0 * x[i] + b1 * x1 + b0 * x2 - a1 * y1 - a2 * y2;
    x2 = x1, x1 = x[i], y2 = y1, y1 = y;
    x[i] = (float)y;
  }
}

static double db(const float *x, int a, int b) {
  double e = 0;
  for (int i = a; i < b; i++) e += (double)x[i] / 32768 * x[i] / 32768;
  return 10 * log10(e / (b - a) + 1e-20);
}

int main(int argc, char **argv) {
  if (argc < 3) {
    fprintf(stderr, "usage: run_denoise speech.raw rate\n");
    return 2;
  }
  const int rate = atoi(argv[2]), block = rate / 100;
  FILE *file = fopen(argv[1], "rb");
  if (file == NULL || block <= 0 || block > MIC_DENOISE_MAX_BLOCK) return 2;
  fseek(file, 0, SEEK_END);
  const int words = (int)(ftell(file) / 2);
  fseek(file, 0, SEEK_SET);
  short *raw = malloc(sizeof(short) * words);
  if (fread(raw, 2, words, file) != (size_t)words) return 2;
  fclose(file);
  // 2 s of the room alone, then the voice (turned to about -20 dB) with the room under it.
  const int lead = rate * 2, n = lead + words;
  float *clean = calloc(n, sizeof(float)), *in = malloc(sizeof(float) * n), *out = malloc(sizeof(float) * n);
  double peak = 1;
  for (int i = 0; i < words; i++) peak = fmax(peak, abs(raw[i]));
  for (int i = 0; i < words; i++) clean[lead + i] = raw[i] / peak * 0.3f * 32768;
  int bad = 0;
  for (int strength = 1; strength <= 3; strength++) {
    seed = 7;
    for (int i = 0; i < n; i++) in[i] = out[i] = clean[i] + room(i, (float)rate);
    low_cut(out, n, (float)rate);
    MicDenoise d;
    mic_denoise_init(&d);
    mic_denoise_set(&d, strength);
    for (int i = 0; i + block <= n; i += block) mic_denoise_process(&d, out + i, block);
    mic_denoise_free(&d);
    // The room alone (after half a second of settling), and the voice compared with the voice without the room.
    const double roomIn = db(in, rate / 2, lead), roomOut = db(out, rate / 2, lead);
    const double voice = db(clean, lead, n), voiceOut = db(out, lead, n);
    // What it does here: 8 to 14 dB less room (the gate after it silences the rest between words), the voice within
    // half a dB.
    const int ok = roomOut < roomIn - 7 && fabs(voiceOut - voice) < 2;
    if (!ok) bad = 1;
    printf("strength %d, %5d Hz: room alone %6.1f -> %6.1f dB, voice %6.1f -> %6.1f dB  %s\n", strength, rate, roomIn,
           roomOut, voice, voiceOut, ok ? "ok" : "FAIL");
  }
  return bad;
}
