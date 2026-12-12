#include "chat_window.h"

#include <dwmapi.h>
#include "capture_guard.h"
#include <flutter_windows.h>

#include <algorithm>
#include <utility>

namespace chat_window {
namespace {

// Not in Flutter's public header yet (flutter_windows_internal.h): a view of an engine that's already running,
// without taking the engine over. Looked up at run time, so an engine without them only means no in-game chat.
struct ViewControllerProperties {
  int width;
  int height;
};
using EngineForIdFn = FlutterDesktopEngineRef (*)(int64_t);
using CreateViewControllerFn = FlutterDesktopViewControllerRef (*)(FlutterDesktopEngineRef,
                                                                   const ViewControllerProperties*);

constexpr wchar_t kClassName[] = L"DestinovaGameChat";

HWND window = nullptr;
HWND content = nullptr;  // the view's own window, filling [window]
FlutterDesktopViewControllerRef controller = nullptr;
int64_t view_id = -1;
HWND game = nullptr;  // the window that was in front, for the keyboard back
RECT opened = {0, 0, 0, 0};
// Where it was last dragged to, from its screen's top left (none yet: on the right, in the middle).
bool moved = false;
POINT offset = {0, 0};
std::function<void()> close_asked;
bool handed_back = false;  // the game was given the keyboard as the box closes (HandBack)

bool OursInFront() {
  DWORD process = 0;
  HWND front = GetForegroundWindow();
  if (front) GetWindowThreadProcessId(front, &process);
  return front && process == GetCurrentProcessId();
}

UINT MonitorDpi(HMONITOR monitor) {
  using GetDpiForMonitorFn = HRESULT(WINAPI*)(HMONITOR, int, UINT*, UINT*);
  static const auto get_dpi = [] {
    HMODULE shcore = LoadLibraryW(L"shcore.dll");
    return shcore ? reinterpret_cast<GetDpiForMonitorFn>(GetProcAddress(shcore, "GetDpiForMonitor")) : nullptr;
  }();
  UINT x = 96, y = 96;
  if (get_dpi && SUCCEEDED(get_dpi(monitor, 0 /* MDT_EFFECTIVE_DPI */, &x, &y)) && x > 0) return x;
  return 96;
}

// Brings [to] in front of the game with the keyboard. Windows only lets the app in front (or the one that had the
// last input) do that, and the shortcut's key went to the game: joining the game's input for a moment lets it.
void TakeForeground(HWND to) {
  HWND front = GetForegroundWindow();
  const DWORD own = GetCurrentThreadId();
  const DWORD theirs = front ? GetWindowThreadProcessId(front, nullptr) : 0;
  const bool joined = theirs && theirs != own && AttachThreadInput(theirs, own, TRUE);
  BringWindowToTop(to);
  SetForegroundWindow(to);
  if (joined) AttachThreadInput(theirs, own, FALSE);
  if (GetForegroundWindow() != to) {
    // Still refused: a tap of Alt counts as input of ours.
    INPUT alt[2] = {};
    alt[0].type = alt[1].type = INPUT_KEYBOARD;
    alt[0].ki.wVk = alt[1].ki.wVk = VK_MENU;
    alt[1].ki.dwFlags = KEYEVENTF_KEYUP;
    SendInput(2, alt, sizeof(INPUT));
    SetForegroundWindow(to);
  }
}

void FitContent() {
  RECT client;
  if (content && GetClientRect(window, &client)) {
    MoveWindow(content, 0, 0, client.right - client.left, client.bottom - client.top, TRUE);
  }
}

// The box's window does its own few things; the view's window (the child) handles everything else itself. Its
// messages don't go through the plugins' window handlers: those are for the main window (window_manager would treat
// it as the main window).
LRESULT CALLBACK Proc(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam) {
  switch (message) {
    case WM_ACTIVATE:
      if (LOWORD(wparam) != WA_INACTIVE && content) SetFocus(content);
      return 0;
    case WM_SIZE:
      FitContent();
      return 0;
    case WM_DPICHANGED: {
      const RECT* suggested = reinterpret_cast<const RECT*>(lparam);
      SetWindowPos(hwnd, nullptr, suggested->left, suggested->top, suggested->right - suggested->left,
                   suggested->bottom - suggested->top, SWP_NOZORDER | SWP_NOACTIVATE);
      return 0;
    }
    case WM_CLOSE:  // Alt+F4 in the box: the app closes it
      if (close_asked) close_asked();
      return 0;
    case WM_ERASEBKGND:
      return 1;
  }
  return DefWindowProc(hwnd, message, wparam, lparam);
}

bool RegisterClassOnce() {
  static bool done = false;
  if (done) return true;
  WNDCLASSEXW wc = {sizeof(WNDCLASSEXW)};
  wc.lpfnWndProc = Proc;
  wc.hInstance = GetModuleHandle(nullptr);
  wc.hCursor = LoadCursor(nullptr, IDC_ARROW);
  wc.hbrBackground = CreateSolidBrush(RGB(0x11, 0x12, 0x15));
  wc.hIcon = LoadIcon(wc.hInstance, MAKEINTRESOURCE(101));
  wc.lpszClassName = kClassName;
  done = RegisterClassExW(&wc) != 0;
  return done;
}

}  // namespace

int64_t Open(int64_t engine_id, int width, int height) {
  if (window) return view_id;
  static const HMODULE flutter_dll = GetModuleHandleW(L"flutter_windows.dll");
  static const auto engine_for_id =
      flutter_dll ? reinterpret_cast<EngineForIdFn>(GetProcAddress(flutter_dll, "FlutterDesktopEngineForId")) : nullptr;
  static const auto create_view = flutter_dll ? reinterpret_cast<CreateViewControllerFn>(GetProcAddress(
                                                    flutter_dll, "FlutterDesktopEngineCreateViewController"))
                                              : nullptr;
  if (!engine_for_id || !create_view || !engine_id || !RegisterClassOnce()) return -1;
  FlutterDesktopEngineRef engine = engine_for_id(engine_id);
  if (!engine) return -1;

  HWND front = GetForegroundWindow();
  DWORD process = 0;
  if (front) GetWindowThreadProcessId(front, &process);
  game = front && process != GetCurrentProcessId() ? front : nullptr;
  MONITORINFO monitor = {sizeof(MONITORINFO)};
  HMONITOR on_monitor = front ? MonitorFromWindow(front, MONITOR_DEFAULTTONEAREST)
                              : MonitorFromPoint(POINT{0, 0}, MONITOR_DEFAULTTOPRIMARY);
  if (!GetMonitorInfo(on_monitor, &monitor)) return -1;
  const UINT dpi = MonitorDpi(on_monitor);
  const RECT& r = monitor.rcMonitor;
  const int margin = MulDiv(24, dpi, 96);
  const int w = (std::min)(MulDiv(width, dpi, 96), static_cast<int>(r.right - r.left) - 2 * margin);
  const int h = (std::min)(MulDiv(height, dpi, 96), static_cast<int>(r.bottom - r.top) - 2 * margin);
  int x = r.right - margin - w, y = r.top + (r.bottom - r.top - h) / 2;
  if (moved) {
    x = r.left + offset.x;
    y = r.top + offset.y;
  }
  x = (std::max)(static_cast<int>(r.left), (std::min)(x, static_cast<int>(r.right) - w));
  y = (std::max)(static_cast<int>(r.top), (std::min)(y, static_cast<int>(r.bottom) - h));

  // Not owned by the main window (owned windows hide with it when it's minimized or in the tray).
  window = CreateWindowExW(WS_EX_TOPMOST | WS_EX_TOOLWINDOW, kClassName, L"Destinova chat",
                           WS_POPUP | WS_CLIPCHILDREN, x, y, w, h, nullptr, nullptr, GetModuleHandle(nullptr), nullptr);
  if (!window) return -1;
  // Rounded corners and a thin edge on Windows 11 (nothing on Windows 10).
  const int corners = 2;  // DWMWCP_ROUND
  DwmSetWindowAttribute(window, 33 /* DWMWA_WINDOW_CORNER_PREFERENCE */, &corners, sizeof(corners));
  const COLORREF edge = RGB(0x33, 0x34, 0x3A);
  DwmSetWindowAttribute(window, 34 /* DWMWA_BORDER_COLOR */, &edge, sizeof(edge));
  // Kept out of screen sharing while you share (your chats over a game you're streaming); not otherwise, or
  // ShadowPlay stops recording (capture_guard.h).
  capture_guard::Track(window);

  RECT client;
  GetClientRect(window, &client);
  const ViewControllerProperties properties = {static_cast<int>(client.right - client.left),
                                               static_cast<int>(client.bottom - client.top)};
  controller = create_view(engine, &properties);
  if (!controller) {
    DestroyWindow(window);
    window = nullptr;
    return -1;
  }
  content = FlutterDesktopViewGetHWND(FlutterDesktopViewControllerGetView(controller));
  view_id = static_cast<int64_t>(FlutterDesktopViewControllerGetViewId(controller));
  SetParent(content, window);
  FitContent();
  // Shown (Windows and Flutter take it as shown, so the view draws) but invisible until Reveal: its first pictures
  // can be empty.
  BOOL cloak = TRUE;
  DwmSetWindowAttribute(window, 13 /* DWMWA_CLOAK */, &cloak, sizeof(cloak));
  ShowWindow(window, SW_SHOWNOACTIVATE);
  ShowWindow(content, SW_SHOW);
  GetWindowRect(window, &opened);
  FlutterDesktopViewControllerForceRedraw(controller);
  return view_id;
}

void Reveal() {
  if (!window) return;
  BOOL uncloak = FALSE;
  DwmSetWindowAttribute(window, 13 /* DWMWA_CLOAK */, &uncloak, sizeof(uncloak));
  TakeForeground(window);
}

void HandBack() {
  if (!window || handed_back || !game || !IsWindow(game) || GetForegroundWindow() != window) return;
  handed_back = true;
  SetForegroundWindow(game);  // the box has the keyboard, so Windows lets it
}

void Close() {
  if (!window) return;
  // Where it was dragged to, for next time (only once it's been moved: until then it opens on the right).
  RECT box;
  MONITORINFO monitor = {sizeof(MONITORINFO)};
  if (GetWindowRect(window, &box) && !EqualRect(&box, &opened) &&
      GetMonitorInfo(MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST), &monitor)) {
    moved = true;
    offset = {box.left - monitor.rcMonitor.left, box.top - monitor.rcMonitor.top};
  }
  HandBack();  // if it wasn't already (the box still has the keyboard)
  HWND old = window;
  window = nullptr;
  ShowWindow(old, SW_HIDE);
  // The view's window sized to nothing first: Flutter then counts it as hidden (the app's "in front" state would
  // otherwise keep it).
  if (content) SetWindowPos(content, nullptr, 0, 0, 0, 0, SWP_NOZORDER | SWP_NOACTIVATE);
  if (controller) FlutterDesktopViewControllerDestroy(controller);
  controller = nullptr;
  content = nullptr;
  view_id = -1;
  DestroyWindow(old);
  // And again if one of the app's windows (the main window, as the view went) took the front meanwhile.
  if (handed_back && IsWindow(game) && GetForegroundWindow() != game && OursInFront()) TakeForeground(game);
  handed_back = false;
  game = nullptr;
}

void SetOnCloseAsked(std::function<void()> asked) { close_asked = std::move(asked); }

void Drag() {
  if (!window) return;
  ReleaseCapture();
  SendMessage(window, WM_NCLBUTTONDOWN, HTCAPTION, 0);
}

}  // namespace chat_window
