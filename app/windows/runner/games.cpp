// The apps with a window open, for "what you're playing" (lib/activity.dart decides which of them is a game or an app
// you added), with their names and icons.
#include <windows.h>
#include <shellapi.h>
#include <shlobj.h>

#include <algorithm>
#include <chrono>
#include <iterator>
#include <cwctype>
#include <cwchar>
#include <map>
#include <set>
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
  // Never freed: another thread than the closing app's may still be looking.
  static std::map<std::wstring, std::wstring>& known = *new std::map<std::wstring, std::wstring>();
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

std::wstring Lower(std::wstring s) {
  std::transform(s.begin(), s.end(), s.begin(), [](wchar_t c) { return static_cast<wchar_t>(std::towlower(c)); });
  return s;
}

// The programs Windows knows as games (lower-case full paths): Game Bar keeps one key per game it recognised, or that
// you told it is a game, under HKCU\System\GameConfigStore\Children, with the program in MatchedExeFullPath. Read
// again at most once a minute.
const std::set<std::wstring>& WindowsGames() {
  static thread_local std::set<std::wstring> games;
  static thread_local std::chrono::steady_clock::time_point read_at;
  static thread_local bool read = false;
  const auto now = std::chrono::steady_clock::now();
  if (read && now - read_at < std::chrono::minutes(1)) return games;
  read = true;
  read_at = now;
  games.clear();
  HKEY children = nullptr;
  if (RegOpenKeyExW(HKEY_CURRENT_USER, L"System\\GameConfigStore\\Children", 0, KEY_READ, &children) != ERROR_SUCCESS) {
    return games;
  }
  wchar_t child[256];
  for (DWORD i = 0; i < 5000; i++) {
    DWORD child_size = static_cast<DWORD>(std::size(child));
    const LONG got = RegEnumKeyExW(children, i, child, &child_size, nullptr, nullptr, nullptr, nullptr);
    if (got == ERROR_NO_MORE_ITEMS) break;
    if (got != ERROR_SUCCESS) continue;
    wchar_t path[MAX_PATH * 2];
    DWORD path_size = sizeof(path);
    if (RegGetValueW(children, child, L"MatchedExeFullPath", RRF_RT_REG_SZ | RRF_RT_REG_EXPAND_SZ, nullptr, path,
                     &path_size) == ERROR_SUCCESS &&
        path[0]) {
      games.insert(Lower(path));
    }
  }
  RegCloseKey(children);
  return games;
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
  // Small windows (tool windows, pop-ups) aren't an app's own. A minimised one (a full-screen game you tabbed out of)
  // is measured as it'll be when it's back: left out, its game stopped showing and its time started over.
  RECT box;
  if (IsIconic(window)) {
    WINDOWPLACEMENT placement = {sizeof(placement)};
    if (!GetWindowPlacement(window, &placement)) return TRUE;
    box = placement.rcNormalPosition;
  } else if (!GetWindowRect(window, &box)) {
    return TRUE;
  }
  if (box.right - box.left < 200 || box.bottom - box.top < 150) return TRUE;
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

// For WindowIcon: the open window of the program at [path] (lower case), and its icon once found.
struct IconSearch {
  std::wstring path;
  HICON icon = nullptr;
};

BOOL CALLBACK EachWindowForIcon(HWND window, LPARAM param) {
  IconSearch& search = *reinterpret_cast<IconSearch*>(param);
  if (!IsWindowVisible(window) || GetWindow(window, GW_OWNER) != nullptr) return TRUE;
  DWORD process_id = 0;
  GetWindowThreadProcessId(window, &process_id);
  if (process_id == 0 || Lower(ExePath(process_id)) != search.path) return TRUE;
  HICON icon = nullptr;
  for (const WPARAM which : {static_cast<WPARAM>(ICON_BIG), static_cast<WPARAM>(ICON_SMALL2)}) {
    DWORD_PTR got = 0;
    if (SendMessageTimeoutW(window, WM_GETICON, which, 0, SMTO_ABORTIFHUNG, 200, &got) && got) {
      icon = reinterpret_cast<HICON>(got);
      break;
    }
  }
  if (!icon) icon = reinterpret_cast<HICON>(GetClassLongPtrW(window, GCLP_HICON));
  if (!icon) return TRUE;
  search.icon = CopyIcon(icon);  // the window's own stays the window's
  return search.icon ? FALSE : TRUE;
}

// The icon an open window of the program at [path] shows (the taskbar's), or null.
HICON WindowIcon(const std::wstring& path) {
  IconSearch search{Lower(path)};
  EnumWindows(EachWindowForIcon, reinterpret_cast<LPARAM>(&search));
  return search.icon;
}

}  // namespace

// Called by the desktop capture thread. Never change the local Windows cursor.
// Game Bar covers borderless games. DirectX can also report exclusive full screen.
extern "C" __declspec(dllexport) BOOL destinova_hide_game_cursor_v1(HWND shared_window) {
  const HWND front = GetForegroundWindow();
  if (!front || (shared_window && front != shared_window)) return FALSE;
  POINT cursor;
  if (!GetCursorPos(&cursor) ||
      MonitorFromPoint(cursor, MONITOR_DEFAULTTONULL) != MonitorFromWindow(front, MONITOR_DEFAULTTONULL)) {
    return FALSE;
  }
  static thread_local HWND last_window = nullptr;
  static thread_local ULONGLONG next_check = 0;
  static thread_local bool hide = false;
  const auto now = GetTickCount64();
  if (front != last_window || now >= next_check) {
    last_window = front;
    next_check = now + 200;
    hide = false;
    if (CoversScreen(front) && !IsIconic(front)) {
      DWORD pid = 0;
      GetWindowThreadProcessId(front, &pid);
      QUERY_USER_NOTIFICATION_STATE state = QUNS_ACCEPTS_NOTIFICATIONS;
      hide = pid != GetCurrentProcessId() &&
             ((SUCCEEDED(SHQueryUserNotificationState(&state)) && state == QUNS_RUNNING_D3D_FULL_SCREEN) ||
              WindowsGames().count(Lower(ExePath(pid))) != 0);
    }
  }
  return hide ? TRUE : FALSE;
}

namespace {

// For SpotifyTitle: the first title of the Spotify app's that names a song.
BOOL CALLBACK EachWindowForSpotify(HWND window, LPARAM param) {
  if (GetWindow(window, GW_OWNER) != nullptr) return TRUE;
  // Not the app's own, first: Windows asks those for their title on their own thread, and the window's could be busy.
  DWORD process_id = 0;
  GetWindowThreadProcessId(window, &process_id);
  if (process_id == 0 || process_id == GetCurrentProcessId()) return TRUE;
  wchar_t title[512] = L"";
  if (GetWindowTextW(window, title, static_cast<int>(std::size(title))) <= 0) return TRUE;
  const std::wstring text = title;
  if (text.find(L" - ") == std::wstring::npos) return TRUE;  // "Spotify", "Spotify Free": nothing playing
  const std::wstring path = Lower(ExePath(process_id));
  const std::wstring exe = L"\\spotify.exe";
  if (path.size() < exe.size() || path.compare(path.size() - exe.size(), exe.size(), exe) != 0) return TRUE;
  *reinterpret_cast<std::wstring*>(param) = text;
  return FALSE;
}

}  // namespace

std::wstring SpotifyTitle() {
  std::wstring found;
  EnumWindows(EachWindowForSpotify, reinterpret_cast<LPARAM>(&found));
  return found;
}

std::vector<RunningApp> RunningApps() {
  Found found{GetForegroundWindow(), GetCurrentProcessId(), {}};
  EnumWindows(EachWindow, reinterpret_cast<LPARAM>(&found));
  // A program in front, full screen with DirectX (Windows' own "a game is running" state), counts as a game too.
  QUERY_USER_NOTIFICATION_STATE state = QUNS_ACCEPTS_NOTIFICATIONS;
  const bool d3d_full_screen = SUCCEEDED(SHQueryUserNotificationState(&state)) && state == QUNS_RUNNING_D3D_FULL_SCREEN;
  const std::set<std::wstring>& games = WindowsGames();
  std::vector<RunningApp> apps;
  for (auto& entry : found.apps) {
    RunningApp& app = entry.second;
    app.game = games.count(Lower(app.path)) > 0 || (d3d_full_screen && app.foreground);
    apps.push_back(std::move(app));
  }
  return apps;
}

bool AppIcon(const std::wstring& path, int size, bool from_window, int* width, int* height,
             std::vector<uint8_t>* pixels) {
  HICON icon = from_window ? WindowIcon(path) : nullptr;
  if (!icon && SHDefExtractIconW(path.c_str(), 0, 0, &icon, nullptr, MAKELONG(size, size)) != S_OK) icon = nullptr;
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
