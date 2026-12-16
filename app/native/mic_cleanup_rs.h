#pragma once
#include "dfn/dfn.h"

#ifdef __cplusplus
extern "C" {
#endif

// One instance per microphone, used by one audio thread at a time.
// The platform owns model loading and keeps the optional model alive for
// the call. Samples are mono, 10 ms, full scale 32768, at most 960 samples.
typedef struct MicCleanupRs MicCleanupRs;
MicCleanupRs *mic_cleanup_new(int ios);
void mic_cleanup_free(MicCleanupRs *cleanup);
// reset clears the gate and delay on a route change. changed restarts
// RNNoise when switching engines without interrupting the gate.
int mic_cleanup_in_word(const MicCleanupRs *cleanup);
// Returns speech probability for the automatic level control. A blocked
// chime still advances the filters, without sending any of it to the room.
float mic_cleanup_process(MicCleanupRs *cleanup, float *samples, int n, int strength,
                         int reset, int changed, Dfn *model, int low_latency, int call, int touch,
                          int wait_for_chime);

// On narrowband headsets, two full passes can remove quiet speech along with the noise.
// Limit the first pass only when RNNoise also cleans the result. Apple's call mode uses
// RNNoise just for detection, so DeepFilterNet still has to do the whole job there.
static inline float mic_denoise_attenuation(int rate, int strength, int thenClean) {
  if (rate < 16000 && thenClean) return strength == 1 ? 6.0f : strength == 2 ? 12.0f : 20.0f;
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
