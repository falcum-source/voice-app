#pragma once
#include <chrono>
#include <cstdint>
namespace webrtc {
inline int64_t TimeMillis() {
  return std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::steady_clock::now().time_since_epoch())
      .count();
}
}  // namespace webrtc
