// RNNoise (the 2025 model, as the iPhone and Android apps), for the microphone clean-up in mic_chain_windows.cpp
// (through native/mic_denoise.h and native/mic_cleanup.h).
// MSVC doesn't define __SSE2__ for its default x64 target. Tell RNNoise
// it can use the SIMD instructions guaranteed on every x64 processor.
#if defined(_MSC_VER) && defined(_M_X64) && !defined(_M_ARM64EC)
#define OPUS_X86_MAY_HAVE_SSE 1
#define OPUS_X86_MAY_HAVE_SSE2 1
#endif

// Use the shipped int8 weights for the seven large layers. Otherwise
// RNNoise prefers their 4x larger debug copies on every 10 ms block.
// The input, output and speech detector keep their float-only weights.
#define DISABLE_DEBUG_FLOAT
#include "../../native/rnnoise2_all.c"
