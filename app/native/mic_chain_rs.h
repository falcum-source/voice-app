// The microphone's sound chain (mic_chain.h) in Rust: dfn/src/mic_chain.rs, built into the DeepFilterNet library
// (dfn/), so it's there wherever that library is linked (DESTINOVA_DFN). Same settings (MicChainSettings from
// mic_chain.h) and the same sound, sample for sample (test/run_rs.sh); its limiter does less work per sample.
// Not thread safe: the caller keeps settings changes and processing apart, as with mic_chain.h.
#ifndef DESTINOVA_MIC_CHAIN_RS_H
#define DESTINOVA_MIC_CHAIN_RS_H

#include "mic_chain.h"
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct MicChainRs MicChainRs;

// Starts at [rate] Hz with [scale] as full scale (32768 for the voice engine's 16-bit values held as floats).
MicChainRs *mic_chain_rs_new(float rate, float scale, const MicChainSettings *s);
// Clear the filter history in place. NULL settings keep the current settings.
void mic_chain_rs_reset(MicChainRs *c, float rate, const MicChainSettings *settings);
// New settings; the sound carries on without a click.
void mic_chain_rs_set(MicChainRs *c, const MicChainSettings *s);
float mic_chain_rs_rate(const MicChainRs *c);
// Processes [n] samples in place (one channel).
void mic_chain_rs_process(MicChainRs *c, float *samples, int n);
void mic_chain_rs_free(MicChainRs *c);

// Android streaming: 480 stereo frames plus mono voice to little-endian PCM.
void stream_audio_mix_rs(const int16_t *phone, const float *voice, int16_t *pcm);

// Android screen capture: 16384 interleaved stereo frames at 48 kHz.
double screen_audio_mix_rs(const int16_t *stereo, uint64_t written, double read_at, float *samples, int n, int rate);

// iOS screen capture: 48000 mono floats. Both mixers use gain 0.6 under the voice.
double screen_audio_mono_rs(const float *ring, uint64_t written, double read_at, float *samples, int n, int rate);

// Swap the current block with a distinct delay slot and apply the gate. Returns the final gain.
float mic_gate_rs_process(float *samples, float *delayed, int n, float gain, float target, float attack, float release);

#ifdef __cplusplus
}
#endif

#endif
