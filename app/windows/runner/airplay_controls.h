// Runs inside the optional UxPlay receiver, on its existing window watcher.
// UxPlay builds the pipelines before registering the AirPlay service.
#pragma once
#include "mirror_recorder.h"

namespace air_controls {
inline mirror::Recorder& Clips() {
  // The receiver exits with ExitProcess. Never join worker threads from DLL detach.
  static auto* recorder = new mirror::Recorder;
  return *recorder;
}
inline std::atomic<int> volume{100};
inline std::atomic<bool> enabled{false};
inline HWND popup = nullptr;

// GObject's public handoff signal supplies the identity and a borrowed buffer.
// Resolve the receiver's own C ABI, without requiring a system GStreamer install.
struct Tap {
  using Ptr = void*;
  using Hook = int (*)(Ptr, unsigned, Ptr, Ptr);
  size_t (*type)(const char*);
  unsigned (*lookup)(const char*, size_t);
  unsigned long (*hook)(unsigned, unsigned, Hook, Ptr, Ptr);
  Ptr (*object)(Ptr);
  Ptr (*boxed)(Ptr);
  void (*set)(Ptr, const char*, ...);
  char* (*name)(Ptr);
  void (*release)(Ptr);
  Ptr (*parent)(Ptr);
  Ptr (*find)(Ptr, const char*);
  Ptr (*pad)(Ptr, const char*);
  Ptr (*caps)(Ptr);
  Ptr (*structure)(Ptr, unsigned);
  int (*integer)(Ptr, const char*, int*);
  void (*unref)(Ptr);
  void (*mini)(Ptr);
  size_t (*size)(Ptr);
  size_t (*extract)(Ptr, size_t, Ptr, size_t);

  template <class T>
  static bool Bind(HMODULE module, const char* symbol, T& dest) {
    auto address = GetProcAddress(module, symbol);
    std::memcpy(&dest, &address, sizeof(dest));
    return address != nullptr;
  }
  bool Install() {
    auto g = GetModuleHandleW(L"libgobject-2.0-0.dll");
    auto core = GetModuleHandleW(L"libgstreamer-1.0-0.dll");
    auto glib = GetModuleHandleW(L"libglib-2.0-0.dll");
    if (!g || !core || !glib || !Bind(g, "g_type_from_name", type) || !Bind(g, "g_signal_lookup", lookup) ||
        !Bind(g, "g_signal_add_emission_hook", hook) || !Bind(g, "g_value_get_object", object) ||
        !Bind(g, "g_value_get_boxed", boxed) || !Bind(g, "g_object_set", set) || !Bind(glib, "g_free", release) ||
        !Bind(core, "gst_object_get_name", name) || !Bind(core, "gst_object_get_parent", parent) ||
        !Bind(core, "gst_bin_get_by_name", find) || !Bind(core, "gst_element_get_static_pad", pad) ||
        !Bind(core, "gst_pad_get_current_caps", caps) || !Bind(core, "gst_caps_get_structure", structure) ||
        !Bind(core, "gst_structure_get_int", integer) || !Bind(core, "gst_object_unref", unref) ||
        !Bind(core, "gst_mini_object_unref", mini) || !Bind(core, "gst_buffer_get_size", size) ||
        !Bind(core, "gst_buffer_extract", extract))
      return false;
    auto identity = type("GstIdentity");
    auto id = identity ? lookup("handoff", identity) : 0;
    return id && hook(id, 0, Handoff, this, nullptr);
  }
  static int Handoff(Ptr, unsigned count, Ptr values, Ptr context) {
    auto& t = *static_cast<Tap*>(context);
    // Public GValue layout on x64: GType and two 8-byte value slots.
    struct Value {
      size_t type;
      uint64_t data[2];
    };
    if (count != 2) return TRUE;
    auto element = t.object(values);
    auto buffer = t.boxed(static_cast<Value*>(values) + 1);
    auto label = t.name(element);
    if (!label) return TRUE;
    const bool audio = !strcmp(label, "destpcm");
    const bool avc = !strcmp(label, "desth264");
    const bool hevc = !strcmp(label, "desth265");
    t.release(label);
    if (!audio && !avc && !hevc) return TRUE;
    int w = 0, h = 0;
    if (audio) {
      auto bin = t.parent(element);
      auto gain = bin ? t.find(bin, "destgain") : nullptr;
      if (gain) {
        t.set(gain, "volume", volume.load() / 100.0, nullptr);
        t.unref(gain);
      }
      if (bin) t.unref(bin);
    } else {
      auto pad = t.pad(element, "sink");
      auto caps = pad ? t.caps(pad) : nullptr;
      if (caps) {
        auto fields = t.structure(caps, 0);
        t.integer(fields, "width", &w);
        t.integer(fields, "height", &h);
        t.mini(caps);
      }
      if (pad) t.unref(pad);
    }
    const size_t n = t.size(buffer);
    if (n && n <= 16 * 1024 * 1024) {
      auto data = std::make_shared<mirror::Bytes>(n);
      if (t.extract(buffer, 0, data->data(), n) == n)
        Clips().Feed(data, audio ? "" : avc ? "H264" : "hev1", w, h, 48000, 2);
    }
    return TRUE;
  }
};

inline void Install() {
  static Tap tap{};
  static const bool installed = GetEnvironmentVariableW(L"DESTINOVA_MIRROR_CONTROLS", nullptr, 0) && tap.Install();
  enabled = installed;
}

struct Panel {
  HWND owner;
  POINT last{};
  ULONGLONG hide = 0;
  bool slider = false, dragging = false;
  std::string status = "0";
  int hover = -1;
  int Width() const { return slider ? 318 : 156; }

  std::string Label() const {
    if (status.size() > 1) return status.substr(1);
    if (hover == 0) return status[0] == '1' ? "Stop and save recording" : "Start recording";
    if (hover == 1) return "Save replay (last 30 seconds)";
    if (hover == 2) return "Playback volume";
    return status[0] == '1' ? "Recording" : "";
  }
  void Update(HWND window) {
    if (!IsWindow(owner)) {
      PostMessageW(window, WM_CLOSE, 0, 0);
      return;
    }
    RECT rect{};
    GetClientRect(owner, &rect);
    POINT pos{(rect.right - Width()) / 2, rect.bottom - 72}, cursor{};
    GetCursorPos(&cursor);
    ClientToScreen(owner, &pos);
    auto front = GetForegroundWindow();
    bool visible = IsWindowVisible(owner) && !IsIconic(owner) && (front == owner || front == window);
    const bool inside = WindowFromPoint(cursor) == window;
    if (visible && (inside || ((last.x != cursor.x || last.y != cursor.y) && WindowFromPoint(cursor) == owner)))
      hide = GetTickCount64() + 2600;
    last = cursor;
    auto next = Clips().Command(0);
    if (status != next) {
      status = next;
      hide = GetTickCount64() + 3000;
      InvalidateRect(window, nullptr, TRUE);
    }
    if (!visible || (!dragging && GetTickCount64() > hide)) {
      hover = -1;
      slider = false;
      ShowWindow(window, SW_HIDE);
      return;
    }
    if (!inside) hover = -1;
    const int extra = Label().empty() ? 0 : 28;
    const int width = extra ? std::max(256, Width()) : Width();
    RECT oldBounds{};
    GetClientRect(window, &oldBounds);
    if (oldBounds.right != width || oldBounds.bottom != 54 + extra) {
      auto shape = CreateRoundRectRgn(0, 0, width + 1, 55 + extra, 40, 40);
      if (!SetWindowRgn(window, shape, TRUE)) DeleteObject(shape);
      InvalidateRect(window, nullptr, TRUE);
    }
    SetWindowPos(window, HWND_TOP, pos.x - (width - Width()) / 2, pos.y - extra, width, 54 + extra,
                 SWP_NOACTIVATE | SWP_SHOWWINDOW);
  }

  void Paint(HWND window) const {
    PAINTSTRUCT ps{};
    auto dc = BeginPaint(window, &ps);
    RECT bounds{};
    GetClientRect(window, &bounds);
    SetBkMode(dc, TRANSPARENT);
    SetTextColor(dc, RGB(245, 245, 248));
    auto font = CreateFontW(-21, 0, 0, 0, FW_NORMAL, 0, 0, 0, DEFAULT_CHARSET, 0, 0, CLEARTYPE_QUALITY, 0,
                            L"Segoe MDL2 Assets");
    auto old = SelectObject(dc, font);
    const int x = (bounds.right - Width()) / 2, y = bounds.bottom - 54;
    const wchar_t* icons[] = {status[0] == '1' ? L"\uE71A" : L"\uE7C8", L"\uE72C", volume ? L"\uE767" : L"\uE74F"};
    for (int i = 0; i < 3; ++i) {
      RECT button{x + 6 + i * 48, y + 4, x + 54 + i * 48, y + 50};
      if (i == hover) {
        auto brush = CreateSolidBrush(RGB(62, 65, 75));
        FillRect(dc, &button, brush);
        DeleteObject(brush);
      }
      SetTextColor(dc, i ? RGB(244, 244, 249) : RGB(255, 87, 102));
      DrawTextW(dc, icons[i], -1, &button, DT_CENTER | DT_VCENTER | DT_SINGLELINE);
    }
    SelectObject(dc, GetStockObject(DEFAULT_GUI_FONT));
    if (slider) {
      RECT track{x + 160, y + 25, x + 270, y + 29};
      FillRect(dc, &track, static_cast<HBRUSH>(GetStockObject(GRAY_BRUSH)));
      track.right = track.left + volume * 110 / 100;
      FillRect(dc, &track, static_cast<HBRUSH>(GetStockObject(WHITE_BRUSH)));
      auto level = std::to_wstring(volume.load()) + L"%";
      TextOutW(dc, x + 276, y + 20, level.c_str(), static_cast<int>(level.size()));
    }
    if (y) {
      bounds.bottom = y;
      DrawTextA(dc, Label().c_str(), -1, &bounds, DT_CENTER | DT_VCENTER | DT_SINGLELINE);
    }
    SelectObject(dc, old);
    DeleteObject(font);
    EndPaint(window, &ps);
  }
};

inline LRESULT CALLBACK Proc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
  auto p = reinterpret_cast<Panel*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
  if (!p) return DefWindowProcW(hwnd, msg, wp, lp);
  switch (msg) {
    case WM_TIMER:
      p->Update(hwnd);
      return 0;
    case WM_MOUSEACTIVATE:
      return MA_NOACTIVATE;
    case WM_PAINT:
      p->Paint(hwnd);
      return 0;
    case WM_CAPTURECHANGED:
      p->dragging = false;
      return 0;
    case WM_LBUTTONUP:
      ReleaseCapture();
      return 0;
    case WM_LBUTTONDOWN:
    case WM_MOUSEMOVE: {
      RECT r{};
      GetClientRect(hwnd, &r);
      int x = static_cast<short>(LOWORD(lp)) - (r.right - p->Width()) / 2;
      int y = static_cast<short>(HIWORD(lp));
      p->hover = y >= r.bottom - 54 && x >= 6 ? (x - 6) / 48 : -1;
      if (msg == WM_LBUTTONDOWN) {
        if (p->hover == 0 || p->hover == 1)
          p->status = Clips().Command(p->hover ? 's' : 'r');
        else if (p->hover == 2)
          p->slider = !p->slider;
        else if (p->slider && x >= 155) {
          SetCapture(hwnd);
          p->dragging = true;
        }
        p->Update(hwnd);
      }
      if (p->dragging) volume = std::clamp((x - 160) * 100 / 110, 0, 100);
      InvalidateRect(hwnd, nullptr, TRUE);
      return 0;
    }
    case WM_NCDESTROY:
      popup = nullptr;
      Clips().Reset();
      delete p;
      SetWindowLongPtrW(hwnd, GWLP_USERDATA, 0);
      break;
  }
  return DefWindowProcW(hwnd, msg, wp, lp);
}

inline void Attach(HWND owner) {
  if (!enabled) return;
  if (popup) DestroyWindow(popup);
  WNDCLASSW cls{};
  cls.hInstance = GetModuleHandleW(nullptr);
  cls.lpfnWndProc = Proc;
  cls.lpszClassName = L"DestinovaMirrorControls";
  cls.hCursor = LoadCursorW(nullptr, IDC_HAND);
  static auto background = CreateSolidBrush(RGB(27, 29, 34));
  cls.hbrBackground = background;
  RegisterClassW(&cls);
  popup = CreateWindowExW(WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE, cls.lpszClassName, L"Phone controls", WS_POPUP, 0,
                          0, 0, 0, owner, nullptr, cls.hInstance, nullptr);
  if (!popup) return;
  auto panel = new Panel{owner};
  panel->hide = GetTickCount64() + 3000;
  SetWindowLongPtrW(popup, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(panel));
  SetTimer(popup, 1, 80, nullptr);
}
}  // namespace air_controls
