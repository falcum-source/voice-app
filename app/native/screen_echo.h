// Takes the call's own sound out of a shared screen's sound (iPhone).
//
// iOS hands the screen extension everything the phone plays, and that includes the voices Destinova itself plays. Sent
// on with the screen's sound, everyone watching heard themselves (and each other twice), a moment late. iOS has no way
// to leave one app out, so the app takes its own sound out again: it knows exactly what it played.
//
//  1. What the call plays is kept (screen_echo_played, from the voice engine just before it's played).
//  2. Where that sits in the phone's sound isn't known: iOS hands it over some tenths of a second later. Both are
//     compared at 4 kHz (300 Hz to 1.4 kHz, where voices are) over the last second, for every delay up to 1.5 s, a
//     few delays per block so it costs little. A delay that clearly stands out, or that comes out on top twice in a
//     row, is taken.
//  3. At that delay a filter (256 taps around it, 5 ms) learns how the played sound comes back (its level, and what
//     iOS's resampling does to it) and takes it away: normalised LMS. Its steps start as large as the share of the
//     phone's sound that is the call (so a loud game isn't disturbed), and get smaller as it settles.
//  4. It is watched: if taking the filter's guess away leaves more sound than before (iOS dropped a piece, or the
//     sound moved to other headphones, and the delay changed), it lets go and looks again.
//  5. What the filter can't take out is turned down (residual echo suppression): in each 10 ms piece where its guess
//     of the call's sound is large next to what's left, the phone's sound is turned down, down to -26 dB when it's
//     nearly all the call's (a game about as loud as the voices dips about 7 dB while someone talks).
//  6. Until the filter has a delay and has learned for half a second, the phone's sound is turned down to -26 dB
//     while the call plays voices, so nothing gets through while it looks (the first seconds of sharing, and after
//     every fresh start). If it keeps looking without finding the call in the phone's sound (iOS left it out), it
//     stops turning it down: the voices aren't there.
// While nobody talks in the call, the phone's sound goes through untouched.
//
// Plain C (C11, for its atomics) on 16-bit values held as floats (as the voice engine's). The phone's sound is 48 kHz
// mono; what's played may be at any rate. One thread writes what's played, another cleans: no locks between them.
// Checked by test/run_echo.c.
#pragma once

#include <math.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

enum {
  SCREEN_ECHO_RATE = 48000,
  SCREEN_ECHO_PLAYED = 1 << 18, // played samples kept (5.4 s), a power of two
  SCREEN_ECHO_STEP = 12,        // the delay is looked for at 4 kHz
  SCREEN_ECHO_LOW = 1 << 15,    // 4 kHz samples of what's played kept (8 s), a power of two
  SCREEN_ECHO_WINDOW = 4096,    // 4 kHz samples compared (1 s)
  SCREEN_ECHO_BATCH = 8,       // adjacent correlations in dfn/src/screen_echo.rs
  SCREEN_ECHO_MIRROR = SCREEN_ECHO_WINDOW + SCREEN_ECHO_BATCH - 1,
  SCREEN_ECHO_LAGS = 6000,      // delays tried, 0.25 ms apart: up to 1.5 s
  SCREEN_ECHO_TAPS = 256,       // the filter, at 48 kHz
  SCREEN_ECHO_CENTER = 128,     // the tap the found delay sits on
  SCREEN_ECHO_BLOCK = 480,      // cleaned in pieces of at most 10 ms
};

// Sound quieter than this (about -50 dB) teaches the filter nothing.
#define SCREEN_ECHO_QUIET 100.0f
// A delay is taken when the two sounds match this well there, or this well twice in a row.
#define SCREEN_ECHO_SURE 0.2f
#define SCREEN_ECHO_TWICE 0.1f
// The lowest the phone's sound is turned down to while the call's voices are in it (-26 dB).
#define SCREEN_ECHO_FLOOR 0.05f
// How loud what the filter can't take out is taken to be, next to its guess (for step 5).
#define SCREEN_ECHO_RESIDUAL 0.1f
// Looks in a row that found no delay while the call played voices: then the voices aren't in the phone's sound.
#define SCREEN_ECHO_GIVE_UP 6

typedef struct {
  float b0, b1, b2, a1, a2;
} ScreenEchoBiquad;

// 300 Hz to 1.4 kHz, then every 12th sample.
typedef struct {
  float z[3][2];
  int count;
} ScreenEchoBand;

// Shared with Learning in dfn/src/screen_echo.rs.
typedef struct {
  double learned;              // samples learned from since the delay was taken
  double watchGain, watchPower; // change in power and guessed power over the last second of learning
  double blockGuess, blockOut; // last block's guess and residual energy (-1 if unavailable)
  float leftPower;             // residual power over the last 50 ms
  int watchCount;
} ScreenEchoLearning;

typedef struct {
  ScreenEchoBiquad band[3];

  // What the call played (written on the thread that plays).
  float *played;                  // SCREEN_ECHO_PLAYED samples at 48 kHz, a ring
  float *playedLow;               // 4 kHz ring with a mirrored prefix for windows spanning the end
  _Atomic uint64_t playedCount;   // 48 kHz samples written so far (set after them)
  _Atomic uint64_t playedLoudAt;  // the count when something was last heard in it
  uint64_t playedWritten;
  double playedPhase;
  float playedLast;
  ScreenEchoBand playedBand;

  // The phone's sound (on the thread that cleans).
  uint64_t seen;       // samples since the last fresh start
  int anchored;
  int64_t anchor;      // played count minus samples seen, when it started: the delay is counted back from there
  ScreenEchoBand band0;
  float low[SCREEN_ECHO_WINDOW]; // its last second at 4 kHz, a ring
  uint64_t lowCount;
  int64_t apart;       // how far the two counts have moved apart for a while (samples in a row)

  // Looking for the delay.
  int scanning;
  float scan[SCREEN_ECHO_WINDOW]; // the second being compared
  int64_t scanFirst;   // the played 4 kHz sample that goes with its first one, at no delay
  double scanEnergy;
  int scanLag;
  float scanBudget;
  int scanBest;
  float scanBestMatch;
  int lastBest;        // the last look's best delay (-1: none)
  float lastMatch;

  // Taking it out.
  int locked;
  int64_t delay;       // in 48 kHz samples
  float share;         // of the phone's sound that is the call's (0 to 1), as last measured
  float h[SCREEN_ECHO_TAPS];
  ScreenEchoLearning learning;
  int watchBad;
  float buf[SCREEN_ECHO_BLOCK + SCREEN_ECHO_TAPS];

  // Turning down what's left (steps 5 and 6).
  float gain;          // applied now (0 to 1), moves smoothly towards the target
  int emptyLooks;      // looks in a row that found nothing while voices were played

  // For tests and the performance report: since the last screen_echo_take_stats.
  float *gains;              // tests only (NULL in the app): the turn-down of each sample cleaned is written here
  int locks, letGo;
  double statIn, statOut;    // the phone's sound before and after, while the call played voices (sums of squares)
  uint64_t statVoiced;       // samples cleaned while the call played voices
  uint64_t statTurnedDown;   // of those, turned down by more than 6 dB
  uint64_t statSeen;         // samples cleaned in all
} ScreenEcho;

static ScreenEchoBiquad screen_echo_biquad(int highPass, double hz, double q) {
  const double w = 2 * 3.14159265358979323846 * hz / SCREEN_ECHO_RATE, cw = cos(w), alpha = sin(w) / (2 * q);
  const double a0 = 1 + alpha;
  ScreenEchoBiquad f;
  if (highPass) {
    f.b0 = (float)((1 + cw) / 2 / a0);
    f.b1 = (float)(-(1 + cw) / a0);
  } else {
    f.b0 = (float)((1 - cw) / 2 / a0);
    f.b1 = (float)((1 - cw) / a0);
  }
  f.b2 = f.b0;
  f.a1 = (float)(-2 * cw / a0);
  f.a2 = (float)((1 - alpha) / a0);
  return f;
}

// True when a 4 kHz sample is ready in [out].
static inline int screen_echo_band(const ScreenEchoBiquad *f, ScreenEchoBand *s, float x, float *out) {
  for (int k = 0; k < 3; k++) {
    const float y = f[k].b0 * x + s->z[k][0];
    s->z[k][0] = f[k].b1 * x - f[k].a1 * y + s->z[k][1];
    s->z[k][1] = f[k].b2 * x - f[k].a2 * y;
    x = y;
  }
  if (++s->count < SCREEN_ECHO_STEP) return 0;
  s->count = 0;
  // Only the delay detector uses this 4 kHz copy. Silence leaves subnormal
  // filter tails that otherwise get multiplied thousands of times per scan.
  *out = fabsf(x) < 1e-20f ? 0 : x;
  return 1;
}

static inline float screen_echo_dot(const float *a, const float *b, int n) {
  float s0 = 0, s1 = 0, s2 = 0, s3 = 0;
  int i = 0;
  for (; i + 4 <= n; i += 4) {
    s0 += a[i] * b[i];
    s1 += a[i + 1] * b[i + 1];
    s2 += a[i + 2] * b[i + 2];
    s3 += a[i + 3] * b[i + 3];
  }
  for (; i < n; i++) s0 += a[i] * b[i];
  return (s0 + s1) + (s2 + s3);
}

static inline int64_t screen_echo_floor(int64_t a, int64_t b) {
  int64_t q = a / b;
  if ((a % b != 0) && ((a < 0) != (b < 0))) q--;
  return q;
}

/// Starts looking afresh: the phone's sound that comes next doesn't follow on from what came before (sharing just
/// started, or a piece is missing).
static void screen_echo_restart(ScreenEcho *e) {
  e->seen = 0;
  e->anchored = 0;
  e->anchor = 0;
  memset(&e->band0, 0, sizeof(e->band0));
  memset(e->low, 0, sizeof(e->low));
  e->lowCount = 0;
  e->apart = 0;
  e->scanning = 0;
  e->scanBudget = 0;
  e->lastBest = -1;
  e->lastMatch = 0;
  e->locked = 0;
  e->delay = 0;
  e->learning.learned = 0;
  e->learning.leftPower = 0;
  e->learning.watchGain = e->learning.watchPower = 0;
  e->learning.watchCount = e->watchBad = 0;
  memset(e->h, 0, sizeof(e->h));
  e->gain = 1;
  e->emptyLooks = 0;
  e->learning.blockGuess = e->learning.blockOut = -1;
}

/// NULL if there's no memory for it.
static ScreenEcho *screen_echo_new(void) {
  ScreenEcho *e = (ScreenEcho *)calloc(1, sizeof(ScreenEcho));
  if (e == NULL) return NULL;
  e->played = (float *)calloc(SCREEN_ECHO_PLAYED, sizeof(float));
  e->playedLow = (float *)calloc(SCREEN_ECHO_LOW + SCREEN_ECHO_MIRROR, sizeof(float));
  if (e->played == NULL || e->playedLow == NULL) {
    free(e->played);
    free(e->playedLow);
    free(e);
    return NULL;
  }
  e->band[0] = screen_echo_biquad(1, 300, 0.7071);
  e->band[1] = screen_echo_biquad(0, 1400, 0.5412);
  e->band[2] = screen_echo_biquad(0, 1400, 1.3066);
  atomic_init(&e->playedCount, 0);
  atomic_init(&e->playedLoudAt, 0);
  screen_echo_restart(e);
  return e;
}

static void screen_echo_free(ScreenEcho *e) {
  if (e == NULL) return;
  free(e->played);
  free(e->playedLow);
  free(e);
}

/// What the call is about to play: [n] samples of one channel at [rate] Hz. From the thread that plays.
static void screen_echo_played(ScreenEcho *e, const float *x, int n, int rate) {
  if (n <= 0 || rate <= 0) return;
  uint64_t w = e->playedWritten;
  uint64_t loudAt = 0;
  int loud = 0;
  // To 48 kHz (straight lines between samples).
  const double step = (double)rate / SCREEN_ECHO_RATE;
  double t = e->playedPhase;
  while (t < (double)n) {
    const int i = (int)t;
    const float f = (float)(t - (double)i);
    const float a = i == 0 ? e->playedLast : x[i - 1];
    const float v = a + (x[i] - a) * f;
    e->played[w & (SCREEN_ECHO_PLAYED - 1)] = v;
    float low;
    if (screen_echo_band(e->band, &e->playedBand, v, &low)) {
      const uint64_t q = (w / SCREEN_ECHO_STEP) & (SCREEN_ECHO_LOW - 1);
      e->playedLow[q] = low;
      if (q < SCREEN_ECHO_MIRROR) e->playedLow[q + SCREEN_ECHO_LOW] = low;
      if (fabsf(low) > SCREEN_ECHO_QUIET) {
        loud = 1;
        loudAt = w;
      }
    }
    w++;
    t += step;
  }
  e->playedPhase = t - (double)n;
  e->playedLast = x[n - 1];
  e->playedWritten = w;
  if (loud) atomic_store_explicit(&e->playedLoudAt, loudAt, memory_order_relaxed);
  // The samples first, then the count that says they're there.
  atomic_store_explicit(&e->playedCount, w, memory_order_release);
}

// A delay was found: [lag] steps of 0.25 ms, where the two sounds match by [match] (0 to 1).
static void screen_echo_found(ScreenEcho *e, int lag, float match) {
  const int64_t rest = e->anchor - SCREEN_ECHO_STEP * screen_echo_floor(e->anchor, SCREEN_ECHO_STEP);
  const int64_t delay = (int64_t)lag * SCREEN_ECHO_STEP + rest;
  const float share = fminf(1.0f, match * match);
  if (e->locked) {
    const int64_t moved = delay - e->delay;
    if (moved > -SCREEN_ECHO_TAPS * 3 / 8 && moved < SCREEN_ECHO_TAPS * 3 / 8) {
      // The same delay: only how much of the sound is the call's is new.
      e->share = 0.5f * e->share + 0.5f * share;
      return;
    }
  }
  e->locked = 1;
  e->emptyLooks = 0;
  e->delay = delay;
  e->share = share;
  e->learning.learned = 0;
  e->learning.watchGain = e->learning.watchPower = 0;
  e->learning.watchCount = e->watchBad = 0;
  memset(e->h, 0, sizeof(e->h));
  e->locks++;
}

#ifdef DESTINOVA_RUST_ECHO
_Static_assert(SCREEN_ECHO_BATCH == 8 && SCREEN_ECHO_WINDOW == 4096, "Rust echo window layout");
_Static_assert(SCREEN_ECHO_TAPS == 256 && sizeof(ScreenEchoLearning) == 48, "Rust echo filter layout");
extern int screen_echo_adapt_rs(ScreenEchoLearning *state, float *h, const float *buf, float *samples,
                                size_t n, float top, float bottom, float quiet);
extern void screen_echo_dots_rs(const float *scan, const float *played, float *out);
#endif

// A few more delays of the look that's going on, or the start of a new one.
static void screen_echo_look(ScreenEcho *e, uint64_t played, int n) {
  if (!e->scanning) {
    if (e->lowCount < SCREEN_ECHO_WINDOW) return;
    // Nothing was played in the stretch that would be compared: nothing to find.
    const uint64_t loudAt = atomic_load_explicit(&e->playedLoudAt, memory_order_relaxed);
    const uint64_t back = (uint64_t)(SCREEN_ECHO_LAGS + SCREEN_ECHO_WINDOW + SCREEN_ECHO_WINDOW / 2) * SCREEN_ECHO_STEP;
    if (loudAt == 0 || played > loudAt + back) return;
    double energy = 0;
    for (int i = 0; i < SCREEN_ECHO_WINDOW; i++) {
      const float v = e->low[(e->lowCount + (uint64_t)i) & (SCREEN_ECHO_WINDOW - 1)];
      e->scan[i] = v;
      energy += (double)v * v;
    }
    if (energy < (double)SCREEN_ECHO_WINDOW * 10 * 10) return; // the phone plays nothing
    e->scanEnergy = energy;
    e->scanFirst = (int64_t)(e->lowCount - SCREEN_ECHO_WINDOW) + screen_echo_floor(e->anchor, SCREEN_ECHO_STEP);
    // Not enough kept of what was played to try every delay (the app has only just started): a wrong one could win.
    if (e->scanFirst < SCREEN_ECHO_LAGS) return;
    e->scanLag = 0;
    e->scanBest = -1;
    e->scanBestMatch = 0;
    e->scanning = 1;
  }
  e->scanBudget += n * (48.0f / SCREEN_ECHO_BLOCK);
  int todo = (int)e->scanBudget;
  e->scanBudget -= (float)todo;
  const int64_t have = (int64_t)(played / SCREEN_ECHO_STEP);
#ifdef DESTINOVA_RUST_ECHO
  float dots[SCREEN_ECHO_BATCH];
  int batch = -SCREEN_ECHO_BATCH;
#endif
  double energy = -1; // of what was played, over the stretch compared at this delay
  for (; todo > 0 && e->scanLag < SCREEN_ECHO_LAGS; todo--, e->scanLag++) {
    const int64_t first = e->scanFirst - e->scanLag;
    // Not played yet, or already gone from what's kept.
    if (first < 0 || first + SCREEN_ECHO_WINDOW > have || first < have - (SCREEN_ECHO_LOW - 64)) {
      energy = -1;
      continue;
    }
    const float *p = e->playedLow + ((uint64_t)first & (SCREEN_ECHO_LOW - 1));
    if (energy < 0) {
      energy = 0;
      for (int i = 0; i < SCREEN_ECHO_WINDOW; i++) energy += (double)p[i] * p[i];
    } else {
      // One step earlier: one sample comes in at the front, one goes at the back.
      energy += (double)p[0] * p[0] - (double)p[SCREEN_ECHO_WINDOW] * p[SCREEN_ECHO_WINDOW];
      if (energy < 0) energy = 0;
    }
    if (energy < (double)SCREEN_ECHO_WINDOW * 30 * 30) continue; // nobody talked then
    float dot;
#ifdef DESTINOVA_RUST_ECHO
    // Delays increase as the playback offset decreases. Only read an entire
    // batch if even the earliest window is within the retained history.
    if (e->scanLag >= batch + SCREEN_ECHO_BATCH && todo >= SCREEN_ECHO_BATCH &&
        e->scanLag + SCREEN_ECHO_BATCH <= SCREEN_ECHO_LAGS) {
      const int64_t earliest = first - (SCREEN_ECHO_BATCH - 1);
      if (earliest >= 0 && earliest >= have - (SCREEN_ECHO_LOW - 64)) {
        batch = e->scanLag;
        screen_echo_dots_rs(e->scan, e->playedLow + ((uint64_t)earliest & (SCREEN_ECHO_LOW - 1)), dots);
      }
    }
    if (e->scanLag < batch + SCREEN_ECHO_BATCH) {
      dot = dots[e->scanLag - batch];
    } else
#endif
    {
      dot = screen_echo_dot(e->scan, p, SCREEN_ECHO_WINDOW);
    }
    const float match = fabsf(dot) / (float)sqrt(e->scanEnergy * energy);
    if (match > e->scanBestMatch) {
      e->scanBestMatch = match;
      e->scanBest = e->scanLag;
    }
  }
  if (e->scanLag < SCREEN_ECHO_LAGS) return;
  e->scanning = 0;
  if (e->scanBest < 0) return;
  if (e->scanBestMatch < SCREEN_ECHO_TWICE) e->emptyLooks++;
  const int sameAsLast = e->lastBest >= 0 && abs(e->scanBest - e->lastBest) <= 4;
  if (e->scanBestMatch >= SCREEN_ECHO_SURE ||
      (sameAsLast && e->scanBestMatch >= SCREEN_ECHO_TWICE && e->lastMatch >= SCREEN_ECHO_TWICE)) {
    screen_echo_found(e, e->scanBest, e->scanBestMatch);
  }
  e->lastBest = e->scanBest;
  e->lastMatch = e->scanBestMatch;
}

static void screen_echo_let_go(ScreenEcho *e) {
  e->locked = 0;
  e->learning.learned = 0;
  e->learning.watchGain = e->learning.watchPower = 0;
  e->learning.watchCount = e->watchBad = 0;
  memset(e->h, 0, sizeof(e->h));
  e->letGo++;
}

// Takes what was played out of [n] samples (at most SCREEN_ECHO_BLOCK), in place.
static void screen_echo_take(ScreenEcho *e, uint64_t played, float *x, int n) {
  // The played samples this piece needs: buf[i + t] goes with sample i at tap t.
  const int64_t first = (int64_t)e->seen + e->anchor - e->delay - SCREEN_ECHO_CENTER;
  const int need = n + SCREEN_ECHO_TAPS;
  if (first < 0 || first + need > (int64_t)played || first < (int64_t)played - (SCREEN_ECHO_PLAYED - 4096)) return;
  const uint64_t at = (uint64_t)first & (SCREEN_ECHO_PLAYED - 1);
  const int whole = (int)(SCREEN_ECHO_PLAYED - at) < need ? (int)(SCREEN_ECHO_PLAYED - at) : need;
  memcpy(e->buf, e->played + at, sizeof(float) * (size_t)whole);
  if (whole < need) memcpy(e->buf + whole, e->played, sizeof(float) * (size_t)(need - whole));

  const float *buf = e->buf;
  float *h = e->h;
  const float quiet = SCREEN_ECHO_TAPS * SCREEN_ECHO_QUIET * SCREEN_ECHO_QUIET;
  // The steps: as large as the call's share of the phone's sound at first, smaller as it settles.
  const float top = fminf(0.3f, fmaxf(0.02f, e->share));
  const float bottom = fminf(0.001f, fmaxf(0.0003f, 0.006f * e->share));
#ifdef DESTINOVA_RUST_ECHO
  if (!screen_echo_adapt_rs(&e->learning, h, buf, x, (size_t)n, top, bottom, quiet)) {
    screen_echo_let_go(e);
    return;
  }
#else
  double guessSum = 0, outSum = 0;
  float power = screen_echo_dot(buf, buf, SCREEN_ECHO_TAPS);
  for (int i = 0; i < n; i++) {
    const float guess = screen_echo_dot(h, buf + i, SCREEN_ECHO_TAPS);
    const float in = x[i];
    float out = in - guess;
    if (!isfinite(out)) {
      screen_echo_let_go(e);
      return;
    }
    if (power > quiet) {
      const double settle = 2.0 * SCREEN_ECHO_TAPS / (e->learning.learned + 1);
      const float mu = settle > top ? top : settle < bottom ? bottom : (float)settle;
      // Against how loud what was played is, and how loud the rest of the phone's sound is: quiet voices under a
      // loud game teach it little, or the game would shake the filter.
      const float g = mu * out / (power + 2 * SCREEN_ECHO_TAPS * e->learning.leftPower + quiet * 0.25f);
      const float *b = buf + i;
      for (int t = 0; t < SCREEN_ECHO_TAPS; t++) h[t] += g * b[t];
      e->learning.learned += 1;
      e->learning.watchGain += (double)guess * (guess - 2 * in);
      e->learning.watchPower += (double)guess * guess;
      e->learning.watchCount++;
    }
    x[i] = out;
    guessSum += (double)guess * guess;
    outSum += (double)out * out;
    e->learning.leftPower += (out * out - e->learning.leftPower) * (1.0f / 2400);
    power += buf[i + SCREEN_ECHO_TAPS] * buf[i + SCREEN_ECHO_TAPS] - buf[i] * buf[i];
    if (power < 0) power = 0;
  }
  e->learning.blockGuess = guessSum;
  e->learning.blockOut = outSum;
#endif

  if (e->learning.watchCount < SCREEN_ECHO_RATE) return;
  // A second it learned from. Taking a right guess away leaves less sound (watchGain is minus the guess's power);
  // a guess that has nothing to do with the sound leaves more (plus its power).
  const double gain = e->learning.watchGain, guessed = e->learning.watchPower;
  e->learning.watchGain = e->learning.watchPower = 0;
  e->learning.watchCount = 0;
  if (guessed <= 0) return;
  if (gain > 0.5 * guessed || (gain > 0 && e->watchBad > 0)) {
    screen_echo_let_go(e);
    return;
  }
  e->watchBad = gain > 0;
  // The guess is well short of what's there (it comes back louder than it did): it learns in large steps again.
  if (-gain > 1.6 * guessed) e->learning.learned = 0;
  // What comes back has moved towards an end of the filter: the filter moves along.
  int peak = SCREEN_ECHO_CENTER;
  float most = 0;
  for (int t = 0; t < SCREEN_ECHO_TAPS; t++) {
    if (fabsf(h[t]) > most) {
      most = fabsf(h[t]);
      peak = t;
    }
  }
  const int move = SCREEN_ECHO_CENTER - peak; // taps move up by this
  if (most > 0.02f && (move > 48 || move < -48)) {
    if (move > 0) {
      memmove(h + move, h, sizeof(float) * (size_t)(SCREEN_ECHO_TAPS - move));
      memset(h, 0, sizeof(float) * (size_t)move);
    } else {
      memmove(h, h - move, sizeof(float) * (size_t)(SCREEN_ECHO_TAPS + move));
      memset(h + SCREEN_ECHO_TAPS + move, 0, sizeof(float) * (size_t)(-move));
    }
    // Tap t goes with the played sample at (sample + anchor - delay + t - center): the same sample, [move] taps up.
    e->delay += move;
  }
}

// Steps 5 and 6: turns down what the filter left of the call's sound, in [n] samples (a piece), in place. [before]: the
// piece as it came (sum of squares).
static void screen_echo_turn_down(ScreenEcho *e, uint64_t played, float *x, int n, double before) {
  // The call played voices in the last 1.75 s (the longest delay looked for, and a little more).
  const uint64_t loudAt = atomic_load_explicit(&e->playedLoudAt, memory_order_relaxed);
  const uint64_t span = (uint64_t)(SCREEN_ECHO_LAGS * SCREEN_ECHO_STEP) + SCREEN_ECHO_RATE / 4;
  const int voiced = loudAt != 0 && played <= loudAt + span;
  float target = 1;
  if (voiced) {
    const int settled = e->locked && e->learning.learned >= SCREEN_ECHO_RATE / 2;
    if (settled && e->learning.blockGuess >= 0) {
      // Large next to what's left: what's left is mostly the call's sound the filter didn't get.
      const double left = e->learning.blockOut, guess = SCREEN_ECHO_RESIDUAL * e->learning.blockGuess;
      const double share = left + guess > 0 ? left / (left + guess) : 1;
      target = (float)(share * share);
    } else if (!e->locked && e->emptyLooks < SCREEN_ECHO_GIVE_UP) {
      target = 0; // still looking: nothing of the call's voices gets through meanwhile
    } else if (e->locked) {
      target = 0; // just found: the filter is still learning
    }
    if (target < SCREEN_ECHO_FLOOR) target = SCREEN_ECHO_FLOOR;
    e->statVoiced += (uint64_t)n;
    e->statIn += before;
  }
  // Down quickly (5 ms), back up slowly (150 ms).
  const float down = 1.0f / 240, up = 1.0f / 7200;
  float g = e->gain;
  double after = 0;
  for (int i = 0; i < n; i++) {
    g += (target - g) * (target < g ? down : up);
    x[i] *= g;
    after += (double)x[i] * x[i];
    if (e->gains != NULL) e->gains[i] = g;
  }
  if (e->gains != NULL) e->gains += n;
  e->gain = g;
  e->statSeen += (uint64_t)n;
  if (voiced) {
    e->statOut += after;
    if (g < 0.5f) e->statTurnedDown += (uint64_t)n;
  }
}

/// Takes the call's sound out of the phone's sound: the next [n] samples (48 kHz), in place, following on from the
/// last ones given. From one thread.
static void screen_echo_clean(ScreenEcho *e, float *x, int n) {
  if (n <= 0) return;
  const uint64_t played = atomic_load_explicit(&e->playedCount, memory_order_acquire);
  if (!e->anchored) {
    e->anchor = (int64_t)played - (int64_t)(e->seen + (uint64_t)n);
    e->anchored = 1;
  }
  while (n > 0) {
    const int m = n < SCREEN_ECHO_BLOCK ? n : SCREEN_ECHO_BLOCK;
    // As it came, for finding the delay.
    for (int i = 0; i < m; i++) {
      float low;
      if (screen_echo_band(e->band, &e->band0, x[i], &low)) {
        e->low[e->lowCount & (SCREEN_ECHO_WINDOW - 1)] = low;
        e->lowCount++;
      }
    }
    double before = 0;
    for (int i = 0; i < m; i++) before += (double)x[i] * x[i];
    e->learning.blockGuess = e->learning.blockOut = -1;
    if (e->locked) screen_echo_take(e, played, x, m);
    screen_echo_turn_down(e, played, x, m, before);
    e->seen += (uint64_t)m;
    screen_echo_look(e, played, m);
    x += m;
    n -= m;
  }
  // The two counts run at the same speed. Apart by more than 150 ms for a second: one of them stood still (the call
  // stopped playing for a while, or the phone's sound stopped coming), and the delay is no longer what it was.
  const int64_t apart = (int64_t)played - (int64_t)e->seen - e->anchor;
  if (apart > SCREEN_ECHO_RATE * 3 / 20 || apart < -SCREEN_ECHO_RATE * 3 / 20) {
    e->apart += 1;
  } else {
    e->apart = 0;
  }
}

/// True when the two sounds have moved apart for a while: the caller starts afresh (screen_echo_restart) with the
/// phone's newest sound. [calls]: how many screen_echo_clean calls in a row count as a while (the phone's sound
/// comes in about 43 pieces a second).
static int screen_echo_apart(const ScreenEcho *e, int calls) {
  return e->apart >= calls;
}

/// For the performance report: what happened since the last call (from the thread that cleans, or under its lock).
typedef struct {
  int locked;          // a delay is in use
  double delayMs;      // that delay (counted from when the call handed its sound over)
  double downDb;       // how far the call's voices were brought down while it played them (0: nothing to measure)
  double turnedDown;   // share of that time the phone's sound was turned down (steps 5 and 6), 0 to 1
  double voiced;       // share of the time the call played voices, 0 to 1
  int locks, letGo;    // delays taken and let go, since sharing started
  int gaveUp;          // looked and didn't find the call's voices in the phone's sound
} ScreenEchoStats;

static ScreenEchoStats screen_echo_take_stats(ScreenEcho *e) {
  ScreenEchoStats s;
  s.locked = e->locked;
  s.delayMs = e->locked ? (double)e->delay * 1000 / SCREEN_ECHO_RATE : 0;
  s.downDb = e->statIn > 0 && e->statOut > 0 ? 10 * log10(e->statIn / e->statOut) : 0;
  s.turnedDown = e->statVoiced > 0 ? (double)e->statTurnedDown / (double)e->statVoiced : 0;
  s.voiced = e->statSeen > 0 ? (double)e->statVoiced / (double)e->statSeen : 0;
  s.locks = e->locks;
  s.letGo = e->letGo;
  s.gaveUp = !e->locked && e->emptyLooks >= SCREEN_ECHO_GIVE_UP;
  e->statIn = e->statOut = 0;
  e->statVoiced = e->statTurnedDown = e->statSeen = 0;
  return s;
}
