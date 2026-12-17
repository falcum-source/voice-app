// The same speech gate runs on Android, Windows and iOS. Use the denoiser's
// speech lookahead and a history of energies, without buffering another frame.
#pragma once

#include <math.h>
#include <string.h>

#include "mic_filters.h"
#include "mic_startup.h"

enum { MIC_GATE_HOLD_BLOCKS = 30, MIC_GATE_RELEARN_BLOCKS = 40 };

typedef struct {
  double all, upper, voice;
} MicBands;

typedef struct {
  // Newest first. On iOS the private RNNoise check can be five blocks behind.
  MicBands input[5];
  MicFilter low, high, upperIn, upperOut;
  int frames, afterChime, above, hold, residual, speech, upperSurvived, varied, steady, silent, fallback;
  float confidence, gain, attack, release;
} MicGate;

static inline void mic_gate_init(MicGate *g, float rate) {
  memset(g, 0, sizeof(*g));
  g->low = mic_filter_make(1, 200, rate);
  // A low pass exactly at Nyquist would be unstable on an 8 kHz headset.
  g->high = mic_filter_make(0, fmin(4000, 0.45 * rate), rate);
  g->upperIn = g->upperOut = mic_filter_make(1, 1000, rate);
  g->attack = 1 - expf(-1 / (0.003f * rate));
  g->release = 1 - expf(-1 / (0.06f * rate));
}

static inline double mic_gate_energy(const float *x, int n) {
  double sum = 0;
  for (int i = 0; i < n; i++) sum += (double)x[i] * x[i];
  return sum;
}

// Measure the upper frequencies before and after denoising. These filters only
// inform speech detection. They never colour the signal sent to the listener.
static inline MicBands mic_gate_bands(MicGate *g, const float *x, int n, int cleaned) {
  MicBands energy = {0, 0, 0};
  MicFilter *state = cleaned ? &g->upperOut : &g->upperIn;
  for (int i = 0; i < n; i++) {
    const float h = mic_filter_run(state, x[i]);
    energy.upper += (double)h * h;
    energy.all += (double)x[i] * x[i];
    if (cleaned) {
      const float v = mic_filter_run(&g->high, mic_filter_run(&g->low, x[i]));
      energy.voice += (double)v * v;
    }
  }
  return energy;
}

static inline int mic_gate_in_word(const MicGate *g) {
  // Don't switch models in a word. Wait for 100 ms without speech.
  return g->hold > MIC_GATE_HOLD_BLOCKS - 10;
}

static inline void mic_gate_record(MicGate *g, MicBands input) {
  for (int i = 4; i > 0; i--) g->input[i] = g->input[i - 1];
  g->input[0] = input;
}

static inline void mic_gate_block(MicGate *g) {
  g->above = g->hold = g->speech = g->upperSurvived = g->varied = g->steady = 0;
  g->afterChime = 20;
  g->confidence = g->gain = 0;
}

// RNNoise has been listening to filtered sound. On a busy device it may
// suddenly hear the full room instead. Check the transition only if the
// mic was closed. Never interrupt a word or its release.
static inline void mic_gate_fallback(MicGate *g) {
  if (!g->hold && !g->gain) g->fallback = 15;
}

// Some drivers feed digital silence during mute or a route change. Drain
// the filters for half a second, then spare the neural passes. Even one
// nonzero sample wakes them in the same block, with startup protection again.
static inline int mic_gate_idle(MicGate *g, double energy) {
  if (energy != 0) {
    g->silent = 0;
    return 0;
  }
  if (g->silent < 50) {
    g->silent++;
    return 0;
  }
  mic_gate_block(g);
  g->frames = g->residual = g->fallback = 0;
  return 1;
}

// Match the cleaned block to the right input. RNNoise is two blocks behind,
// DeepFilterNet three, or one on Apple's low-latency call path.
static inline void mic_gate_update(MicGate *g, MicBands input, MicBands clean, int n, int delayBlocks,
                                   float chance, int strength, float openLevel, float closeLevel, int blocked) {
  const MicBands source = g->input[delayBlocks - 1];
  mic_gate_record(g, input);
  const float previous = g->confidence;
  const int starting = g->frames < 20;
  if (g->frames <= MIC_GATE_START_BLOCKS) g->frames++;
  double quiet = input.all, loud = input.all;
  for (int i = 1; i < 5; i++) {
    quiet = fmin(quiet, g->input[i].all);
    loud = fmax(loud, g->input[i].all);
  }
  if (g->fallback) {
    // Discard the two buffered frames from the old path. For 100 ms
    // check for a sudden low-frequency jump, and for 150 ms for an
    // almost pure, steady tone. A voice can open after those two frames.
    const int left = --g->fallback;
    const int jump = left >= 5 && input.all > quiet * 16 && input.upper < input.all * 0.06;
    const int tone = loud < quiet * 3 && input.upper < input.all * 0.01;
    if (left >= 13 || jump || tone) blocked = 1;
  }
  if (blocked) {
    // Let the filters learn while a speaker cue plays. Don't count it as speech.
    mic_gate_block(g);
    return;
  }
  g->confidence = chance;

  const double original = source.all, all = clean.all, voice = clean.voice;
  // A steady fan can get a high speech score. Require some upper harmonics
  // to survive cleaning, a change of at least 4 dB in 50 ms, or strong energy
  // in the voice band. Don't boost the remnants of heavily suppressed noise.
  const int detail = clean.upper > source.upper * 0.16 && clean.upper > all * 0.0063;
  const int change = loud > quiet * 2.5 && voice > all * 0.52 && all > original * 0.4;
  // The filter can remove a quiet word's high harmonics at any rate.
  // After two confident detections, use the harmonics at the microphone
  // while still checking the cleaned sound's voice-band energy below.
  const int headset = n <= 160 && strength >= 2;
  const int narrowband = n < 160 && strength == 2;
  const int voiced = chance > 0.98f && previous > 0.98f && source.upper > original * 0.06;
  // A soft word over a fan can lose most of its energy but keep its
  // harmonics. After startup, compare the fraction above 1 kHz on both
  // sides of the filter. Require two speech detections and reject hiss
  // at the input and a low hum at the output. After a steady tone, the
  // filter can leave one bright frame without any increase at the mic.
  const int softWord = strength == 2 && !starting && !g->afterChime && !g->fallback &&
                       (g->steady < 10 || loud > quiet * 1.6) &&
                       chance >= 0.6f && previous >= 0.6f && voice > all * 0.5 && all > original * 0.02 &&
                       source.upper < original * 0.4 && clean.upper > all * 0.04 &&
                       clean.upper * original > source.upper * all * 0.25;
  const int distinct = softWord || detail || change || voiced || voice > all * 0.7;
  const int clear = softWord || all > original * 0.32 || (chance >= 0.98f && all > original * (starting ? 0.08 : 0.04)) ||
                    (voice > all * 0.85 && all > original * 0.08);
  const int present = all > original * 0.2 || clean.upper > source.upper * 0.03 ||
                      (chance >= 0.98f && all > original * 0.04);

  // The models need a few real frames at startup. Be more selective for
  // the first 200 ms and just after playback stops, especially on headsets.
  const float threshold = starting || g->afterChime ? 0.9f : strength >= 3 ? 0.5f : strength == 2 ? 0.3f : 0;
  const double share = starting || strength >= 3 ? 0.5 : 0.4;
  const double openEnergy = (double)openLevel * openLevel * n;
  const int speech = voice > openEnergy && voice > all * share && clear && distinct &&
                     chance >= threshold && (!starting || original > 0);
  g->above = speech ? (g->above < 4 ? g->above + 1 : 4) : 0;
  const int onset = g->frames > 10 || voice > all * 0.85 || input.all > original * 4;
  // Narrowband Bluetooth can lose the top of a word. On Normal, accept
  // three confident blocks even if the detector never reaches 99%.
  const int sustained = narrowband && g->above >= 3 && (onset || voice > all * 0.7 || loud > quiet * 2.5);
  const int confirmed = !starting || (chance >= 0.99f && onset) ||
                        (chance >= 0.95f && ((n >= 160 && strength < 3) || sustained));
  const int lowTone = clean.upper < all * 0.02;
  const int retained = all > original * 0.7;
  const int clearHighs = clean.upper > source.upper * 0.4;
  const int intact = clearHighs && all > original * 0.8;
  // The detector can hear a new syllable before the corresponding cleaned
  // samples arrive. Two confident readings can open on its very first block.
  // During startup, a low tone also needs a clear or rising signal.
  const int rising = voiced && voice > all * 0.5 && all > original * 0.32 && input.all > original;
  const int clearStart = speech && chance >= 0.99f && previous > 0.95f && (clearHighs || rising) &&
                         (!starting || !lowTone || intact || (change && retained));
  // Just after a speaker cue a short burst can resemble speech for 20–30 ms.
  // Wait for either sustained speech, a very confident reading, or clear
  // upper harmonics in this block or the last. Clear voices need no extra wait.
  const int pastCue = !g->afterChime || g->above >= 4 || chance >= 0.99f || previous >= 0.99f ||
                      g->upperSurvived || clean.upper > source.upper * 0.5;
  // A fan can get a high speech score for several blocks. For low tones
  // and weak remnants of filtered noise, look for changing energy or a
  // largely preserved signal. Check two blocks to reject isolated peaks.
  const int remnant = !detail && clean.upper < all * 0.08 && (!onset || all < original * 0.32);
  // A motor can survive the filter almost intact. Check the original too.
  // Switching models can add upper harmonics for one block even if the mic
  // has been picking up the same tone for 100 ms.
  if ((lowTone || source.upper < original * 0.02) && loud <= quiet * (headset ? 4 : 3) &&
      original > (double)closeLevel * closeLevel * n) {
    if (g->steady < 10) g->steady++;
  } else {
    g->steady = 0;
  }
  const int varied = (!lowTone && !remnant) || loud > quiet * 3 || retained;
  // On 8/16 kHz headset routes a motor can sound voiced even to the
  // first pass. Check for very little treble on both sides of the filter
  // and a level steady within 2 dB. Give a new tone time to settle on
  // startup. Keep low voices that came through the filter intact.
  const int motor = headset && source.upper < original * 0.04 && clean.upper < all * 0.015 &&
                    (loud < quiet * 1.6 || (starting && chance < 0.98f)) && (!intact || voice > all * 0.5);
  // A fan with broadband air noise can leave a steady hum after the
  // filter removes its treble. Check this even on wideband devices.
  const int hum = (lowTone && ((starting && !retained && loud < quiet * 4) ||
                              (clean.upper < source.upper * 0.125 && loud < quiet * 2.5))) ||
                  (!headset && clean.upper < all * 0.04 && voice < all * 0.7 && !detail && loud < quiet * 1.6);
  const int vowel = narrowband && !g->fallback && g->above >= 2 && voice > all * 0.7 &&
                    source.upper > original * 0.01 && (detail || g->above >= 4);
  const int narrow = motor || hum || g->steady >= 10 ||
                     ((lowTone || remnant) && !intact && !vowel && !(onset && varied && g->varied));
  g->varied = varied;
  // The mic runs ahead of the model. A 6 dB drop with little speech left
  // often indicates a tap. A noisy burst can also preserve high frequencies.
  // On Normal and Strong check for falling confidence or a peak that rose
  // and faded within the last five blocks. Keep sustained vowels.
  // Don't open on a weak tail alone. Preserve sustained speech and sibilants.
  const int weak = strength >= 2 && chance < 0.7f && clean.upper < all * 0.6 && input.all < openEnergy * 25;
  const int burst = loud > input.all * 3 && g->above < 4 &&
                    (weak || (!retained && chance < 0.99f && voice < all * 0.9));
  const int transient = loud > input.all * 4 && chance < 0.9f && voice < all * 0.94 &&
                        ((!clearHighs && !g->upperSurvived) ||
                         (strength >= 2 && (previous > chance || loud > g->input[4].all * 2)));
  // Hiss can also start mid-call, for example when a headset wakes up.
  // Preserve a voiced sound or a confident speech detection.
  const int hiss = (g->frames <= 10 && clean.upper >= all * 0.7 && chance < 0.99f) ||
                   (strength >= 2 && chance < 0.65f && clean.upper > all * 0.6 && voice < all * 0.95);
  g->upperSurvived = clean.upper > source.upper * 0.3;
  if (g->afterChime) g->afterChime--;
  const int open = g->frames >= 5 && confirmed && pastCue && !burst && !transient && !hiss && !narrow &&
                   (g->above >= 2 || clearStart);
  g->speech = open || (g->hold && present && voice > (double)closeLevel * closeLevel * n && chance > 0.1f);
  if (g->speech) {
    g->hold = MIC_GATE_HOLD_BLOCKS;
    g->fallback = 0;
  } else if (g->hold) {
    g->hold--;
  }
}

// The temporary RNNoise pass is one block faster than DeepFilterNet. Only
// while reusing a loaded model, match their timing so a handoff can't repeat
// a syllable. No added delay on Speed or when DeepFilterNet is doing the work.
static inline void mic_gate_align(float *x, float *pending, int n) {
  for (int i = 0; i < n; i++) {
    const float sample = x[i];
    x[i] = pending[i];
    pending[i] = sample;
  }
}

// A short ramp avoids clicks without queuing a block of audio.
static inline void mic_gate_apply(MicGate *g, float *x, int n) {
  const float target = g->hold ? 1 : 0;
  const float step = g->hold ? g->attack : g->release;
  float gain = g->gain;
  for (int i = 0; i < n; i++) {
    gain += (target - gain) * step;
    x[i] *= gain;
  }
  g->gain = gain < 1e-5f ? 0 : gain;
}


// Apple's call processing normally runs without our gate. After two seconds of actual audio,
// fade back over at most 40 ms. A closed gate can wait out residual noise. Once the handoff
// starts, never interrupt it. No samples are buffered, repeated or dropped.
static inline int mic_gate_call(MicGate *g, float *x, int n, int residualNoise) {
  // A single false positive mustn't permanently open the mic. Confirmed speech can
  // still open immediately through the normal attack while the room settles.
  if (residualNoise || g->steady) g->residual = 5;
  else if (g->residual) g->residual--;
  if (g->frames <= MIC_GATE_START_BLOCKS || (g->residual && g->gain == 0)) {
    mic_gate_apply(g, x, n);
    return 1;
  }
  const float step = 0.25f / n;
  for (int i = 0; i < n; i++) {
    g->gain = fminf(1, g->gain + step);
    x[i] *= g->gain;
  }
  return g->gain < 0.9999f;
}
