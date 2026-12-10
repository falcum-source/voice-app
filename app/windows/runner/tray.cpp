#include "tray.h"

#include <shellapi.h>

#include <string>

#include "resource.h"

namespace tray {
namespace {

constexpr UINT kTrayMessage = WM_APP + 0x60;  // clicks on the icon
constexpr UINT kTrayId = 1;
constexpr UINT kMenuOpen = 1;
constexpr UINT kMenuQuit = 2;

// Explorer started again (it crashed or was restarted): the tray is new and empty, so the icon goes back in.
const UINT kTaskbarCreated = RegisterWindowMessageW(L"TaskbarCreated");

HWND tray_window = nullptr;
HICON icon = nullptr;
bool added = false;
bool quitting = false;
bool shown = false;  // the window has been shown once
std::function<void()> on_quit_chosen;

NOTIFYICONDATAW IconData(HWND window) {
  NOTIFYICONDATAW data = {};
  data.cbSize = sizeof(data);
  data.hWnd = window;
  data.uID = kTrayId;
  return data;
}

void Put(HWND window) {
  if (!icon) {
    // The app's own icon (Runner.rc), at the size the tray draws it.
    icon = static_cast<HICON>(LoadImageW(GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON,
                                         GetSystemMetrics(SM_CXSMICON), GetSystemMetrics(SM_CYSMICON), 0));
  }
  NOTIFYICONDATAW data = IconData(window);
  data.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP | NIF_SHOWTIP;
  data.uCallbackMessage = kTrayMessage;
  data.hIcon = icon;
  // The tooltip: the window's title ("Destinova").
  wchar_t title[64] = L"";
  GetWindowTextW(window, title, ARRAYSIZE(title));
  wcsncpy_s(data.szTip, title[0] ? title : L"Destinova", _TRUNCATE);
  added = Shell_NotifyIconW(NIM_ADD, &data) != FALSE;
  if (added) {
    // The newer way of telling the window about clicks (the menu key and keyboard work too).
    data.uVersion = NOTIFYICON_VERSION_4;
    Shell_NotifyIconW(NIM_SETVERSION, &data);
  }
}

void ShowMenu(HWND window, POINT at) {
  HMENU menu = CreatePopupMenu();
  if (!menu) return;
  AppendMenuW(menu, MF_STRING, kMenuOpen, L"Open Destinova");
  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenuW(menu, MF_STRING, kMenuQuit, L"Quit Destinova");
  SetMenuDefaultItem(menu, kMenuOpen, FALSE);
  // Without this the menu doesn't go away when you click somewhere else.
  SetForegroundWindow(window);
  const UINT align = static_cast<UINT>(GetSystemMetrics(SM_MENUDROPALIGNMENT) ? TPM_RIGHTALIGN : TPM_LEFTALIGN);
  const UINT flags = static_cast<UINT>(TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON) | align;
  const UINT chosen = static_cast<UINT>(TrackPopupMenuEx(menu, flags, at.x, at.y, window, nullptr));
  PostMessageW(window, WM_NULL, 0, 0);
  DestroyMenu(menu);
  if (chosen == kMenuOpen) {
    ShowWindowFromTray(window);
  } else if (chosen == kMenuQuit) {
    // The app hangs up voice and closes the window (window_frame.dart); with nothing listening, it just closes.
    if (on_quit_chosen) {
      on_quit_chosen();
    } else {
      quitting = true;
      PostMessageW(window, WM_CLOSE, 0, 0);
    }
  }
}

}  // namespace

void Add(HWND window, std::function<void()> on_quit) {
  tray_window = window;
  on_quit_chosen = std::move(on_quit);
  if (!added) Put(window);
}

void Remove() {
  if (added && tray_window) {
    NOTIFYICONDATAW data = IconData(tray_window);
    Shell_NotifyIconW(NIM_DELETE, &data);
  }
  added = false;
  tray_window = nullptr;
  on_quit_chosen = nullptr;
  if (icon) DestroyIcon(icon);
  icon = nullptr;
}

bool Handle(HWND window, UINT message, WPARAM wparam, LPARAM lparam) {
  if (message == kTaskbarCreated && tray_window && !quitting) {
    added = false;
    Put(window);
    return false;  // others may want it too
  }
  if (message != kTrayMessage) return false;
  // NOTIFYICON_VERSION_4: what happened in LOWORD(lparam), where (on the screen) in wparam.
  switch (LOWORD(lparam)) {
    case NIN_SELECT:     // clicked
    case NIN_KEYSELECT:  // Enter or Space on it
      ShowWindowFromTray(window);
      break;
    case WM_CONTEXTMENU:  // right-clicked, or the menu key
      ShowMenu(window, POINT{static_cast<short>(LOWORD(wparam)), static_cast<short>(HIWORD(wparam))});
      break;
  }
  return true;
}

void ShowWindowFromTray(HWND window) {
  if (!window || quitting) return;
  if (!IsWindowVisible(window)) ShowWindow(window, SW_SHOW);
  if (IsIconic(window)) ShowWindow(window, SW_RESTORE);
  SetForegroundWindow(window);
}

void SetQuitting(bool value) {
  quitting = value;
  // Gone from the tray at once (the window may take a few seconds to hang up voice, or the app may end without
  // closing it, as an update does).
  if (quitting && added && tray_window) {
    NOTIFYICONDATAW data = IconData(tray_window);
    Shell_NotifyIconW(NIM_DELETE, &data);
    added = false;
  }
}

void Notice(const std::wstring& title, const std::wstring& text) {
  if (!added || !tray_window) return;
  NOTIFYICONDATAW data = IconData(tray_window);
  data.uFlags = NIF_INFO;
  data.dwInfoFlags = NIIF_USER | NIIF_LARGE_ICON;
  data.hBalloonIcon = icon;
  wcsncpy_s(data.szInfoTitle, title.c_str(), _TRUNCATE);
  wcsncpy_s(data.szInfo, text.c_str(), _TRUNCATE);
  Shell_NotifyIconW(NIM_MODIFY, &data);
}

bool Quitting() { return quitting; }

void WindowShown() { shown = true; }

bool InTray(HWND window) { return window && shown && !quitting && !IsWindowVisible(window); }

}  // namespace tray
