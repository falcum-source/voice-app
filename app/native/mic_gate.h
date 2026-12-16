// Voice gate for the apps' noise suppression. The denoisers already look ahead.
// Keep just the first 10 ms of possible speech while the next block confirms it,
// then play that first block with a soft attack. One state per microphone.
#pragma once

#include <math.h>
#include <string.h>

enum { MIC_GATE_START_BLOCKS = 200, MIC_GATE_HOLD_BLOCKS = 30, MIC_GATE_RELEARN_BLOCKS = 40 };

typedef struct {
  double input[5];  // energy before denoising, newest first. The iPhone's private speech check can be 5 blocks behind.
  int frames, afterChime, above, hold, residual;
  float gain, attack, release;
} MicGate;

static inline void mic_gate_init(MicGate *g, float rate) {
  memset(g, 0, sizeof(*g));
  g->attack = 1 - expf(-1 / (0.003f * rate));
  g->release = 1 - expf(-1 / (0.06f * rate));
}

static inline double mic_gate_energy(const float *x, int n) {
  double sum = 0;
  for (int i = 0; i < n; i++) sum += (double)x[i] * x[i];
  return sum;
}

// Changing cleaners during a word can repeat or skip 10 ms of audio.
// Wait for 100 ms without speech before handing off to DeepFilterNet.
static inline int mic_gate_in_word(const MicGate *g) {
  return g->hold > MIC_GATE_HOLD_BLOCKS - 10;
}

static inline void mic_gate_record(MicGate *g, double input) {
  for (int i = 4; i > 0; i--) g->input[i] = g->input[i - 1];
  g->input[0] = input;
}

// Input and cleaned energy for the whole block, and how much of the cleaned sound is in the voice band.
// RNNoise returns sound from two blocks ago. DeepFilterNet takes three blocks in all, except for
// the iPhone's low-latency model when RNNoise only listens (one block).
static inline void mic_gate_update(MicGate *g, double input, double all, double voice, int n, int delayBlocks,
                                   float chance, int strength, float openLevel, float closeLevel, int blocked) {
  const double original = g->input[delayBlocks - 1];
  mic_gate_record(g, input);
  const int starting = g->frames < 20;
  if (g->frames <= MIC_GATE_START_BLOCKS) g->frames++;
  if (blocked) {
    // Keep feeding the models, but don't let a loud join sound count as speech.
    g->above = g->hold = 0;
    g->afterChime = 20;
    g->gain = 0;
    return;
  }

  // The voice detector can mistake residual fan noise for speech. A large drop in energy during
  // clean-up is evidence against it, unless the model is very sure or the sound is very voice-like.
  const int clear = all > original * 0.32 || (chance >= 0.98f && all > original * 0.04) ||
                    (voice > all * 0.85 && all > original * 0.08);
  // The models are warm when playback ends, but a change in background noise
  // right then can still sound like speech. Require a clear voice for 200 ms.
  const float threshold = g->afterChime ? 0.9f : strength >= 3 ? 0.5f : strength == 2 ? 0.3f : 0;
  if (g->afterChime) g->afterChime--;
  // A fan starting with capture can briefly get a high speech score.
  // Look for a strong confirmation in the first 200 ms. For the first 100 ms
  // on narrowband inputs or after the declicker, also check for a voice-like spectrum or a rising level.
  const double share = starting || strength >= 3 ? 0.5 : 0.4;
  const int speech = voice > (double)openLevel * openLevel * n && voice > all * share && clear &&
                     chance >= threshold && (!starting || (original > 0 && chance >= 0.95f));
  g->above = speech ? (g->above < 2 ? g->above + 1 : 2) : 0;
  const int onset = (n >= 160 && strength < 3) || g->frames > 10 || voice > all * 0.8 || input > original * 4;
  const int confirmed = !starting || (chance >= 0.99f && onset);
  // Allow quiet syllables and pauses. Hiss alone mustn't keep the gate open.
  if ((g->above >= 2 && confirmed) || (g->hold && voice > (double)closeLevel * closeLevel * n && chance > 0.1f)) {
    g->hold = MIC_GATE_HOLD_BLOCKS;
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

// One block of lookahead per channel, in place. Start every channel with the same gain.
// Pass NULL for the iPhone's temporary startup gate. It mustn't change the timing of the call.
static inline float mic_gate_apply(const MicGate *g, float *x, float *previous, int n) {
  const float target = g->hold ? 1 : 0;
  const float step = g->hold ? g->attack : g->release;
  float gain = g->gain;
  for (int i = 0; i < n; i++) {
    const float sample = x[i];
    gain += (target - gain) * step;
    x[i] = (previous ? previous[i] : sample) * gain;
    if (previous) previous[i] = sample;
  }
  return gain < 1e-5f ? 0 : gain;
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
    g->gain = mic_gate_apply(g, x, NULL, n);
    return 1;
  }
  const float step = 0.25f / n;
  for (int i = 0; i < n; i++) {
    g->gain = fminf(1, g->gain + step);
    x[i] *= g->gain;
  }
  return g->gain < 0.9999f;
}
