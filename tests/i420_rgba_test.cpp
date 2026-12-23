// Run with: g++ -std=c++17 -g -O1 -fsanitize=address,undefined tests/i420_rgba_test.cpp -o /tmp/i420 && /tmp/i420
#undef NDEBUG
#include "../native/flutter_webrtc/i420_rgba.h"

#include <cassert>
#include <cstdio>
#include <cstring>
#include <vector>

using Bytes = std::vector<uint8_t>;

namespace {

uint32_t seed = 1;
uint8_t Random() { return static_cast<uint8_t>((seed = seed * 1664525u + 1013904223u) >> 24); }

// A picture whose rows are further apart than they're long, with nothing after the last one: reading past it is seen
// by the address sanitizer.
struct Picture {
  Picture(int w, int h, int gap_y, int gap_uv)
      : width(w), height(h), stride_y(w + gap_y), stride_uv((w + 1) / 2 + gap_uv),
        y(static_cast<size_t>(stride_y) * (h - 1) + w),
        u(static_cast<size_t>(stride_uv) * ((h + 1) / 2 - 1) + (w + 1) / 2), v(u.size()) {
    for (Bytes* plane : {&y, &u, &v}) {
      for (uint8_t& byte : *plane) byte = Random();
    }
  }
  Bytes Convert(bool avx2) const {
    Bytes out(static_cast<size_t>(width) * height * 4, 7);
    i420_rgba::Convert(y.data(), stride_y, u.data(), stride_uv, v.data(), stride_uv, out.data(), width, height, avx2);
    return out;
  }
  Bytes OneByOne() const {
    Bytes out;
    for (int row = 0; row < height; ++row) {
      for (int x = 0; x < width; ++x) {
        uint8_t rgba[4];
        const size_t colour = static_cast<size_t>(row / 2) * stride_uv + x / 2;
        i420_rgba::Pixel(y[static_cast<size_t>(row) * stride_y + x], u[colour], v[colour], rgba);
        out.insert(out.end(), rgba, rgba + 4);
      }
    }
    return out;
  }
  Bytes Half(bool avx2) const {
    Bytes out(static_cast<size_t>(width / 2) * (height / 2) * 4, 7);
    i420_rgba::ConvertHalf(y.data(), stride_y, u.data(), stride_uv, v.data(), stride_uv, out.data(), width, height, avx2);
    return out;
  }
  int width, height, stride_y, stride_uv;
  Bytes y, u, v;
};

// Every four pixels of a whole picture averaged, rounded.
Bytes Averaged(const Bytes& whole, int width, int height) {
  Bytes out;
  const size_t row = static_cast<size_t>(width) * 4;
  for (int y = 0; y + 1 < height; y += 2) {
    for (int x = 0; x + 1 < width; x += 2) {
      const uint8_t* at = whole.data() + y * row + x * 4;
      for (int c = 0; c < 4; ++c) out.push_back(static_cast<uint8_t>((at[c] + at[c + 4] + at[c + row] + at[c + row + 4] + 2) / 4));
    }
  }
  return out;
}

uint32_t Checksum(const Bytes& bytes) {
  uint32_t sum = 2166136261u;
  for (uint8_t byte : bytes) sum = (sum ^ byte) * 16777619u;
  return sum;
}

}  // namespace

int main() {
  const bool avx2 = i420_rgba::HasAvx2();
  if (!avx2) std::puts("no AVX2 on this computer: that way isn't tried");

  // Every colour there is: 4096 x 4096 pixels, each block of four with its own colour sample.
  Picture all(4096, 4096, 0, 0);
  for (int row = 0; row < 2048; ++row) {
    for (int x = 0; x < 2048; ++x) {
      const int i = row * 2048 + x;
      all.u[i] = static_cast<uint8_t>(i >> 6);
      all.v[i] = static_cast<uint8_t>(i >> 14);
      for (int k = 0; k < 4; ++k) all.y[(2 * row + k / 2) * 4096 + 2 * x + k % 2] = static_cast<uint8_t>((i & 63) * 4 + k);
    }
  }
  const Bytes expected = all.OneByOne();
  // What WebRTC's own ConvertToARGB made of this picture (libwebrtc m150, as Destinova has on Windows).
  assert(Checksum(expected) == 2317691875u);
  assert(all.Convert(false) == expected);
  if (avx2) assert(all.Convert(true) == expected);

  // Every width around the steps of 16 and 64 pixels, odd heights and gaps between the rows.
  for (int width = 1; width <= 260; ++width) {
    const Picture some(width, 1 + width % 7, width % 5 * 13, width % 3 * 9);
    const Bytes wanted = some.OneByOne();
    assert(some.Convert(false) == wanted);
    if (avx2) assert(some.Convert(true) == wanted);
  }

  // Half the size: every colour, then every even width around the step of 64 pixels.
  assert(all.Half(false) == Averaged(expected, 4096, 4096));
  if (avx2) assert(all.Half(true) == Averaged(expected, 4096, 4096));
  for (int width = 2; width <= 260; width += 2) {
    const Picture some(width, 2 + width % 8, width % 5 * 13, width % 3 * 9);
    const Bytes wanted = Averaged(some.OneByOne(), some.width, some.height);
    assert(some.Half(false) == wanted);
    if (avx2) assert(some.Half(true) == wanted);
  }
  assert(i420_rgba::HalfIsEnough(2560, 1440, 853) == avx2);
  assert(!i420_rgba::HalfIsEnough(2560, 1440, 854));
  assert(!i420_rgba::HalfIsEnough(2560, 1440, 0));
  assert(!i420_rgba::HalfIsEnough(1280, 720, 200));
  assert(!i420_rgba::HalfIsEnough(1919, 1080, 200) && !i420_rgba::HalfIsEnough(1920, 1081, 200));
  std::puts("i420_rgba: ok");
}
