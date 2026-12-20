#include "../app/windows/runner/mirror_motion.h"
#include <cassert>

int main() {
  mirror::DockMotion dock;
  assert(dock.Step(1000, true, false) == 0);
  assert(dock.Step(1016, false, true) == 0);
  double entry = dock.Step(1032, true, true);
  assert(entry > 0 && entry < 1);
  for (int i = 1; i < 14; ++i) dock.Step(1032 + 16 * i, true, false);
  // A stationary pointer on the panel counts as idle too.
  assert(dock.Step(2531, true, false) == 1);
  double fading = dock.Step(2547, true, false);
  assert(fading > 0 && fading < 1);
  assert(dock.Step(2563, true, true) > fading);
  // Exit starts the fade without another idle timeout.
  assert(dock.Step(2579, false, true) < 1);
  for (int i = 1; i <= 12; ++i) dock.Step(2579 + 16 * i, false, false);
  assert(dock.Step(2800, true, false) == 0);
}
