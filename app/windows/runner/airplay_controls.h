// Runs inside the optional UxPlay receiver, on its existing window watcher.
// UxPlay builds the pipelines before registering the AirPlay service.
#pragma once
#include "mirror_recorder.h"
#include "mirror_motion.h"
#include <cmath>
#include <objidl.h>
namespace Gdiplus {
using std::max;
using std::min;
}  // namespace Gdiplus
#include <gdiplus.h>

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
  mirror::DockMotion motion{};
  bool slider = false, dragging = false, dirty = true;
  std::string status = "0";
  int hover = -1;
  double scale = 1, alpha = 0;
  POINT origin{};
  ULONGLONG poll = 0;
  static constexpr int width = 328, height = 146;
  static constexpr int first = 136, step = 74, center = 103;

  int Hit(int x, int y) const {
    for (int i = 0; i < 3; ++i) {
      int dx = x - first - step * i, dy = y - center;
      if (dx * dx + dy * dy <= 29 * 29) return i;
    }
    return -1;
  }

  void Update(HWND window) {
    if (!IsWindow(owner)) {
      PostMessageW(window, WM_CLOSE, 0, 0);
      return;
    }
    const auto now = GetTickCount64();
    POINT cursor{};
    GetCursorPos(&cursor);
    const bool moved = cursor.x != last.x || cursor.y != last.y;
    last = cursor;
    RECT rect{};
    GetClientRect(owner, &rect);
    POINT local = cursor;
    ScreenToClient(owner, &local);
    auto target = WindowFromPoint(cursor);
    const bool inside = IsWindowVisible(owner) && !IsIconic(owner) && PtInRect(&rect, local) &&
                        (target == owner || target == window || IsChild(owner, target));
    const auto next = motion.Step(now, inside, moved);
    if (now >= poll) {
      poll = now + 200;
      auto current = Clips().Command(0);
      if (status != current) {
        status = current;
        dirty = true;
      }
    }
    if (!next || IsIconic(owner) || !IsWindowVisible(owner)) {
      if (alpha) ShowWindow(window, SW_HIDE);
      if (dragging) ReleaseCapture();
      slider = false;
      hover = -1;
      alpha = 0;
      return;
    }
    double factor =
        std::min({GetDpiForWindow(owner) / 96.0, rect.right / double(width), rect.bottom / double(height + 18)});
    if (factor <= 0) return;
    POINT pos{LONG((rect.right - width * factor) / 2),
              LONG(rect.bottom - (height + 18 - 14 * (1 - next)) * factor)};
    ClientToScreen(owner, &pos);
    int hot = Hit(int((cursor.x - pos.x) / factor), int((cursor.y - pos.y) / factor));
    if (!dirty && alpha == next && scale == factor && hover == hot && pos.x == origin.x && pos.y == origin.y)
      return;
    alpha = next;
    scale = factor;
    origin = pos;
    hover = hot;
    dirty = false;
    Paint(window);
    if (!IsWindowVisible(window)) ShowWindow(window, SW_SHOWNOACTIVATE);
  }

  // Draw into a premultiplied surface so both the round edges and the
  // translucent background blend with the video throughout the transition.
  void Paint(HWND window) const {
    using namespace Gdiplus;
    SIZE size{LONG(std::ceil(width * scale)), LONG(std::ceil(height * scale))};
    BITMAPINFO info{};
    info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    info.bmiHeader.biWidth = size.cx;
    info.bmiHeader.biHeight = -size.cy;
    info.bmiHeader.biPlanes = 1;
    info.bmiHeader.biBitCount = 32;
    void* bits = nullptr;
    auto dc = CreateCompatibleDC(nullptr);
    auto dib = CreateDIBSection(dc, &info, DIB_RGB_COLORS, &bits, nullptr, 0);
    if (!dib) {
      DeleteDC(dc);
      return;
    }
    auto old = SelectObject(dc, dib);
    {
      Bitmap bitmap(size.cx, size.cy, size.cx * 4, PixelFormat32bppPARGB, static_cast<BYTE*>(bits));
      Graphics g(&bitmap);
      g.Clear(Color(0, 0, 0, 0));
      g.ScaleTransform(REAL(scale), REAL(scale));
      g.SetSmoothingMode(SmoothingModeAntiAlias);
      g.SetTextRenderingHint(TextRenderingHintAntiAliasGridFit);
      SolidBrush panel(Color(209, 17, 18, 21)), white(Color(255, 255, 255)), red(Color(255, 70, 88));
      Pen border(Color(22, 255, 255, 255)), divider(Color(32, 255, 255, 255));
      auto pill = [&](int x, int y, int w, int h, int d) {
        GraphicsPath path;
        path.AddArc(x, y, d, d, 180, 90);
        path.AddArc(x + w - d, y, d, d, 270, 90);
        path.AddArc(x + w - d, y + h - d, d, d, 0, 90);
        path.AddArc(x, y + h - d, d, d, 90, 90);
        path.CloseFigure();
        g.FillPath(&panel, &path);
        g.DrawPath(&border, &path);
      };
      auto text = [&](const wchar_t* str, int x, int y, int w) {
        Font font(L"Segoe UI", 12, FontStyleBold, UnitPixel);
        StringFormat align;
        align.SetAlignment(StringAlignmentCenter);
        align.SetLineAlignment(StringAlignmentCenter);
        g.DrawString(str, -1, &font, RectF(REAL(x), REAL(y - 12), REAL(w), 24), &align, &white);
      };
      pill(1, 61, 326, 84, 54);
      text(status[0] == '1' ? L"Recording" : L"Your stream", 5, center, 87);
      g.DrawLine(&divider, 92, 83, 92, 123);
      for (int i = 0; i < 3; i++) {
        const int x = first + i * step;
        SolidBrush face(i == 0 && status[0] == '1' ? Color(241, 65, 84)
                        : hover == i               ? Color(56, 55, 59)
                                                   : Color(33, 31, 32));
        g.FillEllipse(&face, x - 29, center - 29, 58, 58);
      }
      if (status[0] == '1')
        g.FillRectangle(&white, first - 8, center - 8, 16, 16);
      else
        g.FillEllipse(&red, first - 10, center - 10, 20, 20);
      Pen ink(Color(255, 255, 255), 2.5f);
      ink.SetLineCap(LineCapRound, LineCapRound, DashCapRound);
      const int r = first + step, v = r + step;
      g.DrawArc(&ink, r - 10, center - 10, 20, 20, -90, 310);
      Point arrow[] = {{r + 1, center - 15}, {r - 6, center - 10}, {r + 1, center - 5}};
      g.FillPolygon(&white, arrow, 3);
      Point speaker[] = {{v - 11, center - 4}, {v - 7, center - 4}, {v - 1, center - 9},
                         {v - 1, center + 9},  {v - 7, center + 4}, {v - 11, center + 4}};
      g.FillPolygon(&white, speaker, 6);
      if (volume) {
        g.DrawArc(&ink, v - 6, center - 6, 12, 12, -42, 84);
        g.DrawArc(&ink, v - 11, center - 11, 22, 22, -42, 84);
      } else {
        g.DrawLine(&ink, v + 4, center - 3, v + 10, center + 3);
        g.DrawLine(&ink, v + 4, center + 3, v + 10, center - 3);
      }
      if (slider) {
        pill(91, 6, 236, 44, 42);
        const int end = 109 + volume * 150 / 100;
        g.DrawLine(&divider, 109, 28, 259, 28);
        g.DrawLine(&ink, 109, 28, end, 28);
        g.FillEllipse(&white, end - 6, 22, 12, 12);
        text((std::to_wstring(volume.load()) + L"%").c_str(), 265, 28, 55);
      } else if (status.size() > 1) {
        pill(46, 8, 236, 40, 38);
        text(std::wstring(status.begin() + 1, status.end()).c_str(), 46, 28, 236);
      }
    }
    POINT src{}, dest = origin;
    BLENDFUNCTION blend{AC_SRC_OVER, 0, BYTE(alpha * 255), AC_SRC_ALPHA};
    UpdateLayeredWindow(window, nullptr, &dest, &size, dc, &src, 0, &blend, ULW_ALPHA);
    SelectObject(dc, old);
    DeleteObject(dib);
    DeleteDC(dc);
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
      ValidateRect(hwnd, nullptr);
      return 0;
    case WM_CAPTURECHANGED:
      p->dragging = false;
      return 0;
    case WM_LBUTTONUP:
      ReleaseCapture();
      return 0;
    case WM_LBUTTONDOWN:
    case WM_MOUSEMOVE: {
      const int x = int(static_cast<short>(LOWORD(lp)) / p->scale);
      const int y = int(static_cast<short>(HIWORD(lp)) / p->scale);
      if (msg == WM_LBUTTONDOWN) {
        const int hit = p->Hit(x, y);
        if (hit == 0 || hit == 1)
          p->status = Clips().Command(hit ? 's' : 'r');
        else if (hit == 2)
          p->slider = !p->slider;
        else if (p->slider && x >= 100 && x <= 268 && y >= 6 && y <= 50) {
          SetCapture(hwnd);
          p->dragging = true;
        }
        p->dirty = true;
      }
      if (p->dragging) {
        volume = std::clamp((x - 109) * 100 / 150, 0, 100);
        p->dirty = true;
      }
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
  static ULONG_PTR token = 0;
  Gdiplus::GdiplusStartupInput input;
  if (!token && Gdiplus::GdiplusStartup(&token, &input, nullptr) != Gdiplus::Ok) return;
  if (popup) DestroyWindow(popup);
  WNDCLASSW cls{};
  cls.hInstance = GetModuleHandleW(nullptr);
  cls.lpfnWndProc = Proc;
  cls.lpszClassName = L"DestinovaMirrorControls";
  cls.hCursor = LoadCursorW(nullptr, IDC_HAND);
  RegisterClassW(&cls);
  popup = CreateWindowExW(WS_EX_LAYERED | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE, cls.lpszClassName,
                          L"Phone controls", WS_POPUP, 0, 0, 0, 0, owner, nullptr, cls.hInstance, nullptr);
  if (!popup) return;
  auto panel = new Panel{owner};
  GetCursorPos(&panel->last);
  SetWindowLongPtrW(popup, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(panel));
  SetTimer(popup, 1, 16, nullptr);
}
}  // namespace air_controls
