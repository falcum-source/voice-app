#pragma once
#include <string.h>
#include "dfn/dfn.h"
#include "mic_startup.h"

#ifdef __cplusplus
extern "C" {
#endif

// One instance per microphone, used by one audio thread at a time.
// The platform owns model loading and keeps the optional model alive for
// the call. Samples are mono, 10 ms, full scale 32768, at most 960 samples.
typedef struct MicCleanupRs MicCleanupRs;
MicCleanupRs *mic_cleanup_new(int ios);
void mic_cleanup_free(MicCleanupRs *cleanup);
// A route reset clears the gate and delay. Pass changed only when switching
// engines. Strength changes alone keep the active RNNoise state.
int mic_cleanup_in_word(const MicCleanupRs *cleanup);
// True while the selected model has yielded to RNNoise to meet capture deadlines.
int mic_cleanup_limited(const MicCleanupRs *cleanup);
// Returns speech probability for the automatic level control. A blocked
// chime still advances the filters, without sending any of it to the room.
float mic_cleanup_process(MicCleanupRs *cleanup, float *samples, int n, int strength,
                         int reset, int changed, Dfn *model, int low_latency, int call, int touch,
                          int wait_for_chime);

// On software mute, feed silence until the 30-block speech hold and up
// to five delayed blocks drain. Pause before 50 digital zeros would re-arm
// the startup gate. A real route reset still starts fresh.
static inline int mic_cleanup_paused(int *blocks, int muted, int reset) {
  if (!muted || reset) *blocks = 0;
  if (!muted) return 0;
  if (*blocks >= 36) return 1;
  ++*blocks;
  return 0;
}

// Reuse the idle RNNoise pass on a private copy. The original block is
// unchanged once the device has settled. No model or automatic gain here.
static inline int mic_cleanup_startup(MicStartup *s, MicCleanupRs *cleanup, float *x, int n, int reset, int blocked) {
  if (!cleanup || !x || n <= 0 || n > 960 || !mic_startup_begin(s, n, reset)) return 0;
  float clean[960];
  memcpy(clean, x, n * sizeof(*x));
  mic_cleanup_process(cleanup, clean, n, 2, !s->blocks, 0, NULL, 0, 0, 0, blocked);
  mic_startup_blend(s, x, clean, mic_cleanup_in_word(cleanup), blocked);
  return 1;
}

// In a noisy room two full passes can erase the first word after a pause.
// Leave RNNoise enough speech to recognise. When it only listens for speech
// (Lighter, or iOS call mode), DeepFilterNet does all the noise removal.
static inline float mic_denoise_attenuation(int strength, int thenClean) {
  if (thenClean) return strength == 1 ? 6.0f : strength == 2 ? 12.0f : 20.0f;
  return strength == 1 ? 20.0f : 100.0f;
}

// Optional iPhone hiss suppression and volume-button muting.
// Pass NULL for the second channel on mono routes.
typedef struct PhoneFixesRs PhoneFixesRs;
PhoneFixesRs *phone_fixes_new(void);
void phone_fixes_free(PhoneFixesRs *f);
void phone_fixes_process(PhoneFixesRs *f, float *left, float *right, int n,
                         int reset, int hiss, int delay, int mute);
#ifdef __cplusplus
}
#endif
