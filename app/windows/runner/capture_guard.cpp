#include "capture_guard.h"

#include <algorithm>
#include <vector>

namespace capture_guard {
namespace {

bool sharing = false;
std::vector<HWND> windows;

void Apply(HWND window) {
  // Windows 10 2004 and later; on older ones the call fails and the window shows in captures.
  using SetAffinityFn = BOOL(WINAPI*)(HWND, DWORD);
  static const auto set_affinity = reinterpret_cast<SetAffinityFn>(
      GetProcAddress(GetModuleHandleW(L"user32.dll"), "SetWindowDisplayAffinity"));
  if (set_affinity) set_affinity(window, sharing ? 0x11 /* WDA_EXCLUDEFROMCAPTURE */ : 0 /* WDA_NONE */);
}

// Forgets windows that are gone (or no longer this app's).
void Prune() {
  const DWORD self = GetCurrentProcessId();
  windows.erase(std::remove_if(windows.begin(), windows.end(),
                               [self](HWND w) {
                                 DWORD owner = 0;
                                 return !IsWindow(w) || !GetWindowThreadProcessId(w, &owner) || owner != self;
                               }),
                windows.end());
}

}  // namespace

void Track(HWND window) {
  if (!window) return;
  Prune();
  if (std::find(windows.begin(), windows.end(), window) == windows.end()) windows.push_back(window);
  Apply(window);
}

void SetSharing(bool now) {
  if (now == sharing) return;
  sharing = now;
  Prune();
  for (HWND w : windows) Apply(w);
}

}  // namespace capture_guard
