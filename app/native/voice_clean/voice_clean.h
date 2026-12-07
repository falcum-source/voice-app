/* The phone and PC apps' microphone clean-up, the same as the browser version's (web/noise/):
 *   your input volume -> RNNoise (a small neural network that takes out hiss, fans and typing while keeping the voice)
 *   -> a noise gate that sends real silence between words.
 * Strength: 0 off, 1 light (RNNoise once), 2 normal (RNNoise twice), 3 strong (twice, and a stricter gate).
 * It runs inside the voice engine, on each 10 ms of microphone sound after the engine's own echo cancellation
 * (windows/runner/voice_clean_windows.cpp, android/app/src/main/cpp/voice_clean_jni.c). */
#ifndef DESTINOVA_VOICE_CLEAN_H
#define DESTINOVA_VOICE_CLEAN_H

#ifdef __cplusplus
extern "C" {
#endif

typedef struct VoiceClean VoiceClean;

VoiceClean *voice_clean_create(void);
void voice_clean_destroy(VoiceClean *vc);

/* Changes the strength (0-3) and input volume (1 as it comes, up to 2); safe to call while sound is going through. */
void voice_clean_set(VoiceClean *vc, int strength, float volume);

/* Starts over for a new microphone or sample rate (RNNoise learns the noise again for a moment). */
void voice_clean_reset(VoiceClean *vc, int sample_rate);

/* Cleans [frames] samples in place (in the voice engine's scale: -32768 to 32767). RNNoise needs 48 kHz; at other
 * rates only the volume and the gate are applied. */
void voice_clean_process(VoiceClean *vc, float *samples, int frames, int sample_rate);

#ifdef __cplusplus
}
#endif

#endif
