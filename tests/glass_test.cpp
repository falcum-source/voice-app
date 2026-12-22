// Run on any host with: c++ -std=c++17 tests/glass_test.cpp -o /tmp/glass_test && /tmp/glass_test
#include "../app/windows/runner/glass.h"

#include <cassert>
#include <string>

using glass::Result;
using glass::Style;

struct Compositor {
  std::string calls;
  bool backdrop_ok = true, accent_ok = true, extend_ok = true;

  Result Apply(Style requested, bool active = true, bool reset = true) {
    calls.clear();
    auto record = [this](const std::string& call) {
      if (!calls.empty()) calls += " ";
      calls += call;
    };
    auto accent = [&](int state, unsigned int tint) {
      assert(tint == (state == 4 ? 0x01000000u : 0u));
      record("accent" + std::to_string(state));
      return accent_ok;
    };
    auto backdrop = [&](int type) {
      record("backdrop" + std::to_string(type));
      return backdrop_ok;
    };
    auto extend = [&](bool on) {
      record(on ? "extend" : "retract");
      return !on || extend_ok;
    };
    return glass::Apply(requested, active, reset, accent, backdrop, extend);
  }
};

int main() {
  Compositor windows;
  assert(windows.Apply(Style::Acrylic) == Result::Applied);
  assert(windows.calls == "accent0 backdrop1 extend backdrop3");
  // No active appearance available. Use live blur, then recover the requested style on focus.
  assert(windows.Apply(Style::Acrylic, false, false) == Result::Applied);
  assert(windows.calls == "accent0 backdrop1 retract accent4");
  assert(windows.Apply(Style::Acrylic, true, false) == Result::Applied);
  assert(windows.calls == "accent0 extend backdrop3");

  // Switching away from a system backdrop must remove it before the new accent goes on.
  assert(windows.Apply(Style::Clear) == Result::Applied);
  assert(windows.calls == "accent0 backdrop1 retract accent4");
  assert(windows.Apply(Style::Plain) == Result::Applied);
  assert(windows.calls == "accent0 backdrop1 retract accent2");
  // The custom blur is under the window: the window itself is as clear as with Plain.
  assert(windows.Apply(Style::Custom) == Result::Applied);
  assert(windows.calls == "accent0 backdrop1 retract accent2");
  assert(windows.Apply(Style::Wallpaper) == Result::Applied);
  assert(windows.calls == "accent0 backdrop1 extend backdrop2");
  assert(windows.Apply(Style::Off) == Result::Applied);
  assert(windows.calls == "accent0 backdrop1 retract");

  // A failed frame extension or a rejected backdrop must not strand the window on grey.
  windows.extend_ok = false;
  assert(windows.Apply(Style::Acrylic) == Result::UsingClear);
  assert(windows.calls == "accent0 backdrop1 extend backdrop1 retract accent4");
  windows.extend_ok = true;
  windows.backdrop_ok = false;
  assert(windows.Apply(Style::Acrylic) == Result::UsingClear);
  assert(windows.calls == "accent0 backdrop1 extend backdrop3 backdrop1 retract accent4");
  assert(windows.Apply(Style::Wallpaper) == Result::Failed);
  assert(windows.calls == "accent0 backdrop1 extend backdrop2");  // Don't reveal windows in wallpaper-only mode.
  assert(windows.Apply(Style::Blur) == Result::Applied);  // Windows 10, no system backdrop API.
  assert(windows.calls == "accent0 backdrop1 extend accent3");
  windows.accent_ok = false;
  for (auto style : {Style::Acrylic, Style::Clear, Style::Plain, Style::Custom, Style::Blur}) {
    assert(windows.Apply(style) == Result::Failed);
  }
}
