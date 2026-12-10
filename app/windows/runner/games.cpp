// The apps with a window open, for "what you're playing" (lib/activity.dart decides which of them is a game).
#include <windows.h>

#include <iterator>
#include <map>
#include <string>
#include <vector>

#include "desktop.h"

namespace desktop {
namespace {

struct Found {
  HWND foreground;
  DWORD own_process;
  std::map<DWORD, RunningApp> apps;  // by process id
};

std::wstring ExePath(DWORD process_id) {
  HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, process_id);
  if (!process) return L"";
  wchar_t path[MAX_PATH * 2];
  DWORD size = static_cast<DWORD>(std::size(path));
  std::wstring got;
  if (QueryFullProcessImageNameW(process, 0, path, &size)) got.assign(path, size);
  CloseHandle(process);
  return got;
}

// Whether [window] covers the whole of its screen (a full-screen or borderless game).
bool CoversScreen(HWND window) {
  RECT box;
  if (!GetWindowRect(window, &box)) return false;
  MONITORINFO screen = {sizeof(screen)};
  if (!GetMonitorInfoW(MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST), &screen)) return false;
  return box.left <= screen.rcMonitor.left && box.top <= screen.rcMonitor.top && box.right >= screen.rcMonitor.right &&
         box.bottom >= screen.rcMonitor.bottom;
}

BOOL CALLBACK EachWindow(HWND window, LPARAM param) {
  Found& found = *reinterpret_cast<Found*>(param);
  if (!IsWindowVisible(window) || GetWindow(window, GW_OWNER) != nullptr) return TRUE;
  RECT box;
  if (!GetWindowRect(window, &box) || box.right - box.left < 200 || box.bottom - box.top < 150) return TRUE;
  DWORD process_id = 0;
  GetWindowThreadProcessId(window, &process_id);
  if (process_id == 0 || process_id == found.own_process) return TRUE;
  wchar_t title[256] = L"";
  GetWindowTextW(window, title, static_cast<int>(std::size(title)));
  const bool in_front = window == found.foreground;
  const bool covers = CoversScreen(window);
  auto known = found.apps.find(process_id);
  if (known != found.apps.end()) {
    // The same app's other windows: it's in front or full screen if any of them is; the first titled one names it.
    known->second.foreground = known->second.foreground || in_front;
    known->second.fullscreen = known->second.fullscreen || covers;
    if (known->second.title.empty()) known->second.title = title;
    return TRUE;
  }
  const std::wstring path = ExePath(process_id);
  if (path.empty()) return TRUE;
  found.apps[process_id] = RunningApp{path, title, in_front, covers};
  return TRUE;
}

}  // namespace

std::vector<RunningApp> RunningApps() {
  Found found{GetForegroundWindow(), GetCurrentProcessId(), {}};
  EnumWindows(EachWindow, reinterpret_cast<LPARAM>(&found));
  std::vector<RunningApp> apps;
  for (auto& entry : found.apps) apps.push_back(std::move(entry.second));
  return apps;
}

}  // namespace desktop
