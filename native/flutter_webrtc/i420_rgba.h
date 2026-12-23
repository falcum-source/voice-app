#pragma once

#include <cstddef>
#include <cstdint>

#if defined(_M_X64) || defined(__x86_64__)
#define I420_RGBA_X64
#include <immintrin.h>
#ifdef _MSC_VER
#include <intrin.h>
#endif
#endif

// Turns a decoded picture (I420) into the RGBA Flutter draws, straight from the decoder's memory. WebRTC's own
// ConvertToARGB first copies the whole picture twice, each time into fresh memory. The bytes are the same as its
// (libyuv's BT.601 numbers, one colour sample for each four pixels): tests/i420_rgba_test.cpp.
namespace i420_rgba {

inline uint8_t ToByte(int value) {
  return static_cast<uint8_t>(value < 0 ? 0 : value > 255 ? 255 : value);
}

// The colour every way below gives: the vector ones do this same sum for many pixels at once.
inline void Pixel(uint8_t y, uint8_t u, uint8_t v, uint8_t* rgba) {
  const int light = static_cast<int>((y * 0x0101u * 18997u) >> 16) - 1160;
  const int cb = u - 128;
  const int cr = v - 128;
  rgba[0] = ToByte((light + 102 * cr) >> 6);
  rgba[1] = ToByte((light - (25 * cb + 52 * cr)) >> 6);
  rgba[2] = ToByte((light + 128 * cb) >> 6);
  rgba[3] = 255;
}

// One row from pixel [x] on.
inline void Row(const uint8_t* y, const uint8_t* u, const uint8_t* v, uint8_t* rgba, int x, int width) {
  for (; x < width; ++x) Pixel(y[x], u[x / 2], v[x / 2], rgba + 4 * static_cast<size_t>(x));
}

// One row of the half-size picture from two rows of the whole one, [width] pixels wide here, from pixel [x] on. Each
// pixel gets its colour first, then every four are averaged: as a graphics card makes its first smaller copy.
inline void HalfRow(const uint8_t* y0, const uint8_t* y1, const uint8_t* u, const uint8_t* v, uint8_t* rgba, int x,
                    int width) {
  for (; x < width; ++x) {
    uint8_t four[16];
    Pixel(y0[2 * x], u[x], v[x], four);
    Pixel(y0[2 * x + 1], u[x], v[x], four + 4);
    Pixel(y1[2 * x], u[x], v[x], four + 8);
    Pixel(y1[2 * x + 1], u[x], v[x], four + 12);
    uint8_t* out = rgba + 4 * static_cast<size_t>(x);
    for (int c = 0; c < 4; ++c) out[c] = static_cast<uint8_t>((four[c] + four[c + 4] + four[c + 8] + four[c + 12] + 2) >> 2);
  }
}

#ifdef I420_RGBA_X64
// Every x64 processor has SSE2. Both ways below return where they stopped, less than one step before the row's end, and
// never read or write past it.
inline int RowSse2(const uint8_t* y, const uint8_t* u, const uint8_t* v, uint8_t* rgba, int x, int width) {
  const __m128i zero = _mm_setzero_si128();
  const __m128i middle = _mm_set1_epi16(128);
  const __m128i scale = _mm_set1_epi16(18997);
  const __m128i black = _mm_set1_epi16(1160);
  const __m128i opaque = _mm_set1_epi8(-1);
  const auto load = [](const uint8_t* from) { return _mm_loadu_si128(reinterpret_cast<const __m128i*>(from)); };
  const auto colour = [&](const uint8_t* from) {
    const __m128i eight = _mm_loadl_epi64(reinterpret_cast<const __m128i*>(from));
    return _mm_sub_epi16(_mm_unpacklo_epi8(eight, zero), middle);
  };
  const auto light = [&](__m128i twice) { return _mm_sub_epi16(_mm_mulhi_epu16(twice, scale), black); };
  // A colour sample's part goes to two pixels next to each other.
  const auto add = [](__m128i low, __m128i high, __m128i part) {
    return _mm_packus_epi16(_mm_srai_epi16(_mm_adds_epi16(low, _mm_unpacklo_epi16(part, part)), 6),
                            _mm_srai_epi16(_mm_adds_epi16(high, _mm_unpackhi_epi16(part, part)), 6));
  };
  for (; x + 16 <= width; x += 16) {
    const __m128i cb = colour(u + x / 2);
    const __m128i cr = colour(v + x / 2);
    const __m128i bright = load(y + x);
    const __m128i low = light(_mm_unpacklo_epi8(bright, bright));
    const __m128i high = light(_mm_unpackhi_epi8(bright, bright));
    const __m128i green =
        _mm_add_epi16(_mm_mullo_epi16(cb, _mm_set1_epi16(-25)), _mm_mullo_epi16(cr, _mm_set1_epi16(-52)));
    const __m128i r = add(low, high, _mm_mullo_epi16(cr, _mm_set1_epi16(102)));
    const __m128i g = add(low, high, green);
    const __m128i b = add(low, high, _mm_slli_epi16(cb, 7));
    const __m128i rg0 = _mm_unpacklo_epi8(r, g);
    const __m128i rg1 = _mm_unpackhi_epi8(r, g);
    const __m128i ba0 = _mm_unpacklo_epi8(b, opaque);
    const __m128i ba1 = _mm_unpackhi_epi8(b, opaque);
    __m128i* out = reinterpret_cast<__m128i*>(rgba + 4 * static_cast<size_t>(x));
    _mm_storeu_si128(out, _mm_unpacklo_epi16(rg0, ba0));
    _mm_storeu_si128(out + 1, _mm_unpackhi_epi16(rg0, ba0));
    _mm_storeu_si128(out + 2, _mm_unpacklo_epi16(rg1, ba1));
    _mm_storeu_si128(out + 3, _mm_unpackhi_epi16(rg1, ba1));
  }
  return x;
}

// Compiled for AVX2 in a plugin that isn't, so never made part of another function: only called where HasAvx2 says yes.
// The warning (an error here) asks to build everything for AVX.
#ifdef _MSC_VER
#pragma warning(push)
#pragma warning(disable : 4752)
#define I420_RGBA_AVX2 __declspec(noinline)
#else
#define I420_RGBA_AVX2 __attribute__((noinline, target("avx2")))
#endif

// 64 pixels a step, so that the colour is read 32 bytes at a time too: the older 16-byte instructions a smaller load
// can turn into are slow next to these.
I420_RGBA_AVX2 inline int RowAvx2(const uint8_t* y, const uint8_t* u, const uint8_t* v, uint8_t* rgba, int width) {
  const __m256i zero = _mm256_setzero_si256();
  const __m256i middle = _mm256_set1_epi16(128);
  const __m256i scale = _mm256_set1_epi16(18997);
  const __m256i black = _mm256_set1_epi16(1160);
  const __m256i opaque = _mm256_set1_epi8(-1);
  int x = 0;
  for (; x + 64 <= width; x += 64) {
    // Unpacking goes by halves of 16 bytes: swapping the middle two eights first keeps the samples in order.
    const __m256i blue = _mm256_permute4x64_epi64(_mm256_loadu_si256(reinterpret_cast<const __m256i*>(u + x / 2)), 0xD8);
    const __m256i red = _mm256_permute4x64_epi64(_mm256_loadu_si256(reinterpret_cast<const __m256i*>(v + x / 2)), 0xD8);
    for (int half = 0; half < 2; ++half) {
      const __m256i cb = _mm256_sub_epi16(half ? _mm256_unpackhi_epi8(blue, zero) : _mm256_unpacklo_epi8(blue, zero), middle);
      const __m256i cr = _mm256_sub_epi16(half ? _mm256_unpackhi_epi8(red, zero) : _mm256_unpacklo_epi8(red, zero), middle);
      const __m256i bright = _mm256_loadu_si256(reinterpret_cast<const __m256i*>(y + x + 32 * half));
      const __m256i low = _mm256_sub_epi16(_mm256_mulhi_epu16(_mm256_unpacklo_epi8(bright, bright), scale), black);
      const __m256i high = _mm256_sub_epi16(_mm256_mulhi_epu16(_mm256_unpackhi_epi8(bright, bright), scale), black);
      const __m256i to_r = _mm256_mullo_epi16(cr, _mm256_set1_epi16(102));
      const __m256i to_g = _mm256_add_epi16(_mm256_mullo_epi16(cb, _mm256_set1_epi16(-25)),
                                            _mm256_mullo_epi16(cr, _mm256_set1_epi16(-52)));
      const __m256i to_b = _mm256_slli_epi16(cb, 7);
      const __m256i r = _mm256_packus_epi16(
          _mm256_srai_epi16(_mm256_adds_epi16(low, _mm256_unpacklo_epi16(to_r, to_r)), 6),
          _mm256_srai_epi16(_mm256_adds_epi16(high, _mm256_unpackhi_epi16(to_r, to_r)), 6));
      const __m256i g = _mm256_packus_epi16(
          _mm256_srai_epi16(_mm256_adds_epi16(low, _mm256_unpacklo_epi16(to_g, to_g)), 6),
          _mm256_srai_epi16(_mm256_adds_epi16(high, _mm256_unpackhi_epi16(to_g, to_g)), 6));
      const __m256i b = _mm256_packus_epi16(
          _mm256_srai_epi16(_mm256_adds_epi16(low, _mm256_unpacklo_epi16(to_b, to_b)), 6),
          _mm256_srai_epi16(_mm256_adds_epi16(high, _mm256_unpackhi_epi16(to_b, to_b)), 6));
      const __m256i rg0 = _mm256_unpacklo_epi8(r, g);
      const __m256i rg1 = _mm256_unpackhi_epi8(r, g);
      const __m256i ba0 = _mm256_unpacklo_epi8(b, opaque);
      const __m256i ba1 = _mm256_unpackhi_epi8(b, opaque);
      const __m256i p0 = _mm256_unpacklo_epi16(rg0, ba0);
      const __m256i p1 = _mm256_unpackhi_epi16(rg0, ba0);
      const __m256i p2 = _mm256_unpacklo_epi16(rg1, ba1);
      const __m256i p3 = _mm256_unpackhi_epi16(rg1, ba1);
      __m256i* out = reinterpret_cast<__m256i*>(rgba + 4 * static_cast<size_t>(x + 32 * half));
      _mm256_storeu_si256(out, _mm256_permute2x128_si256(p0, p1, 0x20));
      _mm256_storeu_si256(out + 1, _mm256_permute2x128_si256(p2, p3, 0x20));
      _mm256_storeu_si256(out + 2, _mm256_permute2x128_si256(p0, p1, 0x31));
      _mm256_storeu_si256(out + 3, _mm256_permute2x128_si256(p2, p3, 0x31));
    }
  }
  _mm256_zeroupper();
  return x;
}

// HalfRow, 32 pixels of the half-size picture a step.
I420_RGBA_AVX2 inline int HalfRowAvx2(const uint8_t* y0, const uint8_t* y1, const uint8_t* u, const uint8_t* v,
                                      uint8_t* rgba, int width) {
  const __m256i zero = _mm256_setzero_si256();
  const __m256i middle = _mm256_set1_epi16(128);
  const __m256i scale = _mm256_set1_epi16(18997);
  const __m256i black = _mm256_set1_epi16(1160);
  const __m256i ones = _mm256_set1_epi8(1);
  const __m256i opaque = _mm256_slli_epi16(_mm256_set1_epi16(255), 8);
  int x = 0;
  for (; x + 32 <= width; x += 32) {
    const __m256i blue = _mm256_permute4x64_epi64(_mm256_loadu_si256(reinterpret_cast<const __m256i*>(u + x)), 0xD8);
    const __m256i red = _mm256_permute4x64_epi64(_mm256_loadu_si256(reinterpret_cast<const __m256i*>(v + x)), 0xD8);
    for (int half = 0; half < 2; ++half) {
      const __m256i cb = _mm256_sub_epi16(half ? _mm256_unpackhi_epi8(blue, zero) : _mm256_unpacklo_epi8(blue, zero), middle);
      const __m256i cr = _mm256_sub_epi16(half ? _mm256_unpackhi_epi8(red, zero) : _mm256_unpacklo_epi8(red, zero), middle);
      const __m256i to_r = _mm256_mullo_epi16(cr, _mm256_set1_epi16(102));
      const __m256i to_g = _mm256_add_epi16(_mm256_mullo_epi16(cb, _mm256_set1_epi16(-25)),
                                            _mm256_mullo_epi16(cr, _mm256_set1_epi16(-52)));
      const __m256i to_b = _mm256_slli_epi16(cb, 7);
      __m256i r = _mm256_set1_epi16(2);
      __m256i g = r;
      __m256i b = r;
      for (int second = 0; second < 2; ++second) {
        const uint8_t* y = (second ? y1 : y0) + 2 * static_cast<size_t>(x) + 32 * static_cast<size_t>(half);
        const __m256i bright = _mm256_loadu_si256(reinterpret_cast<const __m256i*>(y));
        const __m256i low = _mm256_sub_epi16(_mm256_mulhi_epu16(_mm256_unpacklo_epi8(bright, bright), scale), black);
        const __m256i high = _mm256_sub_epi16(_mm256_mulhi_epu16(_mm256_unpackhi_epi8(bright, bright), scale), black);
        const __m256i some_r = _mm256_packus_epi16(
            _mm256_srai_epi16(_mm256_adds_epi16(low, _mm256_unpacklo_epi16(to_r, to_r)), 6),
            _mm256_srai_epi16(_mm256_adds_epi16(high, _mm256_unpackhi_epi16(to_r, to_r)), 6));
        const __m256i some_g = _mm256_packus_epi16(
            _mm256_srai_epi16(_mm256_adds_epi16(low, _mm256_unpacklo_epi16(to_g, to_g)), 6),
            _mm256_srai_epi16(_mm256_adds_epi16(high, _mm256_unpackhi_epi16(to_g, to_g)), 6));
        const __m256i some_b = _mm256_packus_epi16(
            _mm256_srai_epi16(_mm256_adds_epi16(low, _mm256_unpacklo_epi16(to_b, to_b)), 6),
            _mm256_srai_epi16(_mm256_adds_epi16(high, _mm256_unpackhi_epi16(to_b, to_b)), 6));
        // The sum of each two pixels next to each other.
        r = _mm256_add_epi16(r, _mm256_maddubs_epi16(some_r, ones));
        g = _mm256_add_epi16(g, _mm256_maddubs_epi16(some_g, ones));
        b = _mm256_add_epi16(b, _mm256_maddubs_epi16(some_b, ones));
      }
      const __m256i rg = _mm256_or_si256(_mm256_srli_epi16(r, 2), _mm256_slli_epi16(_mm256_srli_epi16(g, 2), 8));
      const __m256i ba = _mm256_or_si256(_mm256_srli_epi16(b, 2), opaque);
      const __m256i p0 = _mm256_unpacklo_epi16(rg, ba);
      const __m256i p1 = _mm256_unpackhi_epi16(rg, ba);
      __m256i* out = reinterpret_cast<__m256i*>(rgba + 4 * static_cast<size_t>(x + 16 * half));
      _mm256_storeu_si256(out, _mm256_permute2x128_si256(p0, p1, 0x20));
      _mm256_storeu_si256(out + 1, _mm256_permute2x128_si256(p0, p1, 0x31));
    }
  }
  _mm256_zeroupper();
  return x;
}
#ifdef _MSC_VER
#pragma warning(pop)
#endif

// Both the processor and Windows (which keeps the wide registers between programs) have to know AVX2.
inline bool HasAvx2() {
#ifdef _MSC_VER
  static const bool has = [] {
    int info[4] = {};
    __cpuid(info, 0);
    if (info[0] < 7) return false;
    __cpuid(info, 1);
    const int avx = (1 << 27) | (1 << 28);
    if ((info[2] & avx) != avx || (_xgetbv(0) & 6) != 6) return false;
    __cpuidex(info, 7, 0);
    return (info[1] & (1 << 5)) != 0;
  }();
  return has;
#else
  return __builtin_cpu_supports("avx2") != 0;
#endif
}
#else
inline bool HasAvx2() { return false; }
#endif

// The whole picture, [width] by [height], into [rgba] with no gaps between its rows.
inline void Convert(const uint8_t* y, int stride_y, const uint8_t* u, int stride_u, const uint8_t* v, int stride_v,
                    uint8_t* rgba, int width, int height, bool avx2 = HasAvx2()) {
  for (int row = 0; row < height; ++row) {
    int x = 0;
#ifdef I420_RGBA_X64
    if (avx2) x = RowAvx2(y, u, v, rgba, width);
    x = RowSse2(y, u, v, rgba, x, width);
#endif
    Row(y, u, v, rgba, x, width);
    y += stride_y;
    if (row % 2) {
      u += stride_u;
      v += stride_v;
    }
    rgba += 4 * static_cast<size_t>(width);
  }
}

// Whether a picture shown [shown] of the screen's pixels wide looks the same made from its half-size one: at a third of
// its size or less, Flutter's drawing only uses smaller copies of it, and the half-size picture is the first of those.
// Only for big pictures (not a camera's) with even sides, and where it's quick.
inline bool HalfIsEnough(int width, int height, int shown) {
  return shown > 0 && width >= 1600 && width / 3 >= shown && width % 2 == 0 && height % 2 == 0 && HasAvx2();
}

// The picture at half its [width] and [height], which are even: a quarter of the bytes Convert writes.
inline void ConvertHalf(const uint8_t* y, int stride_y, const uint8_t* u, int stride_u, const uint8_t* v, int stride_v,
                        uint8_t* rgba, int width, int height, bool avx2 = HasAvx2()) {
  for (int row = 0; row < height / 2; ++row) {
    int x = 0;
#ifdef I420_RGBA_X64
    if (avx2) x = HalfRowAvx2(y, y + stride_y, u, v, rgba, width / 2);
#endif
    HalfRow(y, y + stride_y, u, v, rgba, x, width / 2);
    y += 2 * static_cast<ptrdiff_t>(stride_y);
    u += stride_u;
    v += stride_v;
    rgba += 4 * static_cast<size_t>(width / 2);
  }
}

}  // namespace i420_rgba
