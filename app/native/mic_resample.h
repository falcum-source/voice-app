// Fixed 10 ms input and output blocks. A short windowed-sinc filter keeps the
// samples on a uniform time grid and removes frequencies that would fold back
// into the voice band. No allocation, no extra block of buffering.
#pragma once

#include <math.h>
#include <string.h>

enum { MIC_RESAMPLE_TAPS = 32, MIC_RESAMPLE_PHASES = 32 };

typedef struct {
  float taps[MIC_RESAMPLE_PHASES + 1][MIC_RESAMPLE_TAPS];
  float history[MIC_RESAMPLE_TAPS];
  int cycle; // length of the exact repeating sequence of fractional positions, or 0 to interpolate
} MicResampler;

static inline void mic_resample_init(MicResampler *s, int from, int to) {
  memset(s->history, 0, sizeof(s->history));
  const double pi = 3.14159265358979323846;
  const double cutoff = to < from ? 0.94 * to / from : 1;
  const int half = MIC_RESAMPLE_TAPS / 2;
  // Headset rates use only a few positions (three going from 16 to 48 kHz, one coming back).
  // Store them in playback order. Only longer cycles, such as 44.1 kHz, need interpolation.
  int gcd = from, divisor = to;
  while (divisor) {
    const int remainder = gcd % divisor;
    gcd = divisor;
    divisor = remainder;
  }
  s->cycle = to / gcd <= MIC_RESAMPLE_PHASES ? to / gcd : 0;
  const int count = s->cycle ? s->cycle : MIC_RESAMPLE_PHASES + 1;
  for (int p = 0; p < count; p++) {
    const double offset = s->cycle ? (double)(p * from % to) / to : (double)p / MIC_RESAMPLE_PHASES;
    double sum = 0;
    for (int k = 0; k < MIC_RESAMPLE_TAPS; k++) {
      const double x = k - (half - 1) - offset;
      const double angle = pi * cutoff * x;
      const double sinc = x == 0 ? 1 : sin(angle) / angle;
      const double window = 0.5 + 0.5 * cos(pi * x / half);
      s->taps[p][k] = (float)(sinc * window);
      sum += s->taps[p][k];
    }
    for (int k = 0; k < MIC_RESAMPLE_TAPS; k++) s->taps[p][k] /= (float)sum;
  }
}

static inline void mic_resample(MicResampler *s, const float *input, int from, float *output, int to) {
  // At the start of the block we also need the end of the last one.
  float edge[MIC_RESAMPLE_TAPS * 2];
  const int count = from < MIC_RESAMPLE_TAPS ? from : MIC_RESAMPLE_TAPS;
  memcpy(edge, s->history, sizeof(s->history));
  memcpy(edge + MIC_RESAMPLE_TAPS, input, count * sizeof(float));
  for (int i = 0; i < to; i++) {
    const int pos = i * from;
    const int end = pos / to;
    const float *samples = (end < MIC_RESAMPLE_TAPS ? edge + end : input + end - MIC_RESAMPLE_TAPS) + 1;
    if (s->cycle) {
      const float *taps = s->taps[i % s->cycle];
      float sample = 0;
      for (int k = 0; k < MIC_RESAMPLE_TAPS; k++) sample += taps[k] * samples[k];
      output[i] = sample;
      continue;
    }
    const int phase = (pos % to) * MIC_RESAMPLE_PHASES;
    const int p = phase / to;
    const float t = (float)(phase % to) / to;
    float a = 0, b = 0;
    for (int k = 0; k < MIC_RESAMPLE_TAPS; k++) {
      a += s->taps[p][k] * samples[k];
      b += s->taps[p + 1][k] * samples[k];
    }
    output[i] = a + t * (b - a);
  }
  memcpy(s->history, from < MIC_RESAMPLE_TAPS ? edge + from : input + from - MIC_RESAMPLE_TAPS, sizeof(s->history));
}
