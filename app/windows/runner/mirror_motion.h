#pragma once
#include <algorithm>
#include <cstdint>

namespace mirror {
// Only physical movement inside the mirror can reveal the dock. In particular,
// showing the popup under a stationary mouse must not restart its idle timer.
struct DockMotion {
  uint64_t last = 0, until = 0;
  double progress = 0;

  double Step(uint64_t now, bool inside, bool moved) {
    if (!inside)
      until = 0;
    else if (moved)
      until = now + 1500;
    const auto elapsed = last ? std::min<uint64_t>(now - last, 50) : 0;
    last = now;
    progress = std::clamp(progress + static_cast<double>(elapsed) / (now < until ? 180 : -180), 0.0, 1.0);
    return progress * progress * (3 - 2 * progress);
  }
};
}  // namespace mirror
