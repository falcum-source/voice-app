// All of RNNoise (native/rnnoise/, xiph/rnnoise 1cbdbcf, BSD, see native/rnnoise/COPYING) as one file, so each app
// builds it with a single source file (the iPhone app: ios/Runner/RNNoise.c). Used through native/mic_denoise.h.
#if defined(__clang__)
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wnull-dereference"
#pragma clang diagnostic ignored "-Wshorten-64-to-32"
#pragma clang diagnostic ignored "-Wconversion"
#pragma clang diagnostic ignored "-Wcomma"
#pragma clang diagnostic ignored "-Wunused-function"
#endif

#include "rnnoise/celt_lpc.c"
#include "rnnoise/denoise.c"
#include "rnnoise/kiss_fft.c"
#include "rnnoise/pitch.c"
#include "rnnoise/rnn.c"
#include "rnnoise/rnn_data.c"

#if defined(__clang__)
#pragma clang diagnostic pop
#endif
