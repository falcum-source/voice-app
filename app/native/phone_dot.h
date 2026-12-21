// The app supports pre-dot-product iPads and Android phones. Keep the
// ordinary NEON path and isolate SDOT to one function on capable CPUs.
// This file follows the 8x4 layout and rounding in rnnoise2/vec_neon.h.
#if defined(__aarch64__) && defined(__clang__) && \
    !defined(__ARM_FEATURE_DOTPROD) && defined(VEC_NEON_H) && \
    (defined(__APPLE__) || defined(__linux__))
#include <stdint.h>
#if defined(__APPLE__)
#include <sys/types.h>
#include <sys/sysctl.h>
#else
#include <sys/auxv.h>
#include <asm/hwcap.h>
#endif

// One capability query at library load. Never probe from an audio callback.
#define PHONE_DOT_DISPATCH
static int phone_has_dotprod;
__attribute__((constructor))
static void phone_check_dotprod(void) {
#if defined(__APPLE__)
  int available = 0;
  size_t size = sizeof(available);
  phone_has_dotprod = sysctlbyname("hw.optional.arm.FEAT_DotProd", &available, &size, NULL, 0) == 0 &&
                      size == sizeof(available) && available == 1;
#elif defined(HWCAP_ASIMDDP)
  phone_has_dotprod = (getauxval(AT_HWCAP) & HWCAP_ASIMDDP) != 0;
#endif
}

// The six recurrent layers have a list of input offsets for each group
// of eight rows. The convolution visits all input groups in order.
__attribute__((target("dotprod"), noinline))
static void phone_dotprod(float *out, const int8_t *weights, const int *offsets,
                          const float *scale, int rows, int cols, const float *in) {
  int8_t input[MAX_INPUTS];
  for (int i = 0; i < cols; i += 8) {
    int16x4_t a = vmovn_s32(vcvtnq_s32_f32(vmulq_n_f32(vld1q_f32(in + i), 127.f)));
    int16x4_t b = vmovn_s32(vcvtnq_s32_f32(vmulq_n_f32(vld1q_f32(in + i + 4), 127.f)));
    vst1_s8(input + i, vmovn_s16(vcombine_s16(a, b)));
  }
  for (int row = 0; row < rows; row += 8) {
    int32x4_t low = vdupq_n_s32(0), high = low;
    if (offsets) {
      const int count = *offsets++;
      #pragma clang loop unroll_count(4)
      for (int j = 0; j < count; ++j) {
        int32_t group;
        __builtin_memcpy(&group, input + *offsets++, sizeof(group));
        int8x16_t x = vreinterpretq_s8_s32(vdupq_n_s32(group));
        low = vdotq_s32(low, vld1q_s8(weights), x);
        high = vdotq_s32(high, vld1q_s8(weights + 16), x);
        weights += 32;
      }
    } else {
      for (int j = 0; j < cols; j += 8) {
        int8x8_t x = vld1_s8(input + j);
        low = vdotq_lane_s32(low, vld1q_s8(weights), x, 0);
        high = vdotq_lane_s32(high, vld1q_s8(weights + 16), x, 0);
        low = vdotq_lane_s32(low, vld1q_s8(weights + 32), x, 1);
        high = vdotq_lane_s32(high, vld1q_s8(weights + 48), x, 1);
        weights += 64;
      }
    }
    vst1q_f32(out + row, vmulq_f32(vcvtq_f32_s32(low), vld1q_f32(scale + row)));
    vst1q_f32(out + row + 4, vmulq_f32(vcvtq_f32_s32(high), vld1q_f32(scale + row + 4)));
  }
}

// Route only the two quantized matrix operations in nnet_default.c.
// Float layers and every other part of RNNoise stay on the original code.
static inline void phone_dense(float *out, const int8_t *weights, const float *scale,
                               int rows, int cols, const float *in) {
  if (phone_has_dotprod) phone_dotprod(out, weights, NULL, scale, rows, cols, in);
  else cgemv8x4(out, weights, scale, rows, cols, in);
}

static inline void phone_sparse(float *out, const int8_t *weights, const int *offsets,
                                const float *scale, int rows, int cols, const float *in) {
  if (phone_has_dotprod) phone_dotprod(out, weights, offsets, scale, rows, cols, in);
  else sparse_cgemv8x4(out, weights, offsets, scale, rows, cols, in);
}

#define cgemv8x4 phone_dense
#define sparse_cgemv8x4 phone_sparse
#endif
