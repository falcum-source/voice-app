// DeepFilterNet 3 (native/dfn, a Rust library built by build-ios.sh and build-apps.sh): see src/lib.rs for each call.
#pragma once
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct Dfn Dfn;

enum { DFN_STANDARD = 0, DFN_LOW_LATENCY = 1 };

// The iPhone's library only (the models built in).
Dfn *dfn_create(int model, float atten_lim_db);
// From a model's file read into memory (the Windows and Android apps').
Dfn *dfn_create_from_model(const unsigned char *bytes, size_t len, float atten_lim_db);
size_t dfn_frame_length(const Dfn *d);
size_t dfn_sample_rate(const Dfn *d);
float dfn_process(Dfn *d, const float *input, float *output);
void dfn_set_atten_lim(Dfn *d, float atten_lim_db);
void dfn_set_quiet(Dfn *d, int quiet);
void dfn_free(Dfn *d);

#ifdef __cplusplus
}
#endif
