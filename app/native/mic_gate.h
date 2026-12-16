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
  int frames, afterChime, above, hold, residual, speech, upperSurvived;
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

// Match the cleaned block to the right input. RNNoise is two blocks behind,
// DeepFilterNet three, or one on Apple's low-latency call path.
static inline void mic_gate_update(MicGate *g, MicBands input, MicBands clean, int n, int delayBlocks,
                                   float chance, int strength, float openLevel, float closeLevel, int blocked) {
  const MicBands source = g->input[delayBlocks - 1];
  mic_gate_record(g, input);
  const float previous = g->confidence;
  g->confidence = blocked ? 0 : chance;
  const int starting = g->frames < 20;
  if (g->frames <= MIC_GATE_START_BLOCKS) g->frames++;
  if (blocked) {
    // Let the filters learn while a speaker cue plays. Don't count it as speech.
    g->above = g->hold = g->speech = g->upperSurvived = 0;
    g->afterChime = 20;
    g->gain = 0;
    return;
  }

  const double original = source.all, all = clean.all, voice = clean.voice;
  // A steady fan can get a high speech score. Require some upper harmonics
  // to survive cleaning, a change of at least 4 dB in 50 ms, or strong energy
  // in the voice band. Don't boost the remnants of heavily suppressed noise.
  double quiet = input.all, loud = input.all;
  for (int i = 1; i < 5; i++) {
    quiet = fmin(quiet, g->input[i].all);
    loud = fmax(loud, g->input[i].all);
  }
  const int detail = clean.upper > source.upper * 0.16 && clean.upper > all * 0.0063;
  const int change = loud > quiet * 2.5 && voice > all * 0.52 && all > original * 0.4;
  const int distinct = detail || change || voice > all * 0.7;
  const int clear = all > original * 0.32 || (chance >= 0.98f && all > original * 0.04) ||
                    (voice > all * 0.85 && all > original * 0.08);
  const int present = all > original * 0.2 || clean.upper > source.upper * 0.03 ||
                      (chance >= 0.98f && all > original * 0.04);

  // The models need a few real frames at startup. Be more selective for
  // the first 200 ms and just after playback stops, especially on headsets.
  const float threshold = starting || g->afterChime ? 0.9f : strength >= 3 ? 0.5f : strength == 2 ? 0.3f : 0;
  const double share = starting || strength >= 3 ? 0.5 : 0.4;
  const int speech = voice > (double)openLevel * openLevel * n && voice > all * share && clear && distinct &&
                     chance >= threshold && (!starting || original > 0);
  g->above = speech ? (g->above < 4 ? g->above + 1 : 4) : 0;
  const int onset = g->frames > 10 || voice > all * 0.8 || input.all > original * 4;
  const int confirmed = !starting || (n >= 160 && strength < 3 ? chance >= 0.95f : chance >= 0.99f && onset);
  // The detector can hear a new syllable before the corresponding cleaned
  // samples arrive. Two confident readings can open on its very first block.
  const int clearStart = speech && chance >= 0.99f && previous > 0.95f && clean.upper > source.upper * 0.4;
  // Just after a speaker cue a short burst can resemble speech for 20–30 ms.
  // Wait for either sustained speech, a very confident reading, or clear
  // upper harmonics in this block or the last. Clear voices need no extra wait.
  const int pastCue = !g->afterChime || g->above >= 4 || chance >= 0.99f || previous >= 0.99f ||
                      g->upperSurvived || clean.upper > source.upper * 0.5;
  g->upperSurvived = clean.upper > source.upper * 0.3;
  if (g->afterChime) g->afterChime--;
  const int open = g->frames >= 5 && confirmed && pastCue && (g->above >= 2 || clearStart);
  g->speech = open || (g->hold && present && voice > (double)closeLevel * closeLevel * n && chance > 0.1f);
  if (g->speech) g->hold = MIC_GATE_HOLD_BLOCKS;
  else if (g->hold) g->hold--;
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
  if (residualNoise) g->residual = 5;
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
