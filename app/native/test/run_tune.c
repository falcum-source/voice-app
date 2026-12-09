// Checks native/mic_tune.h ("Tune to my voice") on made-up recordings: a voice in a quiet room, a quiet voice, a
// voice in a loud room, and one without talking. Each recording is 2 s of the room, the voice (with the room under
// it), then 3 s of the room with taps on the phone and a knock. The voice is a recording given as raw 16-bit mono at
// that rate. Run (from app/native):
//   cc -O2 -I. -Irnnoise test/run_tune.c rnnoise_all.c -lm -o /tmp/run_tune
//   espeak-ng -w /tmp/speech.wav "Hello, can you hear me? I'm going to talk for a bit so the app can learn my voice."
//   for r in 48000 16000; do
//     ffmpeg -loglevel error -y -i /tmp/speech.wav -ar $r -ac 1 -f s16le /tmp/speech.raw && /tmp/run_tune /tmp/speech.raw $r
//   done
// Exits 1 if something is off.
#include <stdio.h>
#include <stdlib.h>
#include "../mic_tune.h"

static unsigned seed = 11;
static float noise(void) { seed = seed * 1664525u + 1013904223u; return ((seed >> 8) / 16777216.0f) * 2 - 1; }

// The room: hiss at [hiss] (full scale 1), a fan's hum at [hum], and (when [taps]) a tap on the phone every 0.5 s and
// a knock on the desk every 1.3 s.
static float room(int i, float rate, float hiss, float hum, int taps) {
  const float t = i / rate;
  float v = hiss * noise() + hum * sinf(2 * 3.14159265f * 100 * t) + hum * 0.5f * sinf(2 * 3.14159265f * 50 * t);
  if (taps) {
    const float c = fmodf(t, 0.5f);
    if (c < 0.006f) v += 0.25f * noise() * (1 - c / 0.006f);
    const float b = fmodf(t + 0.2f, 1.3f);
    if (b < 0.04f) v += 0.35f * sinf(2 * 3.14159265f * 80 * b) * (1 - b / 0.04f);
  }
  return v * 32768;
}

static int check(const char *name, const short *speech, int words, int rate, float voice_gain, float hiss, float hum,
                 int want_error, float want_boost_above, float max_open, float min_open) {
  const int head = 2 * rate, tail = 3 * rate, n = head + words + tail;
  float *x = malloc(sizeof(float) * n);
  for (int i = 0; i < n; i++) {
    const int in = i >= head && i < head + words;
    x[i] = room(i, rate, hiss, hum, i >= head + words) + (in ? speech[i - head] * voice_gain : 0);
  }
  const MicTuneResult r = mic_tune(x, n, rate);
  free(x);
  printf("%-12s %5d Hz: error %d, strength %d, low cut %.0f Hz, gate %.0f/%.0f dB, boost %.2f | voice %.0f dB, room "
         "%.0f dB, taps %.0f dB | kept %.0f%%, noise out %.0f%% | blocks voice %d quiet %d taps %d\n",
         name, rate, r.error, r.strength, r.low_cut_hz, r.open_db, r.close_db, r.boost, r.voice_db, r.room_db, r.taps_db,
         r.voice_kept * 100, r.noise_out * 100, r.voice_blocks, r.quiet_blocks, r.tap_blocks);
  int bad = 0;
  if (r.error != want_error) printf("  FAIL: error %d, wanted %d\n", r.error, want_error), bad = 1;
  if (want_error) return bad;
  if (r.voice_kept < 0.95f) printf("  FAIL: words cut\n"), bad = 1;
  if (r.noise_out > 0.35f) printf("  FAIL: too much noise gets through\n"), bad = 1;
  if (r.open_db > max_open || r.open_db < min_open) printf("  FAIL: gate %.0f, wanted %.0f to %.0f\n", r.open_db, min_open, max_open), bad = 1;
  if (r.open_db <= r.room_db) printf("  FAIL: gate opens for the room\n"), bad = 1;
  if (want_boost_above > 0 && r.boost <= want_boost_above) printf("  FAIL: no boost for a quiet voice\n"), bad = 1;
  if (want_boost_above == 0 && r.boost != 1) printf("  FAIL: boost for a loud enough voice\n"), bad = 1;
  return bad;
}

int main(int argc, char **argv) {
  if (argc < 3) {
    fprintf(stderr, "usage: run_tune speech.raw rate\n");
    return 2;
  }
  const int rate = atoi(argv[2]);
  FILE *file = fopen(argv[1], "rb");
  if (file == NULL || rate <= 0) return 2;
  fseek(file, 0, SEEK_END);
  const int words = (int)(ftell(file) / 2);
  fseek(file, 0, SEEK_SET);
  short *speech = malloc(sizeof(short) * words);
  if (fread(speech, 2, words, file) != (size_t)words) return 2;
  fclose(file);
  // The voice brought to about -20 dB (its loud parts).
  double e = 0;
  for (int i = 0; i < words; i++) e += (double)speech[i] * speech[i];
  const float to20 = 0.1f * 32768 / (float)sqrt(e / words + 1);

  int bad = 0;
  bad |= check("quiet room", speech, words, rate, to20, 0.001f, 0, MIC_TUNE_OK, 0, -36, -62);
  bad |= check("quiet voice", speech, words, rate, to20 * 0.1f, 0.0004f, 0, MIC_TUNE_OK, 1.3f, -42, -62);
  bad |= check("loud room", speech, words, rate, to20, 0.008f, 0.02f, MIC_TUNE_OK, 0, -30, -50);
  bad |= check("no talking", speech, words, rate, 0, 0.001f, 0, MIC_TUNE_NO_VOICE, 0, 0, 0);
  {
    // Only 3 seconds.
    float *x = calloc(3 * rate, sizeof(float));
    const MicTuneResult r = mic_tune(x, 3 * rate, rate);
    free(x);
    if (r.error != MIC_TUNE_TOO_SHORT) printf("too short: FAIL (error %d)\n", r.error), bad = 1;
  }
  free(speech);
  printf(bad ? "FAILED\n" : "ok\n");
  return bad;
}
