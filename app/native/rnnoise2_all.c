// RNNoise 0.2 with the 2025 model (xiph/rnnoise 70f1d25, model rnnoise_data-0a8755f8, its "little" size: as good as
// the full one on our test clip at half the work), in one file: the iPhone app builds it as ios/Runner/RNNoise.c, the
// Windows app as windows/runner/rnnoise.c, the Android app in android/app/src/main/cpp/CMakeLists.txt. Used through
// native/mic_denoise.h, as the older RNNoise in rnnoise/ (rnnoise_all.c, now only in tests) is: same functions, so only
// one of the two goes into an app. Sources in rnnoise2/ are unchanged from upstream.
#define _USE_MATH_DEFINES
#include <math.h>
#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

#if defined(__clang__)
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wnull-dereference"
#pragma clang diagnostic ignored "-Wshorten-64-to-32"
#pragma clang diagnostic ignored "-Wconversion"
#pragma clang diagnostic ignored "-Wcomma"
#pragma clang diagnostic ignored "-Wunused-function"
#endif

#include "rnnoise2/denoise.c"
#include "rnnoise2/rnn.c"
#include "rnnoise2/pitch.c"
#include "rnnoise2/kiss_fft.c"
#include "rnnoise2/celt_lpc.c"
#include "rnnoise2/nnet.c"
#ifdef DISABLE_DEBUG_FLOAT
#include "phone_dot.h"
#endif
#include "rnnoise2/nnet_default.c"
#ifdef PHONE_DOT_DISPATCH
#undef cgemv8x4
#undef sparse_cgemv8x4
#endif
#include "rnnoise2/parse_lpcnet_weights.c"
#include "rnnoise2/rnnoise_tables.c"
#include "rnnoise2/rnnoise_data_little.c"

#if defined(__clang__)
#pragma clang diagnostic pop
#endif
