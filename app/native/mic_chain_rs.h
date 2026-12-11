// The microphone's sound chain (mic_chain.h) in Rust: dfn/src/mic_chain.rs, built into the DeepFilterNet library
// (dfn/), so it's there wherever that library is linked (DESTINOVA_DFN). Same settings (MicChainSettings from
// mic_chain.h) and the same sound, sample for sample (test/run_rs.sh); its limiter does less work per sample.
// Not thread safe: the caller keeps settings changes and processing apart, as with mic_chain.h.
#ifndef DESTINOVA_MIC_CHAIN_RS_H
#define DESTINOVA_MIC_CHAIN_RS_H

#include "mic_chain.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef struct MicChainRs MicChainRs;

// Starts at [rate] Hz with [scale] as full scale (32768 for the voice engine's 16-bit values held as floats).
MicChainRs *mic_chain_rs_new(float rate, float scale, const MicChainSettings *s);
// New settings; the sound carries on without a click.
void mic_chain_rs_set(MicChainRs *c, const MicChainSettings *s);
float mic_chain_rs_rate(const MicChainRs *c);
// Processes [n] samples in place (one channel).
void mic_chain_rs_process(MicChainRs *c, float *samples, int n);
void mic_chain_rs_free(MicChainRs *c);

#ifdef __cplusplus
}
#endif

#endif
