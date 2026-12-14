#include "../src/screen_sharpen.h"

#include <cassert>

int main() {
  // An edge with flat regions on either side. Borders and stride padding stay untouched.
  constexpr int width = 8, stride = 11, height = 7;
  std::vector<uint8_t> pixels(stride * height, 0xff);
  for (int y = 0; y < height; ++y) {
    for (int x = 0; x < width; ++x) pixels[y * stride + x] = x < 4 ? 60 : 160;
  }
  auto expected = pixels;
  for (int y = 1; y < height - 1; ++y) {
    expected[y * stride + 3] = 52;
    expected[y * stride + 4] = 168;
  }
  libwebrtc::SharpenScreen(pixels.data(), stride, width, height);
  assert(pixels == expected);

  // The result is symmetric across rows and stays inside video range.
  pixels.assign(stride * height, 100);
  pixels[3 * stride + 3] = 230;
  pixels[3 * stride + 5] = 19;
  libwebrtc::SharpenScreen(pixels.data(), stride, width, height);
  assert(pixels[3 * stride + 3] == 235);
  assert(pixels[3 * stride + 5] == 16);
  assert(pixels[2 * stride + 3] == 92 && pixels[4 * stride + 3] == 92);
  assert(pixels[2 * stride + 5] == 108 && pixels[4 * stride + 5] == 108);
  expected = pixels;
  libwebrtc::SharpenScreen(pixels.data(), stride, 2, height);
  libwebrtc::SharpenScreen(pixels.data(), stride, width, 2);
  assert(pixels == expected);
}
