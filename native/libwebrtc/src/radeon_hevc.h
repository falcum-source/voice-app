#pragma once

#include <cstddef>
#include <cstdint>
#include <vector>

namespace destinova {
// Scan Annex B once, without allocating an offset table for each frame.
// Header-only samples update the cache without marking a picture as random access.
struct HevcUnits {
  bool key = false;
  bool vps = false;
  bool sps = false;
  bool pps = false;
};

inline HevcUnits ScanHevc(const uint8_t* bytes, size_t size,
                          std::vector<uint8_t>& vps,
                          std::vector<uint8_t>& sps,
                          std::vector<uint8_t>& pps) {
  HevcUnits units;
  size_t first = size;
  auto finish = [&](size_t end) {
    if (first >= end) return;
    const unsigned kind = (bytes[first] >> 1) & 63;
    if (kind >= 16 && kind <= 23) units.key = true;
    if (kind == 32) {
      units.vps = true;
      vps.assign(bytes + first, bytes + end);
    } else if (kind == 33) {
      units.sps = true;
      sps.assign(bytes + first, bytes + end);
    } else if (kind == 34) {
      units.pps = true;
      pps.assign(bytes + first, bytes + end);
    }
  };
  for (size_t i = 2; i < size; ++i) {
    if (bytes[i] != 1 || bytes[i - 1] || bytes[i - 2]) continue;
    finish(i >= 3 && bytes[i - 3] == 0 ? i - 3 : i - 2);
    first = i + 1;
    i += 2;
  }
  finish(size);
  return units;
}
}  // namespace destinova
