#include "tray.h"

#include <shellapi.h>
#include <windowsx.h>

#include "resource.h"

namespace tray {
namespace {

constexpr UINT kTrayMessage = WM_APP + 0x54;  // the icon's clicks come to the window as this
constexpr UINT kIconId = 1;
constexpr UINT kOpenCommand = 1;
constexpr UINT kQuitCommand = 2;
constexpr UINT kUpdateCommand = 3;
const UINT kTaskbarCreated = RegisterWindowMessageW(L"TaskbarCreated");

bool shown = false;   // the icon is in the tray
bool hidden = false;  // the window was hidden into the tray (until it's shown again)
std::wstring tip;
std::function<void()> quit;
std::function<void()> check_update;
HICON icon = nullptr;
HWND owner = nullptr;  // the window the icon was added for

NOTIFYICONDATAW Data(HWND window) {
  NOTIFYICONDATAW data = {};
  data.cbSize = sizeof(data);
  data.hWnd = window;
  data.uID = kIconId;
  return data;
}

void Add(HWND window) {
  if (!icon) {
    icon = static_cast<HICON>(LoadImageW(GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON,
                                         GetSystemMetrics(SM_CXSMICON), GetSystemMetrics(SM_CYSMICON), 0));
  }
  NOTIFYICONDATAW data = Data(window);
  data.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP | NIF_SHOWTIP;
  data.uCallbackMessage = kTrayMessage;
  data.hIcon = icon;
  wcsncpy_s(data.szTip, tip.c_str(), _TRUNCATE);
  if (!Shell_NotifyIconW(NIM_ADD, &data)) Shell_NotifyIconW(NIM_MODIFY, &data);  // already there: updated
  data.uVersion = NOTIFYICON_VERSION_4;
  Shell_NotifyIconW(NIM_SETVERSION, &data);
  shown = true;
  owner = window;
}

void Menu(HWND window, int x, int y) {
  HMENU menu = CreatePopupMenu();
  if (!menu) return;
  AppendMenuW(menu, MF_STRING, kOpenCommand, (L"Open " + tip).c_str());
  if (check_update) AppendMenuW(menu, MF_STRING, kUpdateCommand, L"Check for updates");
  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenuW(menu, MF_STRING, kQuitCommand, (L"Quit " + tip).c_str());
  SetMenuDefaultItem(menu, kOpenCommand, FALSE);
  // Without this the menu doesn't close when you click elsewhere.
  SetForegroundWindow(window);
  const UINT flags = TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON |
                     (GetSystemMetrics(SM_MENUDROPALIGNMENT) ? TPM_RIGHTALIGN : TPM_LEFTALIGN);
  const UINT chosen = TrackPopupMenuEx(menu, flags, x, y, window, nullptr);
  PostMessageW(window, WM_NULL, 0, 0);
  DestroyMenu(menu);
  if (chosen == kOpenCommand) {
    ShowWindowAgain(window);
  } else if (chosen == kUpdateCommand && check_update) {
    // The answer shows in the window, so it comes forward first.
    ShowWindowAgain(window);
    check_update();
  } else if (chosen == kQuitCommand && quit) {
    quit();
  }
}

}  // namespace

void Set(HWND window, bool on, const std::wstring& tooltip, std::function<void()> on_quit,
         std::function<void()> on_check_update) {
  tip = tooltip.empty() ? L"Destinova" : tooltip;
  quit = std::move(on_quit);
  check_update = std::move(on_check_update);
  if (on) {
    Add(window);
  } else {
    // Turned off while hidden there: the window comes back, or it couldn't be found again.
    if (hidden) ShowWindowAgain(window);
    Remove();
  }
}

void HideWindow(HWND window) {
  if (!shown) Add(window);
  hidden = true;
  ShowWindow(window, SW_HIDE);
}

void ShowWindowAgain(HWND window) {
  hidden = false;
  if (IsIconic(window)) {
    ShowWindow(window, SW_RESTORE);
  } else {
    ShowWindow(window, SW_SHOW);  // as it was: maximised stays maximised
  }
  SetForegroundWindow(window);
}

bool HiddenInTray(HWND window) { return hidden && !IsWindowVisible(window); }

void WindowShown() { hidden = false; }

bool Handle(HWND window, UINT message, WPARAM wparam, LPARAM lparam) {
  if (message == kTaskbarCreated) {
    if (shown) Add(window);  // Explorer restarted and lost the icon
    return false;            // others may want it too (the taskbar badge)
  }
  if (message != kTrayMessage) return false;
  switch (LOWORD(lparam)) {
    case NIN_SELECT:
    case NIN_KEYSELECT:
      ShowWindowAgain(window);
      break;
    case WM_CONTEXTMENU:
      Menu(window, GET_X_LPARAM(wparam), GET_Y_LPARAM(wparam));
      break;
    default:
      break;
  }
  return true;
}

void SetIcon(HICON new_icon) {
  HICON old = icon;
  icon = new_icon;  // null: Add loads the app's own again
  if (shown && owner) Add(owner);
  if (old && old != icon) DestroyIcon(old);
}

void Remove() {
  if (!shown) return;
  shown = false;
  NOTIFYICONDATAW data = Data(owner);
  Shell_NotifyIconW(NIM_DELETE, &data);
}

}  // namespace tray
