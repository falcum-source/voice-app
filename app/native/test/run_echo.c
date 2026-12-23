// Checks native/screen_echo.h the way the iPhone app uses it (ios/Runner/MicCleanup.m, ScreenSoundMixer): the voices
// the call plays come back in the phone's sound a moment later (through iOS's 44.1 kHz and the screen extension's way
// back to 48 kHz, in pieces of 1024 samples that arrive unevenly), on top of a game's sound, and are taken out again.
// The voices are a recording given as raw 16-bit mono at 48 kHz. Run (from app/native):
//   bash test/run_echo.sh                     (generate 40 s of speech using ffmpeg with flite)
//   bash test/run_echo.sh /tmp/voice.raw       (at least 30 s, add -v for per-second results)
//   bash test/run_echo.sh --mix                (only the final mix, no ffmpeg needed)
//   bash test/run_echo.sh --timing             (CPU cost of quiet and active playback)
#include <assert.h>
#include <time.h>
#include <string.h>
#include <stdio.h>
#include <stdlib.h>
#include <math.h>
#define ECHO_TEST
#include "../screen_echo.h"

static unsigned seed = 7;
static float noise(void) { seed = seed * 1664525u + 1013904223u; return ((seed >> 8) / 16777216.0f) * 2 - 1; }

enum { kRate = 48000, kBlock = 480, kChunk = 1024 };
static const double kPi = 3.14159265358979323846;

// A game's sound: chords that change twice a second, a bass, a kick, hats and a bed of noise. About -24 dB.
static void game(float *x, int n) {
  static const float notes[4][3] = {{220, 277.2f, 329.6f}, {196, 246.9f, 293.7f}, {174.6f, 220, 261.6f}, {164.8f, 207.7f, 246.9f}};
  double phase[4] = {0, 0, 0, 0};
  float bed = 0;
  for (int i = 0; i < n; i++) {
    const float t = (float)i / kRate;
    const int bar = (int)(t * 2) % 4;
    const float beat = fmodf(t, 0.5f);
    float v = 0;
    for (int k = 0; k < 3; k++) {
      phase[k] += notes[bar][k] * (1 + 0.003 * k) / kRate;
      phase[k] -= floor(phase[k]);
      v += 0.12f * (float)(2 * phase[k] - 1); // a saw
    }
    phase[3] += notes[bar][0] / 4 / kRate;
    v += 0.3f * (float)sin(2 * kPi * phase[3]);
    v += 0.5f * sinf(2 * (float)kPi * (50 + 80 * expf(-beat / 0.03f)) * beat) * expf(-beat / 0.08f);
    v += 0.15f * noise() * expf(-fmodf(t, 0.25f) / 0.02f);
    bed = 0.98f * bed + 0.02f * noise();
    v += 1.5f * bed + 0.01f * noise();
    x[i] = v * 4000;
  }
}

// 48 kHz to 44.1 kHz as a sound system does it (a windowed sinc), then back to 48 kHz as the screen extension does
// (AppSound in ios/Broadcast/SampleHandler.swift: straight lines between samples, piece by piece). [ends]: the count
// of samples out after each piece of 1024. Returns the samples out.
static int through(const float *x, int n, float *out, int *ends, int *pieces) {
  const double ratio = 48000.0 / 44100.0, cut = 0.9 * 44100.0 / 48000.0;
  const int m = (int)(n / ratio) - 64, half = 24;
  float *mid = malloc(sizeof(float) * (size_t)m);
  for (int j = 0; j < m; j++) {
    const double at = j * ratio;
    const int c = (int)at;
    double sum = 0;
    for (int k = c - half + 1; k <= c + half; k++) {
      if (k < 0 || k >= n) continue;
      const double u = at - k;
      const double s = fabs(u) < 1e-9 ? cut : sin(kPi * cut * u) / (kPi * u);
      sum += x[k] * s * (0.5 + 0.5 * cos(kPi * u / half));
    }
    mid[j] = (float)sum;
  }
  int w = 0, p = 0;
  double phase = 0;
  float last = 0;
  const double step = 44100.0 / 48000.0;
  for (int start = 0; start + kChunk <= m; start += kChunk) {
    double t = phase;
    while (t < kChunk) {
      const int i = (int)t;
      const float f = (float)(t - i);
      const float a = i == 0 ? last : mid[start + i - 1];
      out[w++] = a + (mid[start + i] - a) * f;
      t += step;
    }
    phase = t - kChunk;
    last = mid[start + kChunk - 1];
    ends[p++] = w;
  }
  free(mid);
  *pieces = p;
  return w;
}

static double db(double e) { return 10 * log10(e + 1e-20); }

typedef struct {
  const char *name;
  float voice;     // how loud the voices come back (1: as played)
  float gameLevel; // 1: about -24 dB; 0: the phone plays nothing else
  int delayMs;     // how long iOS takes to hand the sound over
  int playedRate;  // the rate the voice engine hands over what it plays
  int dropAt;      // a piece of the phone's sound goes missing at this second (0: none)
  int stallAt;     // the call stops playing for two seconds at this second (0: never)
  int louderAt;    // the voices come back twice as loud from this second (0: never)
  double want;     // dB the voices must be down by, in the last third (0: they aren't there, nothing may change)
  int slip; // additional playback clock drift, parts per million
  int gaps; // one dropped ReplayKit packet every this many seconds
} Case;

static int run(const Case *c, const float *voice, int n, int verbose) {
  const int playLatency = kRate * 12 / 1000; // from handing over to being played
  float *gameIn = calloc((size_t)n, sizeof(float)), *echoIn = calloc((size_t)n, sizeof(float));
  float *played = calloc((size_t)n, sizeof(float));
  if (c->gameLevel > 0) {
    game(gameIn, n);
    for (int i = 0; i < n; i++) gameIn[i] *= c->gameLevel;
  }
  for (int i = 0; i < n; i++) {
    const int stalled = c->stallAt > 0 && i >= c->stallAt * kRate && i < (c->stallAt + 2) * kRate;
    played[i] = stalled ? 0 : voice[i];
  }
  // Played a little later, with a touch of what a sound system does to it.
  for (int i = playLatency + 2; i < n; i++) {
    const float *p = played + i - playLatency - (int)((double)i * c->slip / 1e6);
    const float level = c->louderAt > 0 && i >= c->louderAt * kRate ? 2 * c->voice : c->voice;
    echoIn[i] = level * (0.85f * p[0] + 0.12f * p[-1] - 0.05f * p[-2]);
  }
  float *gameApp = calloc((size_t)n, sizeof(float)), *echoApp = calloc((size_t)n, sizeof(float));
  int *ends = calloc((size_t)n / kChunk + 8, sizeof(int)), pieces = 0;
  through(gameIn, n, gameApp, ends, &pieces);
  const int total = through(echoIn, n, echoApp, ends, &pieces);
  // When each piece arrives: after its last sample, the delay, and up to 15 ms more or less.
  int *arrives = calloc((size_t)pieces, sizeof(int));
  for (int p = 0; p < pieces; p++) {
    arrives[p] = (int)((double)(p + 1) * kChunk * 48000.0 / 44100.0) + c->delayMs * kRate / 1000 + (int)(noise() * 0.015f * kRate);
  }
  float *in = calloc((size_t)total, sizeof(float)), *out = calloc((size_t)total, sizeof(float));
  float *gameKept = calloc((size_t)total, sizeof(float)), *echoKept = calloc((size_t)total, sizeof(float));
  int *when = calloc((size_t)total, sizeof(int)); // the time each sample kept was cleaned
  float *gain = calloc((size_t)total, sizeof(float)); // how far each was turned down
  int kept = 0;

  ScreenEcho *e = screen_echo_new();
  // The app has been in the call for a while before the screen is shared.
  float *before = calloc(kBlock, sizeof(float));
  for (int k = 0; k < 300; k++) screen_echo_played(e, before, kBlock, kRate);
  free(before);
  float *down = malloc(sizeof(float) * kBlock);
  ScreenEchoStats stats = {0};
  int piece = 0, firstLock = -1;
  for (int k = 0; (k + 1) * kBlock <= n; k++) {
    const int now = k * kBlock;
    const int stalled = c->stallAt > 0 && now >= c->stallAt * kRate && now < (c->stallAt + 2) * kRate;
    if (!stalled) {
      // The voice engine hands over what it's about to play, at its own rate.
      const int frames = c->playedRate / 100;
      const double step = (double)kRate / c->playedRate;
      for (int i = 0; i < frames; i++) {
        const double at = i * step;
        const int a = (int)at;
        const float f = (float)(at - a);
        down[i] = played[now + a] + (played[now + (a + 1 < kBlock ? a + 1 : a)] - played[now + a]) * f;
      }
      screen_echo_played(e, down, frames, c->playedRate);
    }
    // The microphone's turn, a moment later: the pieces of the phone's sound that have arrived are cleaned.
    const int from = kept;
    while (piece < pieces && arrives[piece] <= now + 133) {
      const int a = piece == 0 ? 0 : ends[piece - 1], b = ends[piece];
      const int dropped = c->dropAt > 0 && piece > 0 && arrives[piece] >= c->dropAt * kRate && arrives[piece - 1] < c->dropAt * kRate;
      const int gap = c->gaps && piece > 0 && arrives[piece] / (c->gaps * kRate) != arrives[piece - 1] / (c->gaps * kRate);
      if (!dropped && !gap) {
        for (int i = a; i < b; i++) {
          gameKept[kept] = gameApp[i];
          echoKept[kept] = echoApp[i];
          in[kept] = out[kept] = gameApp[i] + echoApp[i];
          when[kept++] = now;
        }
      }
      piece++;
    }
    if (kept > from) screen_echo_test_clean(e, out + from, kept - from, gain + from);
    if (screen_echo_apart(e, 50)) screen_echo_restart(e);
    stats = screen_echo_take_stats(e);
    if (stats.locked && firstLock < 0) firstLock = now;
  }

  // Each second: how loud the voices came in, and what's left of them (what went out, less the game).
  int bad = 0;
  double echoEnd = 0, leftEnd = 0, changed = 0, gameEnd = 0, gameKeptEnd = 0, unchangedEnd = 0;
  const int seconds = n / kRate, lastThird = seconds * 2 / 3;
  int at = 0;
  for (int s = 0; s < seconds; s++) {
    double echo = 0, left = 0, gameSum = 0, gameLeft = 0, unchanged = 0;
    int count = 0;
    for (; at < kept && when[at] < (s + 1) * kRate; at++, count++) {
      // What's left of the voices: what went out, less the game as it was turned down.
      const double r = out[at] - gain[at] * gameKept[at];
      const double u = out[at] - gameKept[at];
      unchanged += u * u;
      gameLeft += (double)gain[at] * gain[at] * gameKept[at] * gameKept[at];
      echo += (double)echoKept[at] * echoKept[at];
      left += r * r;
      gameSum += (double)gameKept[at] * gameKept[at];
      if (out[at] != in[at]) changed += 1;
    }
    if (count == 0) continue;
    if (verbose) {
      printf("  %2d s: game %5.1f dB, voices in %5.1f dB, left %5.1f dB\n", s, db(gameSum / count) - 90.3, db(echo / count) - 90.3,
             db(left / count) - 90.3);
    }
    // After a missing piece or a stall it has ten seconds to find its way back.
    const int settling = (c->dropAt > 0 && s >= c->dropAt && s < c->dropAt + 10) || (c->stallAt > 0 && s >= c->stallAt && s < c->stallAt + 12) ||
                         (c->louderAt > 0 && s >= c->louderAt && s < c->louderAt + 10);
    if (s >= lastThird && !settling) {
      echoEnd += echo;
      leftEnd += left;
      gameEnd += gameSum;
      gameKeptEnd += gameLeft;
      unchangedEnd += unchanged;
    }
  }
  const double down_db = db(echoEnd) - db(leftEnd);
  printf("%-34s", c->name);
  if (c->want > 0) {
    printf(" found after %4.1f s (%d times, let go %d), voices down %5.1f dB, game down %4.1f dB", firstLock < 0 ? -1.0 : (double)firstLock / kRate, stats.locks,
           stats.letGo, down_db, gameEnd > 0 ? db(gameEnd) - db(gameKeptEnd) : 0.0);
    // The game may dip while the voices are taken out, but not by much.
    if (firstLock < 0 || down_db < c->want || (gameEnd > 0 && db(gameEnd) - db(gameKeptEnd) > 10)) bad = 1;
  } else {
    // Nothing of the call in the phone's sound: it must stay as it is (a wrong delay taken for a while may change it
    // by next to nothing).
    double gameSum = 0;
    for (int i = 0; i < kept; i++) gameSum += (double)gameKept[i] * gameKept[i];
    const double differs = db(unchangedEnd / (kept / 3 + 1)) - db(gameSum / (kept + 1));
    printf(" delays taken: %d, samples changed: %.0f, changed by %6.1f dB of the game", stats.locks, changed, unchangedEnd > 0 ? differs : -200.0);
    if (unchangedEnd > 0 && differs > -30) bad = 1;
  }
  printf("%s\n", bad ? "   <-- OFF" : "");
  screen_echo_free(e);
  free(gameIn); free(echoIn); free(played); free(gameApp); free(echoApp); free(ends); free(arrives);
  free(in); free(out); free(gameKept); free(echoKept); free(when); free(gain); free(down);
  return bad;
}

// Exercise the same ABI and shared-file layout as ScreenSoundMixer.
static void check_mix(void) {
  ScreenEcho *e = screen_echo_new();
  assert(e);
  float *ring = malloc(kRate * sizeof(float));
  for (int i = 0; i < kRate; ++i) ring[i] = 30000;
  float mic[160] = {0};
  uint64_t written = kRate - 100;
  screen_echo_start(e, written);
  screen_echo_mix(e, ring, written, mic, 160, 0);
  for (int i = 0; i < 160; ++i) assert(mic[i] == 0);
  // Cross the end of the ring, priming only from freshly published audio.
  for (int i = 0; i < 2400; ++i) ring[written++ % kRate] = i;
  screen_echo_mix(e, ring, written, mic, 160, 0);
  for (int i = 0; i < 160; ++i) assert(fabsf(mic[i] - 3 * i * 0.6f) < 0.001f);
  for (int i = 0; i < 160; ++i) mic[i] = 32760;
  screen_echo_mix(e, ring, written, mic, 160, 0);
  for (int i = 0; i < 160; ++i) assert(mic[i] == 32767);
  // A speaker with no playback reference must leave the microphone alone.
  for (int i = 0; i < 160; ++i) mic[i] = 42;
  screen_echo_mix(e, ring, written, mic, 160, 1);
  screen_echo_mix(e, ring, written + 2400, mic, 160, 0);
  for (int i = 0; i < 160; ++i) assert(mic[i] == 42);
  assert(screen_echo_take_stats(e).protectedBlocks == 2);
  // Restart, overrun and counter rewind must discard the whole backlog.
  screen_echo_start(e, written);
  screen_echo_mix(e, ring, written + kRate, mic, 160, 0);
  screen_echo_mix(e, ring, 0, mic, 160, 0);
  for (int i = 0; i < 160; ++i) assert(mic[i] == 42);
  // A 16 kHz microphone writes three samples per frame, even across a wrap.
  VoiceResampler state = {0};
  for (int i = 0; i < 160; ++i) mic[i] = 3 * (i + 1);
  written = stream_voice_write(&state, ring, kRate - 2, mic, 160);
  assert(written == kRate + 478);
  for (int i = 0; i < 480; ++i) assert(fabsf(ring[(i + kRate - 2) % kRate] - i) < 0.001f);
  stream_voice_write(&state, ring, written, mic, 160);
  assert(fabsf(ring[478] - 480) < 0.001f);
  screen_echo_free(e);
  free(ring);
  puts("Screen audio mix passed");
}

// Feed a delayed copy of the call through both production callbacks.
// The microphone itself must remain audible to the viewer.
static void check_viewer(void) {
  ScreenEcho *e = screen_echo_new();
  assert(e);
  float *ring = calloc(kRate, sizeof(float));
  float delay[18][kBlock] = {{0}}, playback[kBlock], mic[kBlock];
  uint64_t written = kRate - 123;
  unsigned rng = 91;
  double input = 0, residual = 0;
  screen_echo_start(e, written);
  for (int k = 0; k < 800; ++k) {
    for (int i = 0; i < kBlock; ++i) {
      rng = rng * 1664525u + 1013904223u;
      playback[i] = ((int)(rng >> 16) - 32768) * 0.2f;
      float echo = delay[k % 18][i];
      ring[written++ % kRate] = echo;
      delay[k % 18][i] = playback[i];
      mic[i] = 100;
      if (k >= 500) input += echo * echo;
    }
    // Lose one 10 ms ReplayKit packet while the viewer is speaking.
    if (k == 600) written -= kBlock;
    screen_echo_played(e, playback, kBlock, kRate);
    screen_echo_mix(e, ring, written, mic, kBlock, 1);
    if (k >= 500) {
      for (int i = 0; i < kBlock; ++i) residual += (mic[i] - 100) * (mic[i] - 100);
    }
  }
  ScreenEchoStats stats = screen_echo_take_stats(e);
  assert(stats.locked && stats.locks >= 2 && !stats.protectedBlocks);
  assert(input > 0 && residual < 0.01 * 0.36 * input);
  screen_echo_free(e);
  free(ring);
  puts("Viewer echo test passed");
}

// The sound moves to other headphones some time after a lost packet: the new delay must still be found.
static void check_moved(void) {
  ScreenEcho *e = screen_echo_new();
  assert(e);
  float *ring = calloc(kRate, sizeof(float));
  static float past[32][kBlock];
  float mic[kBlock];
  uint64_t written = 0;
  unsigned rng = 7;
  double input = 0, residual = 0;
  screen_echo_start(e, written);
  for (int k = 0; k < 1800; ++k) {
    const int delay = k < 900 ? 18 : 30;
    for (int i = 0; i < kBlock; ++i) {
      rng = rng * 1664525u + 1013904223u;
      past[k % 32][i] = ((int)(rng >> 16) - 32768) * 0.2f;
      ring[written++ % kRate] = k < delay ? 0 : past[(k - delay) % 32][i];
    }
    if (k == 600) written -= kBlock;
    screen_echo_played(e, past[k % 32], kBlock, kRate);
    memset(mic, 0, sizeof(mic));
    screen_echo_mix(e, ring, written, mic, kBlock, 1);
    for (int i = 0; i < kBlock && k >= 1500; ++i) {
      input += past[k % 32][i] * past[k % 32][i];
      residual += mic[i] * mic[i];
    }
  }
  const ScreenEchoStats stats = screen_echo_take_stats(e);
  assert(stats.locked && fabs(stats.delayMs - 300) < 5);
  assert(input > 0 && residual < 0.001 * input);
  screen_echo_free(e);
  free(ring);
  puts("Moved sound test passed");
}

// A quiet room after speech used to cost much more than a busy one.
// Timings are informational. The Rust test checks the actual filter state.
static void playback_timing(void) {
  const int rates[] = {8000, 16000, 48000};
  for (int j = 0; j < 3; ++j) {
    ScreenEcho *e = screen_echo_new();
    assert(e);
    const int n = rates[j] / 100;
    float x[kBlock];
    printf("%d Hz, ms of CPU per minute of playback", rates[j]);
    for (int pass = 0; pass < 3; ++pass) {
      for (int i = 0; i < n; ++i) {
        x[i] = pass == 1 ? 2500.f * sinf(i * 0.093f) + 3.5f * cosf(i * 0.0045f) : 0;
      }
      const clock_t start = clock();
      for (int k = 0; k < 6000; ++k) screen_echo_played(e, x, n, rates[j]);
      const double ms = 1000. * (clock() - start) / CLOCKS_PER_SEC;
      printf("  %s %.2f", pass == 0 ? "quiet" : pass == 1 ? "playing" : "quiet again", ms);
    }
    puts("");
    screen_echo_free(e);
  }
}

#ifdef __linux__
// Counted page by page: /proc/self/statm can be a few hundred KB off on kernels before 6.16.
static long own_kb(void) {
  char line[256];
  long kb = -1;
  FILE *f = fopen("/proc/self/smaps_rollup", "r");
  assert(f);
  while (kb < 0 && fgets(line, sizeof line, f)) sscanf(line, "Anonymous: %ld", &kb);
  fclose(f);
  assert(kb >= 0);
  return kb;
}
// Every start of the iPhone app makes one, though most never share a screen: its 1.4 MB of buffers must not take
// memory before something is written in them. First of all here, while all memory is still new.
static void check_start(void) {
  own_kb();
  const long before = own_kb();
  ScreenEcho *e = screen_echo_new();
  assert(e);
  const long kb = own_kb() - before;
  printf("a new echo remover takes %ld KB\n", kb);
  assert(kb < 400);
  screen_echo_free(e);
}
#else
static void check_start(void) {}
#endif

int main(int argc, char **argv) {
  check_start();
  if (argc == 2 && !strcmp(argv[1], "--timing")) {
    playback_timing();
    return 0;
  }
  check_mix();
  check_viewer();
  check_moved();
  if (argc == 2 && !strcmp(argv[1], "--mix")) return 0;
  if (argc < 2) {
    fprintf(stderr, "usage: run_echo voice.raw [-v]\n");
    return 2;
  }
  const int verbose = argc > 2;
  FILE *file = fopen(argv[1], "rb");
  if (file == NULL) return 2;
  fseek(file, 0, SEEK_END);
  const int n = (int)(ftell(file) / 2) / kRate * kRate;
  fseek(file, 0, SEEK_SET);
  short *raw = malloc(sizeof(short) * (size_t)n);
  if (n < 30 * kRate || fread(raw, 2, (size_t)n, file) != (size_t)n) {
    fprintf(stderr, "at least 30 s of voice is needed\n");
    return 2;
  }
  fclose(file);
  // About -20 dB while talking, with some breath above what a 16 kHz recording has.
  float *voice = malloc(sizeof(float) * (size_t)n);
  double peak = 1;
  for (int i = 0; i < n; i++) peak = fmax(peak, abs(raw[i]));
  float level = 0;
  for (int i = 0; i < n; i++) {
    const float v = (float)(raw[i] / peak) * 0.4f * 32768;
    level += (fabsf(v) - level) * 0.002f;
    voice[i] = v + 0.15f * level * noise();
  }
  const Case cases[] = {
    {"a game about as loud as the voices", 0.7f, 1, 180, 48000, 0, 0, 0, 20},
    {"a loud game, quiet voices", 0.25f, 2, 180, 48000, 0, 0, 0, 12},
    {"nothing else playing", 0.7f, 0, 120, 48000, 0, 0, 0, 28},
    {"a long delay (900 ms)", 0.7f, 1, 900, 48000, 0, 0, 0, 20},
    {"a short delay (25 ms)", 0.7f, 1, 25, 48000, 0, 0, 0, 20},
    {"played at 32 kHz", 0.7f, 1, 180, 32000, 0, 0, 0, 18},
    {"played at 16 kHz", 0.7f, 1, 180, 16000, 0, 0, 0, 15},
    {"a piece goes missing at 20 s", 0.7f, 1, 180, 48000, 20, 0, 0, 20},
    {"the call stops playing at 20 s", 0.7f, 1, 180, 48000, 0, 20, 0, 20},
    {"twice as loud from 20 s", 0.35f, 1, 180, 48000, 0, 0, 20, 20},
    {"the voices aren't in the sound", 0, 1, 180, 48000, 0, 0, 0, 0},
    {"a 50 ppm playback clock offset", 0.7f, 1, 180, 48000, 0, 0, 0, 20, 50, 0},
    {"repeated missing audio packets", 0.7f, 1, 180, 48000, 0, 0, 0, 20, 0, 3},
  };
  int bad = 0;
  for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
    if (argc > 3 && atoi(argv[3]) != (int)i) continue; // only this case
    if (verbose) printf("%s\n", cases[i].name);
    bad |= run(&cases[i], voice, n, verbose);
  }
  free(raw);
  free(voice);
  return bad;
}
