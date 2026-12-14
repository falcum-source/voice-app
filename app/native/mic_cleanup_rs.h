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
void mic_cleanup_process(MicCleanupRs *cleanup, float *samples, int n, int strength,
                         int reset, int changed, Dfn *model, int then_clean, int call, int touch);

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
