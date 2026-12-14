// Export image operations for Dart FFI from the app (Windows/iOS) or the
// Android shared library. Rust archive symbols themselves can remain hidden.
#pragma once
#include <stdint.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif
void gif_indices_rs(const uint8_t*, const uint8_t*, uint8_t*, uint32_t*, size_t, size_t);

void gif_resize_rs(const uint8_t*, uint8_t*, size_t, size_t, size_t, size_t);

#ifdef _WIN32
#define DESTINOVA_GIF_EXPORT __declspec(dllexport)
#else
#define DESTINOVA_GIF_EXPORT __attribute__((visibility("default"), used))
#endif
DESTINOVA_GIF_EXPORT
void destinova_gif_resize_v1(const uint8_t* input, uint8_t* output, size_t width, size_t height,
                             size_t w, size_t h) {
  gif_resize_rs(input, output, width, height, w, h);
}

DESTINOVA_GIF_EXPORT
void destinova_gif_indices_v1(const uint8_t* palette, const uint8_t* input, uint8_t* output,
                              uint32_t* cache, size_t pixels, size_t channels) {
  gif_indices_rs(palette, input, output, cache, pixels, channels);
}
#undef DESTINOVA_GIF_EXPORT
#ifdef __cplusplus
}
#endif
