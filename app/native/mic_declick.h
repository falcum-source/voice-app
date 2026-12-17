// Takes clicks and taps out of the microphone: button presses, a nail or finger tapping the screen, the phone being
// set down on a table. RNNoise (mic_denoise.h) smears these over its 10 ms frames and lets part of them through, so
// this runs before it.
//
// A click is a burst of high sound (above 3 kHz) that is much louder than anything in the 20 ms before it, and that
// dies away within 3 ms and doesn't come back in the 9 ms after. A voice has bursts too (one per beat of the vocal
// cords, every 2 to 12 ms), but they repeat, and the start of a word stays; neither counts. The sound is held back
// 15 ms so a click is known before it's heard, and turned down from just before it starts to a little after it ends:
//  * between words: almost to silence (-30 dB), until the knock under it (the low part of a tap, which can last
//    longer) has died down too, up to 40 ms;
//  * while you talk: also take the level of the voice around the tap into account, so a vowel with very little
//    high sound isn't cut just because a tap sticks out above 3 kHz.
// A finger on the screen or a button just pressed (the caller says so) makes it quicker to call something a click.
//
// Operates on 16-bit values held as floats (as the voice engine's); any rate from 8 to 96 kHz, any block size.
#pragma once

#include <math.h>
#include <string.h>

#ifdef __cplusplus
extern "C" {
#endif

enum {
  MIC_DECLICK_RING = 2048,   // a power of two, more than the hold-back plus 2 ms at 96 kHz
  MIC_DECLICK_AHEAD_MS = 15, // how long the sound is held back
  MIC_DECLICK_BEFORE = 20,   // ms looked back at: a click is much louder than anything in them
  MIC_DECLICK_WATCH = 12,    // ms watched after a sudden burst: it must die away and not come back
  MIC_DECLICK_PAST = 32,     // ms of levels kept (a power of two)
};

typedef struct {
  int rate;
  int step;  // samples in 1 ms, how often it looks for a click
  int ahead; // samples held back
  // The 3 kHz high-pass (two in a row) the clicks are found in.
  double b0, b1, b2, a1, a2;
  double hp[2][4];
  double sum; // high sound in this millisecond so far
  int count;
  double past[MIC_DECLICK_PAST]; // each millisecond's level of high sound (energy per sample)
  double full[MIC_DECLICK_PAST]; // and of all the sound
  double fullSum;
  unsigned ms;                   // milliseconds seen
  int watching;                  // a sudden burst is being watched (ms since it came up, from 1); 0: none
  double peak;                   // its loudest millisecond (in its first 3)
  double after;                  // the loudest after it (from its 4th ms on)
  double before;                 // the loudest in the 20 ms before it
  double fullBefore;             // the same of all the sound
  int ducking;                   // ms still turned down from now on (between words, until the knock has died down)
  float duckGain;
  double duckFloor;              // all the sound back under this: the knock has died down
  float gain;                    // turned down by now (follows the targets smoothly)
  float down, up;
  unsigned w; // samples written
  float x[MIC_DECLICK_RING];
  float target[MIC_DECLICK_RING];
  int clicks; // clicks taken out so far (for tests)
} MicDeclick;

static inline void mic_declick_init(MicDeclick *d, int rate) {
  memset(d, 0, sizeof(*d));
  if (rate < 8000) rate = 8000;
  if (rate > 96000) rate = 96000;
  d->rate = rate;
  d->step = rate / 1000;
  d->ahead = d->step * MIC_DECLICK_AHEAD_MS;
  double f = 3000;
  if (f > rate * 0.4) f = rate * 0.4;
  const double w = 2 * 3.14159265358979 * f / rate, cw = cos(w), alpha = sin(w) / (2 * 0.70710678);
  const double a0 = 1 + alpha;
  d->b0 = (1 + cw) / 2 / a0;
  d->b1 = -(1 + cw) / a0;
  d->b2 = d->b0;
  d->a1 = -2 * cw / a0;
  d->a2 = (1 - alpha) / a0;
  d->gain = 1;
  d->down = 1 - expf(-1 / (0.0003f * rate)); // 0.3 ms down
  d->up = 1 - expf(-1 / (0.003f * rate));    // 3 ms back up
  for (int i = 0; i < MIC_DECLICK_RING; i++) d->target[i] = 1;
}

// Keep the C implementation as the reference and for builds without Rust.
#if defined(DESTINOVA_DFN) || defined(DESTINOVA_RUST_CHAIN)
void mic_declick_rs_process(MicDeclick *d, float *x, int n, int voice, int touch);
#define mic_declick_process mic_declick_rs_process
#else
static inline double mic_declick_hp(MicDeclick *d, int stage, double x) {
  double *s = d->hp[stage];
  const double y = d->b0 * x + d->b1 * s[0] + d->b2 * s[1] - d->a1 * s[2] - d->a2 * s[3];
  s[1] = s[0], s[0] = x, s[3] = s[2], s[2] = y;
  return y;
}

/// Turns down to [g] the samples written from [from] ms ago up to [to] ms ago (0 <= to < from).
static inline void mic_declick_mark(MicDeclick *d, int from, int to, float g) {
  for (int k = to * d->step + 1; k <= from * d->step; k++) {
    float *t = &d->target[(d->w - k) & (MIC_DECLICK_RING - 1)];
    if (g < *t) *t = g;
  }
}

/// One millisecond's level of high sound [e]: looks for a click.
static inline void mic_declick_level(MicDeclick *d, double e, double full, int voice, int touch) {
  const unsigned mask = MIC_DECLICK_PAST - 1;
  // Something to find a click above: at least about -70 dB of high sound.
  const double floor = 32768.0 * 32768.0 * 1e-7;
  const double speech = 32768.0 * 32768.0 * 1e-4; // -40 dBFS
  // A new syllable can start before the low knock has faded.
  if (d->ducking > 0 && (full < d->duckFloor || full > speech || --d->ducking == 0)) d->ducking = 0;
  if (d->watching > 0) {
    d->watching++;
    if (d->watching <= 3) {
      if (e > d->peak) d->peak = e;
    } else if (e > d->after) {
      d->after = e;
    }
    if (d->after > d->peak / 6) {
      d->watching = 0; // comes back or stays (a voice): not a click
    } else if (d->watching > MIC_DECLICK_WATCH) {
      // Compare the burst with 8 ms before and the last 5 ms after it.
      // All of this is already in the 15 ms delay line.
      const unsigned start = d->ms - (unsigned)d->watching + 1;
      double before = 0, burst = 0, nearby = full;
      for (int k = 1; k <= 8; k++) before = fmax(before, d->full[(start - k) & mask]);
      for (int k = 0; k < 3; k++) burst = fmax(burst, d->full[(start + k) & mask]);
      for (int k = 1; k <= 4; k++) nearby = fmax(nearby, d->full[(d->ms - k) & mask]);
      // A quiet consonant or a rising vowel can precede voice detection.
      // A physical touch supplies independent evidence of a tap.
      const int word = nearby > 4 * before && burst < 100 * nearby;
      const int span = d->watching;
      if (!touch && word) {
        // A button can click just before a word. Only trim its first
        // 3 ms if it has both a low knock and a fast-fading high crack.
        // Leave fricatives and the following vowel at full level.
        const double early = fmax(d->full[(start + 2) & mask], d->full[(start + 3) & mask]);
        double decay = 0, highTail = 0;
        for (int k = 4; k <= 7; k++) decay = fmax(decay, d->full[(start + k) & mask]);
        for (int k = 5; k <= 7; k++) highTail = fmax(highTail, d->past[(start + k) & mask]);
        if (d->peak >= speech * 4 && burst >= 2 * d->peak && d->peak > highTail * 400 &&
            burst > 1000 * before && burst >= 4 * nearby && burst > 6.3 * early && burst > 25 * decay) {
          mic_declick_mark(d, span + 1, span - 3, 0.2f);
          d->clicks++;
        }
      } else if (touch || d->peak >= speech) {
        if (!voice && nearby <= speech) {
          mic_declick_mark(d, span + 1, 0, 0.03f);
          if (full > d->fullBefore * 2) {
            d->ducking = 40 - span;
            d->duckGain = 0.03f;
            d->duckFloor = d->fullBefore * 2;
          }
        } else if (d->peak >= speech && burst > 100 * fmax(before, nearby)) {
          // A click 20 dB over both sides in a brief gap between words.
          mic_declick_mark(d, span + 1, span - 12, 0.05f);
        } else {
          // During speech protect the full voice, including the vowel
          // after a tap, even if the voice detector is still catching up.
          const float gain = voice ? fmaxf(0.1f, (float)sqrt(d->before * 4 / d->peak)) : 0.03f;
          const float limit = (float)sqrt(0.5 * fmax(d->fullBefore, nearby) / d->peak);
          mic_declick_mark(d, span + 1, span - 4, fminf(1, fmaxf(gain, limit)));
        }
        d->clicks++;
      }
      d->watching = 0;
    }
  } else {
    double before = floor, fullBefore = floor;
    for (int k = 1; k <= MIC_DECLICK_BEFORE && (unsigned)k <= d->ms; k++) {
      const double p = d->past[(d->ms - k) & mask], f = d->full[(d->ms - k) & mask];
      if (p > before) before = p;
      if (f > fullBefore) fullBefore = f;
    }
    // How far over the 20 ms before: 12 dB, 8 dB with a finger on the screen.
    if (d->ms > MIC_DECLICK_BEFORE && e > before * (touch ? 6.3 : 16)) {
      d->watching = 1;
      d->peak = e;
      d->after = 0;
      d->before = before;
      d->fullBefore = fullBefore;
    }
  }
  d->past[d->ms & mask] = e;
  d->full[d->ms & mask] = full;
  d->ms++;
}

/// Cleans [n] samples in place (they come out 15 ms later). [voice]: you're talking (RNNoise's guess, kept up for a
/// moment after). [touch]: a finger is on the screen or a button was just pressed.
static inline void mic_declick_process(MicDeclick *d, float *x, int n, int voice, int touch) {
  const unsigned mask = MIC_DECLICK_RING - 1;
  for (int i = 0; i < n; i++) {
    const float in = x[i];
    const double h = mic_declick_hp(d, 1, mic_declick_hp(d, 0, in));
    d->x[d->w & mask] = in;
    d->target[d->w & mask] = d->ducking > 0 ? d->duckGain : 1;
    d->w++;
    d->sum += h * h;
    d->fullSum += (double)in * in;
    if (++d->count == d->step) {
      mic_declick_level(d, d->sum / d->count, d->fullSum / d->count, voice, touch);
      // Avoid subnormal arithmetic during long stretches of digital silence.
      if (in == 0) {
        int quiet = 1;
        for (int j = 0; j < 2; j++)
          for (int k = 0; k < 4; k++)
            if (!(fabs(d->hp[j][k]) < 1e-100)) quiet = 0;
        if (quiet) memset(d->hp, 0, sizeof(d->hp));
      }
      d->sum = 0;
      d->fullSum = 0;
      d->count = 0;
    }
    // Out: the sample from 15 ms ago, turned down as marked.
    const unsigned r = (d->w - 1 - d->ahead) & mask;
    const float t = d->target[r];
    d->gain += (t - d->gain) * (t < d->gain ? d->down : d->up);
    // The delay line starts zeroed. Checking w here would mute audio on unsigned wrap.
    x[i] = d->x[r] * d->gain;
  }
}

#endif

#ifdef __cplusplus
}
#endif
