// RNNoise (the 2025 model, native/rnnoise2_all.c), for the microphone clean-up in MicCleanup.m (through native/mic_denoise.h).
// Use the shipped int8 weights for the seven large layers. Otherwise
// RNNoise prefers their 4x larger debug copies on every 10 ms block.
// The input, output and speech detector keep their float-only weights.
#define DISABLE_DEBUG_FLOAT
#include "../../native/rnnoise2_all.c"
