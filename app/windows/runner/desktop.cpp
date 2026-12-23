#include "desktop.h"

#include <audioclient.h>
#include <audiopolicy.h>
#include <cguid.h>
#include <endpointvolume.h>
#include <mmdeviceapi.h>
#include <shlobj.h>
#include <shobjidl.h>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <cwctype>
#include <functional>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#include "resource.h"
#include "tray.h"

namespace desktop {
namespace {

// ---------- The taskbar button ----------

// Windows' taskbar, asked for again until it answers (it may not be ready when the app starts).
ITaskbarList3* Taskbar(HRESULT* problem) {
  static ITaskbarList3* taskbar = nullptr;
  if (taskbar) return taskbar;
  ITaskbarList3* made = nullptr;
  HRESULT result = CoCreateInstance(CLSID_TaskbarList, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&made));
  if (SUCCEEDED(result)) {
    result = made->HrInit();
    if (FAILED(result)) {
      made->Release();
      made = nullptr;
    }
  }
  if (problem) *problem = result;
  taskbar = made;
  return taskbar;
}

const double kRed[3] = {240, 71, 90};
const double kGreen[3] = {35, 165, 90};

// A dot in [fill] with [label] in white on it, written in [font] at [font_px] pixels, 32 pixels square (Windows
// shrinks it to fit). With [ring], a green ring round its edge (the unread number while you're in a voice channel).
HICON BadgeIcon(const std::wstring& label, const wchar_t* font_name, int font_px, const double fill[3], bool ring) {
  const int size = 32;
  BITMAPINFO info = {};
  info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  info.bmiHeader.biWidth = size;
  info.bmiHeader.biHeight = -size;  // top row first
  info.bmiHeader.biPlanes = 1;
  info.bmiHeader.biBitCount = 32;
  info.bmiHeader.biCompression = BI_RGB;
  HDC screen = GetDC(nullptr);
  HDC dc = CreateCompatibleDC(screen);
  void* bits = nullptr;
  HBITMAP color = CreateDIBSection(screen, &info, DIB_RGB_COLORS, &bits, nullptr, 0);
  ReleaseDC(nullptr, screen);
  if (!color || !bits) {
    DeleteDC(dc);
    return nullptr;
  }
  auto* pixels = static_cast<uint32_t*>(bits);
  std::memset(pixels, 0, size * size * 4);

  // The label, white on black: how white each pixel is says how much of it is the label.
  HFONT font = CreateFontW(-font_px, 0, 0, 0, FW_BOLD, FALSE, FALSE, FALSE, DEFAULT_CHARSET, OUT_DEFAULT_PRECIS,
                           CLIP_DEFAULT_PRECIS, ANTIALIASED_QUALITY, DEFAULT_PITCH, font_name);
  HGDIOBJ old_bitmap = SelectObject(dc, color);
  HGDIOBJ old_font = SelectObject(dc, font);
  SetBkMode(dc, TRANSPARENT);
  SetTextColor(dc, RGB(255, 255, 255));
  RECT area = {0, 0, size, size + 1};
  DrawTextW(dc, label.c_str(), -1, &area, DT_CENTER | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX);
  GdiFlush();
  SelectObject(dc, old_font);
  SelectObject(dc, old_bitmap);
  DeleteObject(font);
  DeleteDC(dc);

  // Then the dot under it, with soft edges (the alpha is straight, not premultiplied, as icons want).
  const double ring_width = 4;
  for (int y = 0; y < size; y++) {
    for (int x = 0; x < size; x++) {
      const double dx = x + .5 - size / 2.0, dy = y + .5 - size / 2.0;
      const double inside = size / 2.0 - std::sqrt(dx * dx + dy * dy);  // pixels in from the dot's edge
      const double dot = std::clamp(inside, 0.0, 1.0);
      // How much of the pixel is the ring (none of it under the label).
      const double on_ring = ring ? std::clamp(ring_width - inside, 0.0, 1.0) : 0.0;
      double ink = (pixels[y * size + x] & 0xFF) / 255.0;
      ink *= 1 - on_ring;
      uint32_t channels[3];
      for (int i = 0; i < 3; i++) {
        const double under = fill[i] + (kGreen[i] - fill[i]) * on_ring;
        channels[i] = static_cast<uint32_t>(under + (255 - under) * ink + .5);
      }
      const auto alpha = static_cast<uint32_t>(dot * 255 + .5);
      pixels[y * size + x] = (alpha << 24) | (channels[0] << 16) | (channels[1] << 8) | channels[2];
    }
  }
  HBITMAP mask = CreateBitmap(size, size, 1, 1, nullptr);
  ICONINFO icon_info = {TRUE, 0, 0, mask, color};
  HICON icon = CreateIconIndirect(&icon_info);
  DeleteObject(mask);
  DeleteObject(color);
  return icon;
}

int shown_badge = 0;
bool shown_in_call = false;

std::string Hex(HRESULT result) {
  char text[16];
  snprintf(text, sizeof(text), "0x%08lX", static_cast<unsigned long>(result));
  return text;
}

// ---------- Keys heard from anywhere ----------
// Low-level hooks sit in the path of every key press and mouse movement on the PC: Windows waits for the hook's
// thread before the game (or any other app) gets its input. On the window's thread, busy drawing and with the call,
// that made the mouse lag in games. So the hooks live on a thread of their own that does nothing else, answer at once,
// and only post the presses that matter to the window's thread. The mouse hook goes in only while push-to-talk is a
// mouse button and you're in a call (or a key is being picked): mouse movement isn't held up at all otherwise.
// Besides push to talk, the mute and deafen shortcuts: a key (or mouse button) with Ctrl, Shift and Alt as held when
// it's pressed, each packed as key | modifiers << 16.

int talk_key = 0;
bool talk_down = false;
std::function<void(bool)> on_talk;
std::function<void(int, int, const std::wstring&)> on_capture;
bool capture_combo = false;
int toggle_keys[3] = {0, 0, 0};  // mute, deafen, the in-game chat
std::function<void(int)> on_toggle;

// What the hook thread listens for (set on the window's thread).
std::atomic<int> hooked_talk_key{0};
std::atomic<bool> hooked_talk_held{false};  // the talk key counts if it was down before the hooks were in
std::atomic<bool> hooked_capture{false};
std::atomic<bool> hooked_capture_combo{false};
std::atomic<int> hooked_toggles[3] = {0, 0, 0};
bool toggle_held[3] = {false, false, false};  // on the hook thread: a held key repeats, but toggles only once
DWORD hook_thread = 0;
HWND presses_window = nullptr;  // on the window's thread: gets the presses from the hook thread
constexpr UINT kPressMessage = WM_APP + 0x51;
constexpr UINT kUpdateHooksMessage = WM_APP + 0x52;
constexpr UINT kToggleMessage = WM_APP + 0x53;
// The mute, deafen and in-game chat shortcuts, also registered with Windows (RegisterHotKey) where they can be:
// Windows doesn't show the hooks the keys pressed in a window of an app run as administrator (many games with
// anti-cheat, e.g. Zenless Zone Zero), but it still delivers a registered shortcut. The game doesn't get that key
// then. Not for a key that types something without Ctrl or Alt (it would stop typing it everywhere), a mouse button,
// or a shortcut another app already has: those stay with the hook only. (Push to talk needs the key let go too, so
// it stays with the hook.)
constexpr int kHotkeyId = 1;  // + which: 0 mute, 1 deafen, 2 the in-game chat
int hotkeys[3] = {0, 0, 0};  // the shortcuts registered now (packed), or 0

bool IsMouseKey(int key) { return key == VK_MBUTTON || key == VK_XBUTTON1 || key == VK_XBUTTON2; }

bool IsModifier(int key) {
  return key == VK_SHIFT || key == VK_CONTROL || key == VK_MENU || key == VK_LWIN || key == VK_RWIN;
}

// Ctrl (1), Shift (2) and Alt (4) held right now.
int HeldModifiers() {
  int mods = 0;
  if (GetAsyncKeyState(VK_CONTROL) & 0x8000) mods |= 1;
  if (GetAsyncKeyState(VK_SHIFT) & 0x8000) mods |= 2;
  if (GetAsyncKeyState(VK_MENU) & 0x8000) mods |= 4;
  return mods;
}

void UpdateHooks();

void Pressed(int key, bool down, int mods) {
  if (on_capture && down) {
    if (capture_combo && IsModifier(key)) return;
    auto done = std::move(on_capture);
    on_capture = nullptr;
    const bool cancel = key == VK_ESCAPE && mods == 0;
    done(cancel ? 0 : key, cancel ? 0 : mods, cancel ? std::wstring() : KeyName(key));
    UpdateHooks();  // nothing may listen any more (no push-to-talk key)
    return;
  }
  if (key == talk_key && down != talk_down) {
    talk_down = down;
    if (on_talk) on_talk(down);
  }
}

// The left and right Shift, Ctrl and Alt count as the same key.
int Plain(int key) {
  switch (key) {
    case VK_LSHIFT:
    case VK_RSHIFT:
      return VK_SHIFT;
    case VK_LCONTROL:
    case VK_RCONTROL:
      return VK_CONTROL;
    case VK_LMENU:
    case VK_RMENU:
      return VK_MENU;
    default:
      return key;
  }
}

// When each key last went down or up since the hooks are in (on the hook thread).
struct KeyChange {
  ULONGLONG at = 0;
  bool down = false;
};
KeyChange key_changes[256];

// On the hook thread: whether [key] is held. Windows takes a press or release down only after the hooks have answered,
// so one they've just heard counts before what Windows says.
bool IsHeld(int key) {
  const KeyChange& last = key_changes[key & 0xff];
  if (last.at != 0 && GetTickCount64() - last.at < 1000) return last.down;
  return (GetAsyncKeyState(key) & 0x8000) != 0;
}

// On the hook thread: passes a press on to the window's thread only if something listens for it.
void Heard(int key, bool down) {
  key_changes[key & 0xff].at = GetTickCount64();
  key_changes[key & 0xff].down = down;
  if (hooked_capture.load(std::memory_order_relaxed)) {
    if (down && !(hooked_capture_combo.load(std::memory_order_relaxed) && IsModifier(key))) {
      PostMessageW(presses_window, kPressMessage, static_cast<WPARAM>(key), 1 | (HeldModifiers() << 1));
    }
    return;
  }
  if (key == hooked_talk_key.load(std::memory_order_relaxed)) {
    PostMessageW(presses_window, kPressMessage, static_cast<WPARAM>(key), down ? 1 : 0);
  }
  for (int i = 0; i < 3; i++) {
    const int toggle = hooked_toggles[i].load(std::memory_order_relaxed);
    if (toggle == 0 || key != (toggle & 0xffff)) continue;
    if (!down) {
      toggle_held[i] = false;
    } else if (!toggle_held[i] && HeldModifiers() == (toggle >> 16)) {
      toggle_held[i] = true;
      PostMessageW(presses_window, kToggleMessage, static_cast<WPARAM>(i), 0);
    }
  }
}

LRESULT CALLBACK KeyboardHook(int code, WPARAM message, LPARAM data) {
  if (code == HC_ACTION) {
    const auto* key = reinterpret_cast<KBDLLHOOKSTRUCT*>(data);
    const bool down = message == WM_KEYDOWN || message == WM_SYSKEYDOWN;
    const bool up = message == WM_KEYUP || message == WM_SYSKEYUP;
    if (down || up) Heard(Plain(static_cast<int>(key->vkCode)), down);
  }
  return CallNextHookEx(nullptr, code, message, data);
}

LRESULT CALLBACK MouseHook(int code, WPARAM message, LPARAM data) {
  if (code == HC_ACTION) {
    switch (message) {
      case WM_MBUTTONDOWN:
      case WM_MBUTTONUP:
        Heard(VK_MBUTTON, message == WM_MBUTTONDOWN);
        break;
      case WM_XBUTTONDOWN:
      case WM_XBUTTONUP: {
        const auto* mouse = reinterpret_cast<MSLLHOOKSTRUCT*>(data);
        Heard(HIWORD(mouse->mouseData) == XBUTTON1 ? VK_XBUTTON1 : VK_XBUTTON2, message == WM_XBUTTONDOWN);
        break;
      }
      default:
        break;
    }
  }
  return CallNextHookEx(nullptr, code, message, data);
}

// The hook thread: puts the hooks in and takes them out as asked, and otherwise only runs them.
void HookThread(HANDLE ready) {
  MSG msg;
  PeekMessageW(&msg, nullptr, WM_USER, WM_USER, PM_NOREMOVE);  // its message queue, before anything is posted
  hook_thread = GetCurrentThreadId();
  SetEvent(ready);
  // Answers at once even while a game keeps the processor busy (it hardly ever runs).
  SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_TIME_CRITICAL);
  HHOOK keyboard = nullptr;
  HHOOK mouse = nullptr;
  // Tells whether the talk key is held, as when you join a call while holding it: the hooks didn't hear it go down.
  auto look = [] {
    const int key = hooked_talk_key.load();
    if (key == 0) return false;
    const bool held = IsHeld(key);
    PostMessageW(presses_window, kPressMessage, static_cast<WPARAM>(key), held ? 1 : 0);
    return held;
  };
  UINT_PTR look_timer = 0;
  auto update = [&] {
    const bool capture = hooked_capture.load();
    bool want_keyboard = capture;
    bool want_mouse = capture;
    for (const int key : {hooked_talk_key.load(), hooked_toggles[0].load() & 0xffff, hooked_toggles[1].load() & 0xffff,
                          hooked_toggles[2].load() & 0xffff}) {
      if (key == 0) continue;
      if (IsMouseKey(key)) {
        want_mouse = true;
      } else {
        want_keyboard = true;
      }
    }
    if ((want_keyboard && !keyboard) || (want_mouse && !mouse)) {
      for (KeyChange& change : key_changes) change = KeyChange();  // some may have gone by unheard
    }
    if (want_keyboard && !keyboard) {
      keyboard = SetWindowsHookExW(WH_KEYBOARD_LL, KeyboardHook, GetModuleHandleW(nullptr), 0);
    } else if (!want_keyboard && keyboard) {
      UnhookWindowsHookEx(keyboard);
      keyboard = nullptr;
    }
    if (want_mouse && !mouse) {
      mouse = SetWindowsHookExW(WH_MOUSE_LL, MouseHook, GetModuleHandleW(nullptr), 0);
    } else if (!want_mouse && mouse) {
      UnhookWindowsHookEx(mouse);
      mouse = nullptr;
    }
    if (look_timer) KillTimer(nullptr, look_timer);
    look_timer = 0;
    // Once the hooks are in, and again until it's up: it may be let go of right now, just before they'd hear it.
    if (hooked_talk_held.load() && !capture) {
      look();
      look_timer = SetTimer(nullptr, 0, 200, nullptr);
    }
  };
  update();
  while (GetMessageW(&msg, nullptr, 0, 0) > 0) {
    if (msg.message == kUpdateHooksMessage) {
      update();
    } else if (msg.message == WM_TIMER && look_timer && msg.wParam == look_timer) {
      if (!look()) {
        KillTimer(nullptr, look_timer);
        look_timer = 0;
      }
    } else {
      TranslateMessage(&msg);
      DispatchMessageW(&msg);
    }
  }
}

LRESULT CALLBACK PressesProc(HWND window, UINT message, WPARAM wparam, LPARAM lparam) {
  if (message == kPressMessage) {
    Pressed(static_cast<int>(wparam), (lparam & 1) != 0, static_cast<int>(lparam >> 1));
    return 0;
  }
  if (message == kToggleMessage) {
    if (on_toggle && !on_capture) on_toggle(static_cast<int>(wparam));
    return 0;
  }
  const int which = static_cast<int>(wparam) - kHotkeyId;
  if (message == WM_HOTKEY && which >= 0 && which < 3) {
    if (on_toggle && !on_capture) on_toggle(which);
    return 0;
  }
  return DefWindowProcW(window, message, wparam, lparam);
}

// Registers the shortcuts with Windows where they can be (see kHotkeyId), else takes them away. On the window's
// thread, with [presses_window] made.
void UpdateHotkeys() {
  for (int i = 0; i < 3; i++) {
    const int key = toggle_keys[i] & 0xffff;
    const int mods = toggle_keys[i] >> 16;
    const bool types = (mods & (1 | 4)) == 0 && MapVirtualKeyW(static_cast<UINT>(key), MAPVK_VK_TO_CHAR) != 0;
    const int wanted = key != 0 && !on_capture && !IsMouseKey(key) && !IsModifier(key) && !types ? toggle_keys[i] : 0;
    if (wanted == hotkeys[i]) continue;
    if (hotkeys[i]) UnregisterHotKey(presses_window, kHotkeyId + i);
    hotkeys[i] = 0;
    if (!wanted || !presses_window) continue;
    UINT flags = MOD_NOREPEAT;
    if (mods & 1) flags |= MOD_CONTROL;
    if (mods & 2) flags |= MOD_SHIFT;
    if (mods & 4) flags |= MOD_ALT;
    if (RegisterHotKey(presses_window, kHotkeyId + i, flags, static_cast<UINT>(key))) hotkeys[i] = wanted;
  }
}

// The hooks are only in while something listens (on the window's thread).
void UpdateHooks() {
  hooked_talk_key = talk_key;
  hooked_capture = static_cast<bool>(on_capture);
  hooked_capture_combo = capture_combo;
  const bool wanted =
      talk_key != 0 || toggle_keys[0] != 0 || toggle_keys[1] != 0 || toggle_keys[2] != 0 || on_capture;
  if (!wanted && !hook_thread && !hotkeys[0] && !hotkeys[1] && !hotkeys[2]) return;
  if (!presses_window) {
    WNDCLASSW type = {};
    type.lpfnWndProc = PressesProc;
    type.hInstance = GetModuleHandleW(nullptr);
    type.lpszClassName = L"DestinovaPresses";
    RegisterClassW(&type);
    presses_window = CreateWindowExW(0, type.lpszClassName, L"", 0, 0, 0, 0, 0, HWND_MESSAGE, nullptr,
                                     type.hInstance, nullptr);
  }
  UpdateHotkeys();
  // A shortcut registered with Windows isn't also heard by the hook (it would toggle twice).
  for (int i = 0; i < 3; i++) hooked_toggles[i] = hotkeys[i] ? 0 : toggle_keys[i];
  if (!hook_thread) {
    HANDLE ready = CreateEventW(nullptr, TRUE, FALSE, nullptr);
    if (!ready) return;
    std::thread(HookThread, ready).detach();
    WaitForSingleObject(ready, 5000);
    CloseHandle(ready);
    if (!hook_thread) return;
  }
  PostThreadMessageW(hook_thread, kUpdateHooksMessage, 0, 0);
}

// ---------- The microphone's level ----------

// The name Windows shows for a sound device (PKEY_Device_FriendlyName).
const PROPERTYKEY kFriendlyName = {{0xa45c254e, 0xdf1c, 0x4efd, {0x80, 0x20, 0x67, 0xd1, 0x46, 0xa8, 0x50, 0xe0}}, 14};

template <typename T>
void Release(T*& thing) {
  if (thing) thing->Release();
  thing = nullptr;
}

// The volume control of the microphone named [name], or of the default one. Release it when done.
IAudioEndpointVolume* MicVolume(const std::wstring& name) {
  IMMDeviceEnumerator* devices = nullptr;
  if (FAILED(CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL, IID_PPV_ARGS(&devices)))) {
    return nullptr;
  }
  IMMDevice* chosen = nullptr;
  IMMDeviceCollection* list = nullptr;
  UINT count = 0;
  if (!name.empty() && SUCCEEDED(devices->EnumAudioEndpoints(eCapture, DEVICE_STATE_ACTIVE, &list)) &&
      SUCCEEDED(list->GetCount(&count))) {
    for (UINT i = 0; i < count && !chosen; i++) {
      IMMDevice* device = nullptr;
      IPropertyStore* properties = nullptr;
      if (SUCCEEDED(list->Item(i, &device)) && SUCCEEDED(device->OpenPropertyStore(STGM_READ, &properties))) {
        PROPVARIANT value;
        PropVariantInit(&value);
        if (SUCCEEDED(properties->GetValue(kFriendlyName, &value)) && value.vt == VT_LPWSTR && name == value.pwszVal) {
          chosen = device;
          device = nullptr;
        }
        PropVariantClear(&value);
      }
      Release(properties);
      Release(device);
    }
  }
  Release(list);
  if (!chosen) devices->GetDefaultAudioEndpoint(eCapture, eConsole, &chosen);
  Release(devices);
  if (!chosen) return nullptr;
  IAudioEndpointVolume* volume = nullptr;
  if (FAILED(chosen->Activate(__uuidof(IAudioEndpointVolume), CLSCTX_ALL, nullptr, reinterpret_cast<void**>(&volume)))) {
    volume = nullptr;
  }
  Release(chosen);
  return volume;
}

}  // namespace

// ---------- Where the window is, for the next launch ----------
namespace {

constexpr wchar_t kPlacementKey[] = L"Software\\Destinova\\Window";
constexpr UINT_PTR kPlacementTimer = 0x7A11;

struct Placement {
  RECT bounds;
  int32_t maximized;
};
Placement placement = {};
bool placement_known = false;
bool placement_pending = false;

// The live and test apps (and any other copy) are installed in their own folders: each remembers its own place.
std::wstring PlacementName() {
  wchar_t path[MAX_PATH * 2] = {};
  const DWORD length = GetModuleFileNameW(nullptr, path, MAX_PATH * 2);
  std::wstring name(path, length);
  for (auto& c : name) c = static_cast<wchar_t>(towlower(c));
  return name;
}

void WritePlacement() {
  placement_pending = false;
  if (!placement_known) return;
  HKEY key;
  if (RegCreateKeyExW(HKEY_CURRENT_USER, kPlacementKey, 0, nullptr, 0, KEY_SET_VALUE, nullptr, &key, nullptr) !=
      ERROR_SUCCESS) {
    return;
  }
  RegSetValueExW(key, PlacementName().c_str(), 0, REG_BINARY, reinterpret_cast<const BYTE*>(&placement),
                 sizeof(placement));
  RegCloseKey(key);
}

void CALLBACK WritePlacementLater(HWND window, UINT, UINT_PTR timer, DWORD) {
  KillTimer(window, timer);
  WritePlacement();
}

}  // namespace

bool SavedPlacement(RECT* bounds, bool* maximized) {
  Placement saved = {};
  DWORD size = sizeof(saved);
  if (RegGetValueW(HKEY_CURRENT_USER, kPlacementKey, PlacementName().c_str(), RRF_RT_REG_BINARY, nullptr, &saved,
                   &size) != ERROR_SUCCESS ||
      size != sizeof(saved)) {
    return false;
  }
  const RECT& r = saved.bounds;
  if (r.right - r.left < 200 || r.bottom - r.top < 200) return false;
  // Its title bar has to be on a screen, where it can be grabbed; otherwise it opens in the default place.
  const RECT title_bar = {r.left + 40, r.top, r.right - 40, r.top + 30};
  if (!MonitorFromRect(&title_bar, MONITOR_DEFAULTTONULL)) return false;
  *bounds = r;
  *maximized = saved.maximized != 0;
  placement = saved;
  placement_known = true;
  return true;
}

RECT DefaultPlacement(int logical_width, int logical_height) {
  const POINT origin = {0, 0};
  HMONITOR monitor = MonitorFromPoint(origin, MONITOR_DEFAULTTOPRIMARY);
  MONITORINFO info = {};
  info.cbSize = sizeof(info);
  RECT work = {0, 0, 1280, 800};
  if (GetMonitorInfoW(monitor, &info)) work = info.rcWork;
  UINT dpi_x = 96, dpi_y = 96;
  using GetDpi = HRESULT(WINAPI*)(HMONITOR, int, UINT*, UINT*);
  if (HMODULE shcore = LoadLibraryW(L"Shcore.dll")) {
    if (auto get_dpi = reinterpret_cast<GetDpi>(GetProcAddress(shcore, "GetDpiForMonitor"))) {
      get_dpi(monitor, 0 /* MDT_EFFECTIVE_DPI */, &dpi_x, &dpi_y);
    }
    FreeLibrary(shcore);
  }
  const LONG work_width = work.right - work.left, work_height = work.bottom - work.top;
  const LONG width = (std::min)(static_cast<LONG>(MulDiv(logical_width, dpi_x, 96)), work_width * 9 / 10);
  const LONG height = (std::min)(static_cast<LONG>(MulDiv(logical_height, dpi_x, 96)), work_height * 9 / 10);
  const LONG left = work.left + (work_width - width) / 2, top = work.top + (work_height - height) / 2;
  return {left, top, left + width, top + height};
}

void PlacementChanged(HWND window) {
  if (!IsWindowVisible(window) || IsIconic(window)) return;
  if (IsZoomed(window)) {
    // Maximised: the bounds it goes back to when restored stay as they were.
    WINDOWPLACEMENT shown = {};
    shown.length = sizeof(shown);
    if (!placement_known && GetWindowPlacement(window, &shown)) {
      // Only known in workspace coordinates; close enough for a window that opens maximised anyway.
      placement.bounds = shown.rcNormalPosition;
    }
    placement.maximized = 1;
  } else {
    RECT bounds;
    if (!GetWindowRect(window, &bounds)) return;
    placement.bounds = bounds;
    placement.maximized = 0;
  }
  placement_known = true;
  placement_pending = true;
  SetTimer(window, kPlacementTimer, 600, WritePlacementLater);
}

void SavePlacementNow() {
  if (placement_pending) WritePlacement();
}

std::string SetBadge(HWND window, int count, bool in_call) {
  shown_badge = count;
  shown_in_call = in_call;
  HRESULT problem = S_OK;
  ITaskbarList3* taskbar = Taskbar(&problem);
  if (!taskbar) return "The taskbar didn't answer (" + Hex(problem) + ")";
  HRESULT result;
  if (count <= 0 && !in_call) {
    result = taskbar->SetOverlayIcon(window, nullptr, L"");
  } else {
    HICON icon;
    std::wstring words;
    if (count > 0) {
      // The unread number in red (with a green ring while you're in a voice channel).
      const std::wstring label = count > 9 ? L"9+" : std::to_wstring(count);
      icon = BadgeIcon(label, L"Segoe UI", label.size() > 1 ? 19 : 24, kRed, in_call);
      words = count == 1 ? L"1 unread" : std::to_wstring(count) + L" unread";
      if (in_call) words += L", in a voice channel";
    } else {
      // In a voice channel: headphones on a green dot (Windows' own icon font, on Windows 10 and 11).
      icon = BadgeIcon(L"\xE7F6", L"Segoe MDL2 Assets", 18, kGreen, false);
      words = L"In a voice channel";
    }
    if (!icon) return "Couldn't draw the badge";
    result = taskbar->SetOverlayIcon(window, icon, words.c_str());
    DestroyIcon(icon);
  }
  return SUCCEEDED(result) ? std::string() : "Windows refused the badge (" + Hex(result) + ")";
}

void TaskbarButtonCreated(HWND window) {
  if (shown_badge > 0 || shown_in_call) SetBadge(window, shown_badge, shown_in_call);
}

void Flash(HWND window) {
  if (GetForegroundWindow() == window) return;
  FLASHWINFO flash = {sizeof(FLASHWINFO), window, FLASHW_TRAY | FLASHW_TIMERNOFG, 0, 0};
  FlashWindowEx(&flash);
}

bool IsFocused(HWND window) { return GetForegroundWindow() == window && !IsIconic(window); }

void SetPushToTalkKey(int key, bool held, std::function<void(bool)> on_change) {
  if (talk_down && on_talk) on_talk(false);
  talk_key = key;
  talk_down = false;
  hooked_talk_held = held;
  on_talk = std::move(on_change);
  UpdateHooks();
}

void SetToggleKeys(int mute, int deafen, int chat, std::function<void(int)> on_press) {
  toggle_keys[0] = mute;
  toggle_keys[1] = deafen;
  toggle_keys[2] = chat;
  on_toggle = std::move(on_press);
  UpdateHooks();
}

void CaptureKey(bool combo, std::function<void(int, int, const std::wstring&)> on_key) {
  if (on_capture) on_capture(0, 0, std::wstring());
  on_capture = std::move(on_key);
  capture_combo = combo;
  hooked_talk_held = false;  // the key picked may be the talk key: pressing it here doesn't open the microphone
  UpdateHooks();
}

std::wstring KeyName(int key) {
  switch (key) {
    case VK_MBUTTON:
      return L"Middle mouse button";
    case VK_XBUTTON1:
      return L"Mouse 4";
    case VK_XBUTTON2:
      return L"Mouse 5";
    default:
      break;
  }
  UINT scan = MapVirtualKeyW(static_cast<UINT>(key), MAPVK_VK_TO_VSC);
  switch (key) {  // keys whose names need the "extended" flag (or they read as the number pad's)
    case VK_LEFT: case VK_RIGHT: case VK_UP: case VK_DOWN: case VK_PRIOR: case VK_NEXT: case VK_END: case VK_HOME:
    case VK_INSERT: case VK_DELETE: case VK_DIVIDE: case VK_NUMLOCK: case VK_RCONTROL: case VK_RMENU:
      scan |= 0x100;
      break;
    default:
      break;
  }
  wchar_t name[64] = {};
  if (scan && GetKeyNameTextW(static_cast<LONG>(scan << 16), name, 64) > 0) return name;
  return L"Key " + std::to_wstring(key);
}

double MicLevel(const std::wstring& name) {
  IAudioEndpointVolume* volume = MicVolume(name);
  if (!volume) return -1;
  float level = -1;
  if (FAILED(volume->GetMasterVolumeLevelScalar(&level))) level = -1;
  Release(volume);
  return level;
}

bool SetMicLevel(const std::wstring& name, double level) {
  IAudioEndpointVolume* volume = MicVolume(name);
  if (!volume) return false;
  const bool done = SUCCEEDED(volume->SetMasterVolumeLevelScalar(static_cast<float>(std::clamp(level, 0.0, 1.0)), nullptr));
  Release(volume);
  return done;
}

namespace {
// The app's sessions whose ducking preference is set, kept for the app's life. Released, a session with no stream
// open yet could be dropped by Windows and made anew (without the preference) when the call's streams open: then
// joining turned other apps' sound down after all, for some people and not others.
// The list itself is never freed: another thread than the closing app's may still be filling it.
std::mutex kept_sessions_lock;
std::vector<IAudioSessionControl2*>& kept_sessions = *new std::vector<IAudioSessionControl2*>();

// Opts [session] out if it's one of the app's own.
void DontDuck(IAudioSessionControl* session) {
  IAudioSessionControl2* session2 = nullptr;
  if (session && SUCCEEDED(session->QueryInterface(IID_PPV_ARGS(&session2)))) {
    DWORD process = 0;
    if (SUCCEEDED(session2->GetProcessId(&process)) && process == GetCurrentProcessId()) {
      session2->SetDuckingPreference(TRUE);
    }
  }
  Release(session2);
}

// Every session of the app's already open on [sessions]' device: not only the default one. The call's sound out
// opens only once someone else is in the call, and it may not be in the default session: then Windows turned other
// sounds down as soon as a second person joined.
void DontDuckAnyOf(IAudioSessionManager2* sessions) {
  IAudioSessionEnumerator* all = nullptr;
  int count = 0;
  if (SUCCEEDED(sessions->GetSessionEnumerator(&all)) && SUCCEEDED(all->GetCount(&count))) {
    for (int i = 0; i < count; i++) {
      IAudioSessionControl* session = nullptr;
      if (SUCCEEDED(all->GetSession(i, &session))) DontDuck(session);
      Release(session);
    }
  }
  Release(all);
}

// ---- Sessions opened later ----
// Each sound device is watched for new sessions, and the app's are opted out as they open, before their sound
// starts. Devices that turn on later are watched too (a Bluetooth headset's call device appears only once its
// microphone opens). Windows sends these only to a thread in the multithreaded apartment, so it all runs on a thread
// of its own that stays for the app's life.

class NewSessions : public IAudioSessionNotification {
 public:
  ULONG STDMETHODCALLTYPE AddRef() override { return InterlockedIncrement(&refs_); }
  ULONG STDMETHODCALLTYPE Release() override {
    const ULONG left = InterlockedDecrement(&refs_);
    if (!left) delete this;
    return left;
  }
  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID id, void** out) override {
    if (id == __uuidof(IUnknown) || id == __uuidof(IAudioSessionNotification)) {
      *out = static_cast<IAudioSessionNotification*>(this);
      AddRef();
      return S_OK;
    }
    *out = nullptr;
    return E_NOINTERFACE;
  }
  HRESULT STDMETHODCALLTYPE OnSessionCreated(IAudioSessionControl* session) override {
    DontDuck(session);
    return S_OK;
  }

 private:
  LONG refs_ = 1;
};

// ---- What turns sound down (for the performance report) ----
// Windows tells every program watching when it turns other sounds down for a call, and which program's stream made it
// do so. Kept here for the report (TakeSoundLog), so a tester's report shows whether it was Windows, which program
// started it, or neither (then a sound program, a driver or a mixer like Wave Link lowered it itself).

std::mutex sound_log_lock;
std::vector<std::wstring> sound_log;

void LogSound(const std::wstring& line) {
  std::lock_guard<std::mutex> lock(sound_log_lock);
  if (sound_log.size() < 100) sound_log.push_back(line);
}

// The program's file name in a session instance id ("...|\\Device\\...\\Spotify.exe%b{...}|..."), else the id.
std::wstring ProgramInSession(LPCWSTR id) {
  if (!id) return L"unknown";
  const std::wstring all = id;
  const size_t end = all.find(L".exe%b");
  if (end == std::wstring::npos) return all.substr(0, 120);
  const size_t start = all.rfind(L'\\', end);
  return all.substr(start == std::wstring::npos ? 0 : start + 1, end + 4 - (start == std::wstring::npos ? 0 : start + 1));
}

class DuckWatcher : public IAudioVolumeDuckNotification {
 public:
  ULONG STDMETHODCALLTYPE AddRef() override { return InterlockedIncrement(&refs_); }
  ULONG STDMETHODCALLTYPE Release() override {
    const ULONG left = InterlockedDecrement(&refs_);
    if (!left) delete this;
    return left;
  }
  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID id, void** out) override {
    if (id == __uuidof(IUnknown) || id == __uuidof(IAudioVolumeDuckNotification)) {
      *out = static_cast<IAudioVolumeDuckNotification*>(this);
      AddRef();
      return S_OK;
    }
    *out = nullptr;
    return E_NOINTERFACE;
  }
  HRESULT STDMETHODCALLTYPE OnVolumeDuckNotification(LPCWSTR session, UINT32 calls) override {
    LogSound(L"Windows turned other sounds down for a call, started by " + ProgramInSession(session) + L" (" +
             std::to_wstring(calls) + L" call streams; " + device_ + L")");
    return S_OK;
  }
  HRESULT STDMETHODCALLTYPE OnVolumeUnduckNotification(LPCWSTR session) override {
    LogSound(L"Windows put other sounds back up (" + ProgramInSession(session) + L"; " + device_ + L")");
    return S_OK;
  }
  std::wstring device_;

 private:
  LONG refs_ = 1;
};

std::wstring DeviceName(IMMDevice* device) {
  std::wstring name;
  IPropertyStore* properties = nullptr;
  if (device && SUCCEEDED(device->OpenPropertyStore(STGM_READ, &properties))) {
    PROPVARIANT value;
    PropVariantInit(&value);
    if (SUCCEEDED(properties->GetValue(kFriendlyName, &value)) && value.vt == VT_LPWSTR) name = value.pwszVal;
    PropVariantClear(&value);
  }
  Release(properties);
  return name.empty() ? L"unnamed device" : name;
}

// A retained session keeps its preference between calls. Only reuse a
// complete scan while both device and new-session notifications work.
std::atomic<unsigned> audio_generation{1};
std::atomic<bool> watching_audio{false};
HANDLE devices_changed = nullptr;  // set when a sound device turns on: the watching thread looks again

class DeviceChanges : public IMMNotificationClient {
 public:
  ULONG STDMETHODCALLTYPE AddRef() override { return InterlockedIncrement(&refs_); }
  ULONG STDMETHODCALLTYPE Release() override {
    const ULONG left = InterlockedDecrement(&refs_);
    if (!left) delete this;
    return left;
  }
  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID id, void** out) override {
    if (id == __uuidof(IUnknown) || id == __uuidof(IMMNotificationClient)) {
      *out = static_cast<IMMNotificationClient*>(this);
      AddRef();
      return S_OK;
    }
    *out = nullptr;
    return E_NOINTERFACE;
  }
  HRESULT STDMETHODCALLTYPE OnDeviceStateChanged(LPCWSTR, DWORD state) override {
    ++audio_generation;
    if (state == DEVICE_STATE_ACTIVE) SetEvent(devices_changed);
    return S_OK;
  }
  HRESULT STDMETHODCALLTYPE OnDeviceAdded(LPCWSTR) override {
    ++audio_generation;
    SetEvent(devices_changed);
    return S_OK;
  }
  HRESULT STDMETHODCALLTYPE OnDeviceRemoved(LPCWSTR) override {
    ++audio_generation;
    return S_OK;
  }
  HRESULT STDMETHODCALLTYPE OnDefaultDeviceChanged(EDataFlow, ERole, LPCWSTR) override {
    ++audio_generation;
    SetEvent(devices_changed);
    return S_OK;
  }
  HRESULT STDMETHODCALLTYPE OnPropertyValueChanged(LPCWSTR, const PROPERTYKEY) override { return S_OK; }

 private:
  LONG refs_ = 1;
};

void WatchNewSessions() {
  if (FAILED(CoInitializeEx(nullptr, COINIT_MULTITHREADED))) return;
  IMMDeviceEnumerator* devices = nullptr;
  if (FAILED(CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL, IID_PPV_ARGS(&devices)))) return;
  devices_changed = CreateEventW(nullptr, FALSE, FALSE, nullptr);
  if (!devices_changed) return;
  DeviceChanges* changes = new DeviceChanges();
  const bool registered = SUCCEEDED(devices->RegisterEndpointNotificationCallback(changes));
  NewSessions* watcher = new NewSessions();
  std::vector<std::wstring> watched;
  std::vector<IAudioSessionManager2*> kept;  // held while watched, for the app's life
  for (;;) {
    watching_audio = false;
    const unsigned generation = audio_generation.load();
    UINT monitored = 0;
    IMMDeviceCollection* list = nullptr;
    UINT count = 0;
    if (SUCCEEDED(devices->EnumAudioEndpoints(eAll, DEVICE_STATE_ACTIVE, &list)) && SUCCEEDED(list->GetCount(&count))) {
      for (UINT i = 0; i < count; i++) {
        IMMDevice* device = nullptr;
        LPWSTR id = nullptr;
        IAudioSessionManager2* sessions = nullptr;
        if (SUCCEEDED(list->Item(i, &device)) && SUCCEEDED(device->GetId(&id)) &&
            std::find(watched.begin(), watched.end(), id) != watched.end()) {
          ++monitored;
        } else if (device && id &&
            SUCCEEDED(device->Activate(__uuidof(IAudioSessionManager2), CLSCTX_ALL, nullptr,
                                       reinterpret_cast<void**>(&sessions)))) {
          // Windows sends new sessions only once the device's sessions have been listed.
          DontDuckAnyOf(sessions);
          DuckWatcher* duck = new DuckWatcher();
          duck->device_ = DeviceName(device);
          sessions->RegisterDuckNotification(nullptr, duck);  // held by Windows while registered (the app's life)
          duck->Release();
          if (SUCCEEDED(sessions->RegisterSessionNotification(watcher))) {
            ++monitored;
            watched.push_back(id);
            kept.push_back(sessions);
            sessions = nullptr;
          }
        }
        Release(sessions);
        if (id) CoTaskMemFree(id);
        Release(device);
      }
    }
    Release(list);
    watching_audio = registered && count > 0 && monitored == count && generation == audio_generation.load();
    WaitForSingleObject(devices_changed, INFINITE);
  }
}
}  // namespace

void DontDuckOtherSounds() { DontDuckOtherSounds(true); }

void DontDuckOtherSounds(bool keep) {
  // keep=true is always asked from the same thread, one that stays (SoundThread in flutter_window.cpp): the kept
  // sessions are made, swapped and let go of there. Never hand it COM objects from the temporary startup thread.
  static unsigned last_generation = 0;
  static ULONGLONG last_scan = 0;
  const unsigned generation = audio_generation.load();
  if (keep && watching_audio && generation == last_generation && GetTickCount64() - last_scan < 30000) return;
  bool complete = true;
  IMMDeviceEnumerator* devices = nullptr;
  if (FAILED(CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL, IID_PPV_ARGS(&devices)))) return;
  std::vector<IAudioSessionControl2*> found;
  IMMDeviceCollection* list = nullptr;
  UINT count = 0;
  if (SUCCEEDED(devices->EnumAudioEndpoints(eAll, DEVICE_STATE_ACTIVE, &list)) && SUCCEEDED(list->GetCount(&count))) {
    for (UINT i = 0; i < count; i++) {
      IMMDevice* device = nullptr;
      IAudioSessionManager2* sessions = nullptr;
      IAudioSessionControl* session = nullptr;
      IAudioSessionControl2* session2 = nullptr;
      if (SUCCEEDED(list->Item(i, &device)) &&
          SUCCEEDED(device->Activate(__uuidof(IAudioSessionManager2), CLSCTX_ALL, nullptr,
                                     reinterpret_cast<void**>(&sessions)))) {
        // The app's own (default) session on this device: the one the voice engine's streams join.
        if (SUCCEEDED(sessions->GetAudioSessionControl(&GUID_NULL, 0, &session)) &&
            SUCCEEDED(session->QueryInterface(IID_PPV_ARGS(&session2)))) {
          if (FAILED(session2->SetDuckingPreference(TRUE))) complete = false;
          if (keep) {
            found.push_back(session2);
            session2 = nullptr;
          }
        }
        // And any other of the app's sessions open now (a call's sound out, once someone else has joined).
        DontDuckAnyOf(sessions);
      }
      Release(session2);
      Release(session);
      Release(sessions);
      Release(device);
    }
  }
  Release(list);
  Release(devices);
  if (!keep) return;
  last_generation = complete && count > 0 && found.size() == count && watching_audio ? generation : 0;
  last_scan = GetTickCount64();
  // The ones kept before go (a device unplugged meanwhile); the new ones stay.
  std::vector<IAudioSessionControl2*> old;
  {
    std::lock_guard<std::mutex> lock(kept_sessions_lock);
    old.swap(kept_sessions);
    kept_sessions = std::move(found);
  }
  for (IAudioSessionControl2* session : old) Release(session);
}

std::wstring SoundSessions() {
  IMMDeviceEnumerator* devices = nullptr;
  if (FAILED(CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL, IID_PPV_ARGS(&devices)))) return L"";
  std::wstring out;
  IMMDeviceCollection* list = nullptr;
  UINT count = 0;
  if (SUCCEEDED(devices->EnumAudioEndpoints(eRender, DEVICE_STATE_ACTIVE, &list)) && SUCCEEDED(list->GetCount(&count))) {
    for (UINT i = 0; i < count; i++) {
      IMMDevice* device = nullptr;
      IAudioSessionManager2* sessions = nullptr;
      IAudioSessionEnumerator* all = nullptr;
      int n = 0;
      std::wstring playing;
      if (SUCCEEDED(list->Item(i, &device)) &&
          SUCCEEDED(device->Activate(__uuidof(IAudioSessionManager2), CLSCTX_ALL, nullptr,
                                     reinterpret_cast<void**>(&sessions))) &&
          SUCCEEDED(sessions->GetSessionEnumerator(&all)) && SUCCEEDED(all->GetCount(&n))) {
        for (int j = 0; j < n; j++) {
          IAudioSessionControl* session = nullptr;
          IAudioSessionControl2* session2 = nullptr;
          ISimpleAudioVolume* volume = nullptr;
          AudioSessionState state = AudioSessionStateInactive;
          DWORD process = 0;
          if (SUCCEEDED(all->GetSession(j, &session)) && SUCCEEDED(session->GetState(&state)) &&
              state == AudioSessionStateActive && SUCCEEDED(session->QueryInterface(IID_PPV_ARGS(&session2))) &&
              session2->IsSystemSoundsSession() != S_OK && SUCCEEDED(session2->GetProcessId(&process))) {
            std::wstring name = L"process " + std::to_wstring(process);
            HANDLE handle = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, process);
            if (handle) {
              wchar_t path[MAX_PATH] = {};
              DWORD size = MAX_PATH;
              if (QueryFullProcessImageNameW(handle, 0, path, &size)) {
                name = path;
                const size_t slash = name.rfind(L'\\');
                if (slash != std::wstring::npos) name = name.substr(slash + 1);
              }
              CloseHandle(handle);
            }
            float level = -1;
            BOOL muted = FALSE;
            if (SUCCEEDED(session->QueryInterface(IID_PPV_ARGS(&volume)))) {
              volume->GetMasterVolume(&level);
              volume->GetMute(&muted);
            }
            if (!playing.empty()) playing += L", ";
            playing += name;
            if (level >= 0) playing += L" " + std::to_wstring(static_cast<int>(std::lround(level * 100))) + L"%";
            if (muted) playing += L" muted";
          }
          Release(volume);
          Release(session2);
          Release(session);
        }
      }
      if (!playing.empty()) {
        if (!out.empty()) out += L"; ";
        out += DeviceName(device) + L": " + playing;
      }
      Release(all);
      Release(sessions);
      Release(device);
    }
  }
  Release(list);
  Release(devices);
  return out;
}

std::vector<std::wstring> TakeSoundLog() {
  std::lock_guard<std::mutex> lock(sound_log_lock);
  std::vector<std::wstring> taken;
  taken.swap(sound_log);
  return taken;
}

int WindowsDucking() {
  DWORD value = 0;
  DWORD size = sizeof(value);
  if (RegGetValueW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Multimedia\\Audio", L"UserDuckingPreference",
                   RRF_RT_REG_DWORD, nullptr, &value, &size) != ERROR_SUCCESS) {
    return 1;  // not set: Windows' default, 80% quieter
  }
  return static_cast<int>(value);
}

bool SetWindowsDucking(int setting) {
  const DWORD value = static_cast<DWORD>(std::clamp(setting, 0, 3));
  return RegSetKeyValueW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Multimedia\\Audio", L"UserDuckingPreference",
                         REG_DWORD, &value, sizeof(value)) == ERROR_SUCCESS;
}

std::wstring DefaultDeviceId(bool input) {
  IMMDeviceEnumerator* devices = nullptr;
  IMMDevice* device = nullptr;
  LPWSTR id = nullptr;
  std::wstring found;
  if (SUCCEEDED(CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL, IID_PPV_ARGS(&devices))) &&
      SUCCEEDED(devices->GetDefaultAudioEndpoint(input ? eCapture : eRender, eConsole, &device)) &&
      SUCCEEDED(device->GetId(&id))) {
    found = id;
  }
  if (id) CoTaskMemFree(id);
  Release(device);
  Release(devices);
  return found;
}

OutputKind OutputDevice(const std::wstring& id) {
  // PKEY_AudioEndpoint_FormFactor
  static const PROPERTYKEY kFormFactor = {
      {0x1da5d803, 0xd492, 0x4edd, {0x8c, 0x23, 0xe0, 0xc0, 0xff, 0xee, 0x7f, 0x0e}}, 0};
  OutputKind kind;
  IMMDeviceEnumerator* devices = nullptr;
  IMMDevice* device = nullptr;
  IPropertyStore* properties = nullptr;
  if (SUCCEEDED(CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL, IID_PPV_ARGS(&devices)))) {
    if (id.empty() || FAILED(devices->GetDevice(id.c_str(), &device))) {
      device = nullptr;
      devices->GetDefaultAudioEndpoint(eRender, eConsole, &device);
    }
  }
  if (device && SUCCEEDED(device->OpenPropertyStore(STGM_READ, &properties))) {
    PROPVARIANT value;
    PropVariantInit(&value);
    if (SUCCEEDED(properties->GetValue(kFormFactor, &value)) && value.vt == VT_UI4) {
      kind.form_factor = static_cast<int>(value.ulVal);
    }
    PropVariantClear(&value);
    PropVariantInit(&value);
    if (SUCCEEDED(properties->GetValue(kFriendlyName, &value)) && value.vt == VT_LPWSTR) kind.name = value.pwszVal;
    PropVariantClear(&value);
  }
  Release(properties);
  Release(device);
  Release(devices);
  return kind;
}

namespace {
// ---- Calls that don't turn other sounds down ----
// Windows turns every other app's sound down while a call's stream plays, whatever the Communications tab says on
// some PCs (a tester's report: "Do nothing" set, yet Windows reported turning everything down for destinova.exe on
// joining). SetDuckingPreference doesn't stop that: it only keeps the app's *own* sound from being turned down. What
// does is IAudioClientDuckingControl (Windows 10 build 20348 and newer), set on each stream after it's initialized.
// The voice engine (libwebrtc.dll) opens its streams itself, so IAudioClient::Initialize is answered here for every
// stream in the app: the same Windows object serves them all, so its Initialize slot is pointed at ours once.

// IAudioClientDuckingControl (audioclient.h), declared here so older Windows SDKs build too.
MIDL_INTERFACE("C789D381-A28C-4168-B28F-D3A837924DC3")
NoDuckingControl : public IUnknown {
 public:
  virtual HRESULT STDMETHODCALLTYPE SetDuckingOptionsForCurrentStream(int options) = 0;  // 1: don't duck others
};

using InitializeFunction = HRESULT(STDMETHODCALLTYPE*)(IAudioClient*, AUDCLNT_SHAREMODE, DWORD, REFERENCE_TIME,
                                                       REFERENCE_TIME, const WAVEFORMATEX*, LPCGUID);
std::atomic<InitializeFunction> windows_initialize{nullptr};

HRESULT STDMETHODCALLTYPE InitializeWithoutDucking(IAudioClient* client, AUDCLNT_SHAREMODE mode, DWORD flags,
                                                   REFERENCE_TIME duration, REFERENCE_TIME period,
                                                   const WAVEFORMATEX* format, LPCGUID session) {
  const HRESULT result = windows_initialize.load()(client, mode, flags, duration, period, format, session);
  if (SUCCEEDED(result)) {
    NoDuckingControl* ducking = nullptr;
    if (SUCCEEDED(client->GetService(__uuidof(NoDuckingControl), reinterpret_cast<void**>(&ducking))) && ducking) {
      ducking->SetDuckingOptionsForCurrentStream(1);  // AUDIO_DUCKING_OPTIONS_DO_NOT_DUCK_OTHER_STREAMS
      ducking->Release();
    }
  }
  return result;
}

// Points [client]'s Initialize slot (3, after IUnknown's three) at ours, once for each kind of object.
void AnswerInitialize(IAudioClient* client) {
  void** table = *reinterpret_cast<void***>(client);
  void* ours = reinterpret_cast<void*>(&InitializeWithoutDucking);
  if (table[3] == ours) return;
  DWORD before = 0;
  if (!VirtualProtect(&table[3], sizeof(void*), PAGE_READWRITE, &before)) return;
  InitializeFunction expected = nullptr;
  // The first object's original is kept; a second kind with a different original is left as it is.
  if (windows_initialize.compare_exchange_strong(expected, reinterpret_cast<InitializeFunction>(table[3])) ||
      expected == reinterpret_cast<InitializeFunction>(table[3])) {
    InterlockedExchangePointer(&table[3], ours);
  }
  DWORD unused = 0;
  VirtualProtect(&table[3], sizeof(void*), before, &unused);
  FlushInstructionCache(GetCurrentProcess(), nullptr, 0);
}

void CallsDontDuckOtherSounds() {
  IMMDeviceEnumerator* devices = nullptr;
  if (FAILED(CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL, IID_PPV_ARGS(&devices)))) return;
  for (const EDataFlow flow : {eRender, eCapture}) {
    IMMDevice* device = nullptr;
    IAudioClient* client = nullptr;
    if (SUCCEEDED(devices->GetDefaultAudioEndpoint(flow, eConsole, &device)) &&
        SUCCEEDED(device->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr, reinterpret_cast<void**>(&client)))) {
      AnswerInitialize(client);
    }
    Release(client);
    Release(device);
  }
  Release(devices);
}
}  // namespace

void FullSpeed(bool on) {
#ifndef PROCESS_POWER_THROTTLING_IGNORE_TIMER_RESOLUTION  // a Windows 10 SDK
#define PROCESS_POWER_THROTTLING_IGNORE_TIMER_RESOLUTION 0x4
#endif
  // Asked to decide both ourselves (the mask) and to do neither (the state). An empty mask leaves it to Windows again.
  const ULONG both = PROCESS_POWER_THROTTLING_EXECUTION_SPEED | PROCESS_POWER_THROTTLING_IGNORE_TIMER_RESOLUTION;
  PROCESS_POWER_THROTTLING_STATE state = {};
  state.Version = PROCESS_POWER_THROTTLING_CURRENT_VERSION;
  state.ControlMask = on ? both : 0;
  if (SetProcessInformation(GetCurrentProcess(), ProcessPowerThrottling, &state, sizeof(state))) return;
  // Windows 10 only knows the first (and doesn't change the clock of covered programs).
  state.ControlMask = on ? PROCESS_POWER_THROTTLING_EXECUTION_SPEED : 0;
  SetProcessInformation(GetCurrentProcess(), ProcessPowerThrottling, &state, sizeof(state));
}

void DontDuckOtherSoundsSoon() {
  // Opening each device's sessions can take seconds (Bluetooth headsets especially): on the window's thread that held
  // up the app's start, so it runs on a thread of its own.
  std::thread([] {
    const HRESULT com = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    CallsDontDuckOtherSounds();  // first: before the voice engine opens its streams
    DontDuckOtherSounds(false);  // kept by the call made before joining, on a thread that stays, not this one's
    if (SUCCEEDED(com)) CoUninitialize();
  }).detach();
  // And the sessions the app opens later, as they open (see WatchNewSessions).
  std::thread(WatchNewSessions).detach();
}

// ---------- The pointer in shared screens ----------

#ifndef CURSOR_SUPPRESSED
#define CURSOR_SUPPRESSED 0x00000002
#endif

namespace {

using GetCursorInfoFn = BOOL(WINAPI*)(PCURSORINFO);
GetCursorInfoFn real_get_cursor_info = nullptr;
HCURSOR blank_cursor = nullptr;

BOOL WINAPI CursorInfoForShares(PCURSORINFO info) {
  if (!real_get_cursor_info(info)) return FALSE;
  // Hidden (ShowCursor(FALSE): no CURSOR_SHOWING), or shown with no picture (SetCursor(NULL)): as games do.
  if (!(info->flags & CURSOR_SHOWING) || !info->hCursor) {
    info->flags = CURSOR_SUPPRESSED;
    // Drawn as nothing too, in case the capture uses the picture anyway.
    if (blank_cursor) info->hCursor = blank_cursor;
  }
  return TRUE;
}

}  // namespace

void LeaveHiddenPointerOutOfShares() {
  HMODULE capture = GetModuleHandleW(L"libwebrtc.dll");
  HMODULE user32 = GetModuleHandleW(L"user32.dll");
  if (!capture || !user32 || real_get_cursor_info) return;
  const auto real = reinterpret_cast<GetCursorInfoFn>(GetProcAddress(user32, "GetCursorInfo"));
  if (!real) return;
  // A fully see-through pointer (AND mask all 1s, XOR mask all 0s).
  const int w = GetSystemMetrics(SM_CXCURSOR), h = GetSystemMetrics(SM_CYCURSOR);
  std::vector<BYTE> and_mask(static_cast<size_t>((w + 7) / 8) * h, 0xFF), xor_mask(and_mask.size(), 0);
  blank_cursor = CreateCursor(GetModuleHandleW(nullptr), 0, 0, w, h, and_mask.data(), xor_mask.data());

  auto* base = reinterpret_cast<BYTE*>(capture);
  const auto* dos = reinterpret_cast<IMAGE_DOS_HEADER*>(base);
  if (dos->e_magic != IMAGE_DOS_SIGNATURE) return;
  const auto* nt = reinterpret_cast<IMAGE_NT_HEADERS*>(base + dos->e_lfanew);
  if (nt->Signature != IMAGE_NT_SIGNATURE) return;
  const IMAGE_DATA_DIRECTORY& dir = nt->OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_IMPORT];
  if (!dir.VirtualAddress) return;
  real_get_cursor_info = real;
  for (auto* entry = reinterpret_cast<IMAGE_IMPORT_DESCRIPTOR*>(base + dir.VirtualAddress); entry->Name; ++entry) {
    if (_stricmp(reinterpret_cast<const char*>(base + entry->Name), "user32.dll") != 0) continue;
    for (auto* slot = reinterpret_cast<IMAGE_THUNK_DATA*>(base + entry->FirstThunk); slot->u1.Function; ++slot) {
      if (slot->u1.Function != reinterpret_cast<ULONG_PTR>(real)) continue;
      DWORD was = 0;
      if (VirtualProtect(&slot->u1.Function, sizeof(slot->u1.Function), PAGE_READWRITE, &was)) {
        slot->u1.Function = reinterpret_cast<ULONG_PTR>(&CursorInfoForShares);
        VirtualProtect(&slot->u1.Function, sizeof(slot->u1.Function), was, &was);
      }
    }
  }
}

void Stop() {
  talk_key = 0;
  on_talk = nullptr;
  on_capture = nullptr;
  UpdateHooks();
  StopUsage();
}

bool VideoFrame(const std::wstring& path, int size, int* width, int* height, std::vector<uint8_t>* pixels) {
  if (path.empty() || size <= 0) return false;
  IShellItemImageFactory* factory = nullptr;
  if (FAILED(SHCreateItemFromParsingName(path.c_str(), nullptr, IID_PPV_ARGS(&factory)))) return false;
  HBITMAP bitmap = nullptr;
  // Only a real thumbnail (not the file type's icon).
  const HRESULT made = factory->GetImage(SIZE{size, size}, SIIGBF_THUMBNAILONLY | SIIGBF_RESIZETOFIT, &bitmap);
  factory->Release();
  if (FAILED(made) || !bitmap) return false;
  BITMAP info = {};
  bool ok = GetObjectW(bitmap, sizeof(info), &info) != 0 && info.bmWidth > 0 && info.bmHeight != 0;
  if (ok) {
    const int w = info.bmWidth;
    const int h = info.bmHeight < 0 ? -info.bmHeight : info.bmHeight;
    BITMAPINFO format = {};
    format.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    format.bmiHeader.biWidth = w;
    format.bmiHeader.biHeight = -h;  // top row first
    format.bmiHeader.biPlanes = 1;
    format.bmiHeader.biBitCount = 32;
    format.bmiHeader.biCompression = BI_RGB;
    pixels->assign(static_cast<size_t>(w) * h * 4, 0);
    HDC screen = GetDC(nullptr);
    ok = GetDIBits(screen, bitmap, 0, h, pixels->data(), &format, DIB_RGB_COLORS) == h;
    ReleaseDC(nullptr, screen);
    *width = w;
    *height = h;
  }
  DeleteObject(bitmap);
  return ok;
}

// ---------- The app's icon in the appearance's colours ----------

namespace {

HICON window_big = nullptr;    // the icons set on the window last (destroyed once replaced)
HICON window_small = nullptr;

HICON IconFromRgba(int size, const std::vector<uint8_t>& rgba) {
  if (size <= 0 || rgba.size() < static_cast<size_t>(size) * size * 4) return nullptr;
  BITMAPINFO info = {};
  info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  info.bmiHeader.biWidth = size;
  info.bmiHeader.biHeight = -size;  // top row first
  info.bmiHeader.biPlanes = 1;
  info.bmiHeader.biBitCount = 32;
  info.bmiHeader.biCompression = BI_RGB;
  HDC screen = GetDC(nullptr);
  void* bits = nullptr;
  HBITMAP color = CreateDIBSection(screen, &info, DIB_RGB_COLORS, &bits, nullptr, 0);
  ReleaseDC(nullptr, screen);
  if (!color || !bits) {
    if (color) DeleteObject(color);
    return nullptr;
  }
  auto* out = static_cast<uint32_t*>(bits);
  for (int i = 0; i < size * size; i++) {
    const uint8_t* p = &rgba[static_cast<size_t>(i) * 4];
    out[i] = (static_cast<uint32_t>(p[3]) << 24) | (p[0] << 16) | (p[1] << 8) | p[2];
  }
  HBITMAP mask = CreateBitmap(size, size, 1, 1, nullptr);
  ICONINFO icon_info = {TRUE, 0, 0, mask, color};
  HICON icon = CreateIconIndirect(&icon_info);
  DeleteObject(mask);
  DeleteObject(color);
  return icon;
}

UINT WindowDpi(HWND window) {
  using GetDpiForWindowFn = UINT(WINAPI*)(HWND);
  static const auto get_dpi = reinterpret_cast<GetDpiForWindowFn>(
      GetProcAddress(GetModuleHandleW(L"user32.dll"), "GetDpiForWindow"));
  const UINT dpi = get_dpi ? get_dpi(window) : 0;
  return dpi ? dpi : 96;
}

// The icon for a place [want] pixels big: the smallest given that's at least that big (Windows shrinks it), else
// the biggest; the app's own icon when none are given.
HICON Pick(int want, const std::vector<int>& sizes, const std::vector<std::vector<uint8_t>>& pixels) {
  int best = -1;
  for (size_t i = 0; i < sizes.size() && i < pixels.size(); i++) {
    const int at = static_cast<int>(i);
    if (best < 0) {
      best = at;
      continue;
    }
    const bool fits = sizes[at] >= want, best_fits = sizes[best] >= want;
    if (fits && (!best_fits || sizes[at] < sizes[best])) best = at;  // big enough and nearer
    if (!fits && !best_fits && sizes[at] > sizes[best]) best = at;   // none big enough yet: the biggest
  }
  if (best >= 0) {
    if (HICON icon = IconFromRgba(sizes[best], pixels[best])) return icon;
  }
  return static_cast<HICON>(
      LoadImageW(GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON, want, want, 0));
}

}  // namespace

void SetAppIcon(HWND window, const std::vector<int>& sizes, const std::vector<std::vector<uint8_t>>& pixels) {
  if (!window) return;
  const UINT dpi = WindowDpi(window);
  // The taskbar draws the big icon at 24 points: one drawn at that size stays sharp (a 32 one shrunk to it blurs).
  const int big_size = MulDiv(24, dpi, 96);
  const int small_size = MulDiv(GetSystemMetrics(SM_CXSMICON), dpi, 96);
  HICON new_big = Pick(big_size, sizes, pixels);
  HICON new_small = Pick(small_size, sizes, pixels);
  if (new_big) SendMessageW(window, WM_SETICON, ICON_BIG, reinterpret_cast<LPARAM>(new_big));
  if (new_small) SendMessageW(window, WM_SETICON, ICON_SMALL, reinterpret_cast<LPARAM>(new_small));
  if (new_big && window_big) DestroyIcon(window_big);
  if (new_small && window_small) DestroyIcon(window_small);
  if (new_big) window_big = new_big;
  if (new_small) window_small = new_small;
  // The tray icon is its own copy (it keeps it while the window's change).
  tray::SetIcon(Pick(small_size, sizes, pixels));
}

namespace {

// The newest shortcut icon asked for: an older one still being put on gives way to it.
std::atomic<int> shortcut_icon_turn{0};
std::mutex shortcut_icon_lock;

std::wstring Lower(std::wstring text) {
  for (auto& c : text) c = static_cast<wchar_t>(std::towlower(c));
  return text;
}

std::wstring KnownFolder(REFKNOWNFOLDERID id) {
  PWSTR got = nullptr;
  std::wstring path;
  if (SUCCEEDED(SHGetKnownFolderPath(id, 0, nullptr, &got)) && got) path = got;
  CoTaskMemFree(got);
  return path;
}

// Every .lnk in [folder] (and its subfolders, [depth] deep).
void Shortcuts(const std::wstring& folder, int depth, std::vector<std::wstring>* found) {
  if (folder.empty()) return;
  WIN32_FIND_DATAW item;
  HANDLE search = FindFirstFileW((folder + L"\\*").c_str(), &item);
  if (search == INVALID_HANDLE_VALUE) return;
  do {
    const std::wstring name = item.cFileName;
    if (name == L"." || name == L"..") continue;
    const std::wstring path = folder + L"\\" + name;
    if (item.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) {
      if (depth > 0 && !(item.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT)) Shortcuts(path, depth - 1, found);
    } else if (name.size() > 4 && Lower(name.substr(name.size() - 4)) == L".lnk") {
      found->push_back(path);
    }
  } while (FindNextFileW(search, &item));
  FindClose(search);
}

// Whether the file at [path] holds exactly [bytes].
bool SameFile(const std::wstring& path, const std::vector<uint8_t>& bytes) {
  HANDLE file = CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr, OPEN_EXISTING, 0, nullptr);
  if (file == INVALID_HANDLE_VALUE) return false;
  LARGE_INTEGER size = {};
  bool same = GetFileSizeEx(file, &size) && size.QuadPart == static_cast<LONGLONG>(bytes.size());
  if (same) {
    std::vector<uint8_t> got(bytes.size());
    DWORD bytes_read = 0;
    same = ReadFile(file, got.data(), static_cast<DWORD>(got.size()), &bytes_read, nullptr) && bytes_read == got.size() &&
           got == bytes;
  }
  CloseHandle(file);
  return same;
}

void PutShortcutIcon(std::vector<uint8_t> ico, std::wstring name, int turn) {
  std::lock_guard<std::mutex> hold(shortcut_icon_lock);
  if (turn != shortcut_icon_turn.load()) return;
  wchar_t exe[MAX_PATH] = {};
  if (!GetModuleFileNameW(nullptr, exe, MAX_PATH)) return;
  const std::wstring exe_path = exe;
  const std::wstring app_folder = exe_path.substr(0, exe_path.find_last_of(L'\\'));
  std::wstring icon = app_folder + L"\\destinova.ico";
  std::wstring icons_root, icons_folder;
  const std::wstring exe_lower = Lower(exe_path);
  wchar_t local[MAX_PATH] = {};
  const DWORD local_length = GetEnvironmentVariableW(L"LOCALAPPDATA", local, MAX_PATH);
  if (local_length > 0 && local_length < MAX_PATH) {
    icons_root = std::wstring(local) + L"\\Destinova\\app-icons";
    // Stable and Test can run side by side. Keep each installation's icons out of the other's cleanup scan.
    icons_folder = icons_root + L"\\" + std::to_wstring(std::hash<std::wstring>{}(exe_lower));
  }
  if (!ico.empty()) {
    if (icons_folder.empty()) return;
    CreateDirectoryW((std::wstring(local) + L"\\Destinova").c_str(), nullptr);
    CreateDirectoryW(icons_root.c_str(), nullptr);
    CreateDirectoryW(icons_folder.c_str(), nullptr);
    // A new file for each colour: Windows keeps icons it has seen by their file's name. ("v2": the first ones could
    // be read by Explorer while being rewritten at sign-in, when the app starts with Windows, and it then kept a blank
    // icon for them.)
    icon = icons_folder + L"\\icon-v2-" + name + L".ico";
    if (!SameFile(icon, ico)) {
      // Written beside it and then put in its place in one step, so Explorer never reads half a file.
      const std::wstring part = icon + L".part";
      HANDLE file = CreateFileW(part.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
      if (file == INVALID_HANDLE_VALUE) return;
      DWORD wrote = 0;
      const BOOL ok = WriteFile(file, ico.data(), static_cast<DWORD>(ico.size()), &wrote, nullptr);
      CloseHandle(file);
      if (!ok || wrote != ico.size() || !MoveFileExW(part.c_str(), icon.c_str(), MOVEFILE_REPLACE_EXISTING)) {
        DeleteFileW(part.c_str());
        return;
      }
    }
  } else if (GetFileAttributesW(icon.c_str()) == INVALID_FILE_ATTRIBUTES) {
    // Not installed by the installer (a build run from its folder): its exe's own icon.
    icon = exe_path;
  }

  const HRESULT com = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
  std::vector<std::wstring> links;
  Shortcuts(KnownFolder(FOLDERID_Programs), 2, &links);
  Shortcuts(KnownFolder(FOLDERID_Desktop), 0, &links);
  const std::wstring roaming = KnownFolder(FOLDERID_RoamingAppData);
  if (!roaming.empty()) {
    Shortcuts(roaming + L"\\Microsoft\\Internet Explorer\\Quick Launch\\User Pinned\\TaskBar", 0, &links);
    Shortcuts(roaming + L"\\Microsoft\\Internet Explorer\\Quick Launch\\User Pinned\\StartMenu", 0, &links);
  }
  const std::wstring icon_lower = Lower(icon);
  bool changed = false;
  for (const auto& link : links) {
    IShellLinkW* shortcut = nullptr;
    if (FAILED(CoCreateInstance(CLSID_ShellLink, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&shortcut)))) break;
    IPersistFile* file = nullptr;
    if (SUCCEEDED(shortcut->QueryInterface(IID_PPV_ARGS(&file)))) {
      if (SUCCEEDED(file->Load(link.c_str(), STGM_READWRITE))) {
        wchar_t target[MAX_PATH] = {}, current[MAX_PATH] = {};
        int index = 0;
        if (SUCCEEDED(shortcut->GetPath(target, MAX_PATH, nullptr, SLGP_UNCPRIORITY)) && Lower(target) == exe_lower) {
          shortcut->GetIconLocation(current, MAX_PATH, &index);
          if (Lower(current) != icon_lower || index != 0) {
            if (SUCCEEDED(shortcut->SetIconLocation(icon.c_str(), 0)) && SUCCEEDED(file->Save(link.c_str(), TRUE))) {
              SHChangeNotify(SHCNE_UPDATEITEM, SHCNF_PATHW | SHCNF_FLUSHNOWAIT, link.c_str(), nullptr);
              changed = true;
            }
          }
        }
      }
      file->Release();
    }
    shortcut->Release();
  }
  if (changed) SHChangeNotify(SHCNE_ASSOCCHANGED, SHCNF_IDLIST | SHCNF_FLUSHNOWAIT, nullptr, nullptr);
  if (SUCCEEDED(com)) CoUninitialize();

  // The other colours' files aren't used by any shortcut now.
  if (icons_folder.empty()) return;
  WIN32_FIND_DATAW item;
  HANDLE search = FindFirstFileW((icons_folder + L"\\icon-*.ico").c_str(), &item);
  if (search == INVALID_HANDLE_VALUE) return;
  do {
    const std::wstring path = icons_folder + L"\\" + item.cFileName;
    if (Lower(path) != icon_lower) DeleteFileW(path.c_str());
  } while (FindNextFileW(search, &item));
  FindClose(search);
}

}  // namespace

void SetShortcutIcon(const std::vector<uint8_t>& ico, const std::wstring& name) {
  const int turn = ++shortcut_icon_turn;
  std::thread(PutShortcutIcon, ico, name, turn).detach();
}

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

}  // namespace desktop
