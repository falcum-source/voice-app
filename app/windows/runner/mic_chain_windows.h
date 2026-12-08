#ifndef RUNNER_MIC_CHAIN_WINDOWS_H_
#define RUNNER_MIC_CHAIN_WINDOWS_H_

#include <flutter/binary_messenger.h>

// The microphone's sound chain (boost, equaliser, automatic volume, compressor, limiter; native/mic_chain.h) on the
// voice engine's microphone, set from Dart on the "destinova/mic" channel's "chain" call (lib/mic_chain.dart).
void StartMicChain(flutter::BinaryMessenger* messenger);

#endif  // RUNNER_MIC_CHAIN_WINDOWS_H_
