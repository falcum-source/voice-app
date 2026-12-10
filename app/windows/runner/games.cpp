// The apps with a window open, for "what you're playing" (lib/activity.dart decides which of them is a game or an app
// you added), with their names and icons.
#include <windows.h>
#include <shellapi.h>
#include <shlobj.h>

#include <iterator>
#include <cwctype>
#include <cwchar>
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

// The program's own name for itself (its version info's FileDescription: "Spotify", "Google Chrome"); "" if it has none.
// Kept per path: the same apps are asked about every 15 seconds.
std::wstring FileDescription(const std::wstring& path) {
  static std::map<std::wstring, std::wstring> known;
  auto found = known.find(path);
  if (found != known.end()) return found->second;
  std::wstring name;
  DWORD ignored = 0;
  const DWORD size = GetFileVersionInfoSizeW(path.c_str(), &ignored);
  std::vector<uint8_t> data(size);
  if (size && GetFileVersionInfoW(path.c_str(), 0, size, data.data())) {
    std::vector<std::wstring> keys;
    struct Language {
      WORD language;
      WORD codepage;
    };
    Language* languages = nullptr;
    UINT languages_size = 0;
    if (VerQueryValueW(data.data(), L"\\VarFileInfo\\Translation", reinterpret_cast<void**>(&languages),
                       &languages_size)) {
      for (UINT i = 0; i < languages_size / sizeof(Language); i++) {
        wchar_t key[64];
        swprintf_s(key, L"\\StringFileInfo\\%04x%04x\\FileDescription", languages[i].language, languages[i].codepage);
        keys.push_back(key);
      }
    }
    keys.push_back(L"\\StringFileInfo\\040904b0\\FileDescription");
    keys.push_back(L"\\StringFileInfo\\040904e4\\FileDescription");
    for (const std::wstring& key : keys) {
      wchar_t* value = nullptr;
      UINT length = 0;
      if (VerQueryValueW(data.data(), key.c_str(), reinterpret_cast<void**>(&value), &length) && value && length > 1) {
        name.assign(value, wcsnlen(value, length));
        while (!name.empty() && iswspace(name.back())) name.pop_back();
        while (!name.empty() && iswspace(name.front())) name.erase(name.begin());
        if (!name.empty()) break;
      }
    }
  }
  if (known.size() > 500) known.clear();
  known[path] = name;
  return name;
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
  found.apps[process_id] = RunningApp{path, title, in_front, covers, FileDescription(path)};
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

bool AppIcon(const std::wstring& path, int size, int* width, int* height, std::vector<uint8_t>* pixels) {
  HICON icon = nullptr;
  if (SHDefExtractIconW(path.c_str(), 0, 0, &icon, nullptr, MAKELONG(size, size)) != S_OK) icon = nullptr;
  if (!icon) {
    SHFILEINFOW info = {};
    if (SHGetFileInfoW(path.c_str(), 0, &info, sizeof(info), SHGFI_ICON | SHGFI_LARGEICON)) icon = info.hIcon;
  }
  if (!icon) return false;
  ICONINFO parts = {};
  bool ok = GetIconInfo(icon, &parts) && parts.hbmColor;
  if (ok) {
    BITMAP shape = {};
    ok = GetObjectW(parts.hbmColor, sizeof(shape), &shape) && shape.bmWidth > 0 && shape.bmHeight > 0;
    const int w = shape.bmWidth, h = shape.bmHeight;
    HDC screen = GetDC(nullptr);
    BITMAPINFO format = {};
    format.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    format.bmiHeader.biWidth = w;
    format.bmiHeader.biHeight = -h;  // top row first
    format.bmiHeader.biPlanes = 1;
    format.bmiHeader.biBitCount = 32;
    format.bmiHeader.biCompression = BI_RGB;
    if (ok) {
      pixels->assign(static_cast<size_t>(w) * h * 4, 0);
      ok = GetDIBits(screen, parts.hbmColor, 0, h, pixels->data(), &format, DIB_RGB_COLORS) == h;
    }
    // An old icon without see-through levels: its mask says which pixels show (black in the mask).
    bool any_alpha = false;
    for (size_t i = 3; ok && i < pixels->size(); i += 4) any_alpha = any_alpha || (*pixels)[i] != 0;
    if (ok && !any_alpha && parts.hbmMask) {
      std::vector<uint8_t> mask(static_cast<size_t>(w) * h * 4, 0);
      if (GetDIBits(screen, parts.hbmMask, 0, h, mask.data(), &format, DIB_RGB_COLORS) == h) {
        for (size_t i = 0; i < mask.size(); i += 4) (*pixels)[i + 3] = mask[i] == 0 ? 255 : 0;
      } else {
        for (size_t i = 3; i < pixels->size(); i += 4) (*pixels)[i] = 255;
      }
    }
    ReleaseDC(nullptr, screen);
    *width = w;
    *height = h;
  }
  if (parts.hbmColor) DeleteObject(parts.hbmColor);
  if (parts.hbmMask) DeleteObject(parts.hbmMask);
  DestroyIcon(icon);
  return ok;
}

}  // namespace desktop
