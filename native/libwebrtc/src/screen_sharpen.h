#ifndef LIB_WEBRTC_WIN_SCREEN_SHARPEN_H_
#define LIB_WEBRTC_WIN_SCREEN_SHARPEN_H_

#include <algorithm>
#include <cstdint>
#include <cstring>
#include <vector>

namespace libwebrtc {

// Mild unsharp mask on I420 brightness only. Limit contrast gain to eight video
// levels to keep high-contrast type from developing conspicuous halos.
inline void SharpenScreen(uint8_t* data, int stride, int width, int height) {
  if (width < 3 || height < 3) return;
  // Delay writing each row until its original pixels have been used by the row below.
  std::vector<uint8_t> rows(2 * width);
  auto* previous = rows.data();
  auto* output = previous + width;
  auto* row = data + stride;
  for (int y = 1; y < height - 1; ++y, row += stride) {
    for (int x = 1; x < width - 1; ++x) {
      const int detail = 4 * row[x] - row[x - 1] - row[x + 1] - row[x - stride] - row[x + stride];
      const int value = row[x] + std::clamp(detail / 8, -8, 8);
      output[x] = static_cast<uint8_t>(std::clamp(value, 16, 235));
    }
    if (y > 1) std::memcpy(row - stride + 1, previous + 1, width - 2);
    std::swap(previous, output);
  }
  std::memcpy(row - stride + 1, previous + 1, width - 2);
}

}  // namespace libwebrtc
#endif  // LIB_WEBRTC_WIN_SCREEN_SHARPEN_H_
