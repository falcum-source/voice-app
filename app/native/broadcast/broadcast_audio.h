#pragma once
#include <stdint.h>
#include <stddef.h>

// Borrowed only inside ReplayKit's withAudioBufferList callback. A null
// second channel means mono. Stride is measured in bytes.
typedef struct {
  const uint8_t *left;
  const uint8_t *right;
  size_t stride;
  size_t frames;
  int32_t floating;
  int32_t bigEndian;
} BroadcastPCM;

uint64_t broadcast_write(const BroadcastPCM *pcm, float *ring, uint64_t written,
                         double step, double *phase, float *last);
// cushion: how far behind the ring's end the voice is read, in ring samples. A negative readAt (in and out) means
// waiting for that cushion to fill, at position -readAt - 1.
double broadcast_mix(const BroadcastPCM *pcm, int16_t *output, const float *ring,
                     uint64_t written, double readAt, double step, float soundGain, float voiceGain,
                     double cushion);
// history: the last three samples of the packet before (oldest first); position starts at the fraction carried
// from it. broadcast_mic_done moves history on once the whole packet is through.
size_t broadcast_mic(const BroadcastPCM *pcm, float *output, size_t capacity,
                     double *position, double step, const float *history);
void broadcast_mic_done(const BroadcastPCM *pcm, float *history);
size_t broadcast_link(const BroadcastPCM *pcm, uint32_t rate, uint8_t *output, size_t capacity);
