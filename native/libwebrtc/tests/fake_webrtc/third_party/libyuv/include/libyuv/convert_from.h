#pragma once
#include <cstdint>
#include <cstring>
namespace libyuv {
inline int I420ToNV12(const uint8_t* y, int, const uint8_t*, int, const uint8_t*, int, uint8_t* dst, int, uint8_t* uv,
                      int, int width, int height) {
  std::memcpy(dst, y, width * height);
  std::memset(uv, 128, width * height / 2);
  return 0;
}
}  // namespace libyuv
