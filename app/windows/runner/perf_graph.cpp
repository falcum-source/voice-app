#include "perf_graph.h"

#include <dwmapi.h>

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <memory>

// GDI+'s headers use min and max, which NOMINMAX takes away.
namespace Gdiplus {
using std::max;
using std::min;
}  // namespace Gdiplus
#include <gdiplus.h>

#include "resource.h"

namespace perf_graph {
namespace {

constexpr wchar_t kClassName[] = L"DestinovaPerfGraph";
constexpr int kSpan = 150;  // readings across the width: 5 minutes at one every 2 seconds
constexpr int kValues = 5;  // per reading: app processor, whole computer, 3D, encoding, decoding
constexpr UINT kTopmostCommand = 1;

// The same colours as the Performance page (lib/ui/perf_graph.dart), on the same dark surface.
const Gdiplus::Color kSurface(255, 0x19, 0x19, 0x19);
const Gdiplus::Color kInk(255, 0xEF, 0xEF, 0xEF);
const Gdiplus::Color kMuted(255, 0x9C, 0x9C, 0x9C);
const Gdiplus::Color kGrid(255, 0x30, 0x30, 0x30);
const Gdiplus::Color kBlue(255, 0x33, 0x8C, 0xED);
const Gdiplus::Color kOrange(255, 0xE7, 0x66, 0x24);
const Gdiplus::Color kAqua(255, 0x00, 0xA8, 0x88);

struct Line {
  const wchar_t* name;
  int value;  // which of a reading's numbers
  Gdiplus::Color color;
};

HWND window = nullptr;
bool topmost = true;
ULONG_PTR gdiplus_token = 0;
std::function<void()> closed;
std::vector<double> readings;
bool has_gpu = false;
std::wstring status_text;
std::wstring detail_text;

UINT DpiOf(HWND hwnd) {
  using GetDpiForWindowFn = UINT(WINAPI*)(HWND);
  static const auto get_dpi = reinterpret_cast<GetDpiForWindowFn>(
      GetProcAddress(GetModuleHandleW(L"user32.dll"), "GetDpiForWindow"));
  const UINT dpi = get_dpi && hwnd ? get_dpi(hwnd) : 96;
  return dpi ? dpi : 96;
}

std::wstring Percent(double value) {
  if (value < 0) return L"\u2013";  // an en dash (as an escape: the compiler reads this file as ANSI)
  wchar_t text[16];
  swprintf_s(text, L"%d%%", static_cast<int>(std::lround(value)));
  return text;
}

// One chart: its title and legend (with the newest values) above a 0–100% plot.
void DrawChart(Gdiplus::Graphics& g, float s, const Gdiplus::RectF& area, const wchar_t* title, const Line* lines,
               int line_count) {
  Gdiplus::FontFamily family(L"Segoe UI");
  Gdiplus::Font title_font(&family, 13 * s, Gdiplus::FontStyleBold, Gdiplus::UnitPixel);
  Gdiplus::Font text_font(&family, 12 * s, Gdiplus::FontStyleRegular, Gdiplus::UnitPixel);
  Gdiplus::Font small_font(&family, 10 * s, Gdiplus::FontStyleRegular, Gdiplus::UnitPixel);
  Gdiplus::SolidBrush ink(kInk), muted(kMuted);

  // Title, then the legend on the same row.
  g.DrawString(title, -1, &title_font, Gdiplus::PointF(area.X, area.Y), &ink);
  Gdiplus::RectF measured;
  g.MeasureString(title, -1, &title_font, Gdiplus::PointF(0, 0), &measured);
  float x = area.X + measured.Width + 12 * s;
  const size_t count = readings.size() / kValues;
  for (int l = 0; l < line_count; l++) {
    const double newest = count ? readings[(count - 1) * kValues + lines[l].value] : -1;
    const std::wstring label = std::wstring(lines[l].name) + L" " + Percent(newest);
    Gdiplus::SolidBrush dot(lines[l].color);
    g.FillEllipse(&dot, x, area.Y + 5 * s, 9 * s, 9 * s);
    x += 14 * s;
    g.DrawString(label.c_str(), -1, &text_font, Gdiplus::PointF(x, area.Y + 1 * s), &ink);
    g.MeasureString(label.c_str(), -1, &text_font, Gdiplus::PointF(0, 0), &measured);
    x += measured.Width + 10 * s;
  }

  const float left = area.X + 34 * s;
  const float top = area.Y + 24 * s;
  const float width = area.Width - (left - area.X);
  const float height = area.Height - 24 * s;
  if (width < 10 || height < 10) return;

  // Grid lines at 0, 50 and 100%, with their numbers on the left.
  Gdiplus::Pen grid(kGrid, 1);
  Gdiplus::StringFormat right;
  right.SetAlignment(Gdiplus::StringAlignmentFar);
  right.SetLineAlignment(Gdiplus::StringAlignmentCenter);
  for (int pct : {0, 50, 100}) {
    const float y = top + height - height * pct / 100.0f;
    g.DrawLine(&grid, left, y, left + width, y);
    wchar_t label[8];
    swprintf_s(label, L"%d%%", pct);
    g.DrawString(label, -1, &small_font, Gdiplus::RectF(area.X, y - 8 * s, 30 * s, 16 * s), &right, &muted);
  }

  // The lines: the newest reading at the right edge, one step per reading; gaps where a value is unknown.
  for (int l = 0; l < line_count; l++) {
    Gdiplus::Pen pen(lines[l].color, 2 * s);
    pen.SetLineJoin(Gdiplus::LineJoinRound);
    pen.SetStartCap(Gdiplus::LineCapRound);
    pen.SetEndCap(Gdiplus::LineCapRound);
    std::vector<Gdiplus::PointF> run;
    auto flush = [&]() {
      if (run.size() > 1) g.DrawLines(&pen, run.data(), static_cast<INT>(run.size()));
      run.clear();
    };
    for (size_t i = 0; i < count; i++) {
      const double value = readings[i * kValues + lines[l].value];
      if (value < 0) {
        flush();
        continue;
      }
      const float slot = static_cast<float>(kSpan - static_cast<int>(count) + static_cast<int>(i));
      const float v = static_cast<float>((std::min)(100.0, value));
      run.emplace_back(left + width * slot / (kSpan - 1), top + height - height * v / 100.0f);
    }
    flush();
  }
}

void Paint(HWND hwnd) {
  PAINTSTRUCT ps;
  HDC screen = BeginPaint(hwnd, &ps);
  RECT client;
  GetClientRect(hwnd, &client);
  const int w = client.right - client.left, h = client.bottom - client.top;
  if (w <= 0 || h <= 0) {
    EndPaint(hwnd, &ps);
    return;
  }
  // Drawn off screen first, so it doesn't flicker.
  HDC memory = CreateCompatibleDC(screen);
  HBITMAP bitmap = CreateCompatibleBitmap(screen, w, h);
  HGDIOBJ old = SelectObject(memory, bitmap);
  {
    Gdiplus::Graphics g(memory);
    g.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
    g.SetTextRenderingHint(Gdiplus::TextRenderingHintClearTypeGridFit);
    g.Clear(kSurface);
    const float s = DpiOf(hwnd) / 96.0f;
    const float pad = 14 * s;

    Gdiplus::FontFamily family(L"Segoe UI");
    Gdiplus::Font status_font(&family, 14 * s, Gdiplus::FontStyleBold, Gdiplus::UnitPixel);
    Gdiplus::Font detail_font(&family, 12 * s, Gdiplus::FontStyleRegular, Gdiplus::UnitPixel);
    Gdiplus::Font small_font(&family, 10 * s, Gdiplus::FontStyleRegular, Gdiplus::UnitPixel);
    Gdiplus::SolidBrush ink(kInk), muted(kMuted);

    float y = pad;
    g.DrawString(status_text.c_str(), -1, &status_font, Gdiplus::RectF(pad, y, w - 2 * pad, 20 * s), nullptr, &ink);
    y += 22 * s;
    Gdiplus::StringFormat wrap;
    wrap.SetTrimming(Gdiplus::StringTrimmingEllipsisWord);
    g.DrawString(detail_text.c_str(), -1, &detail_font, Gdiplus::RectF(pad, y, w - 2 * pad, 34 * s), &wrap, &muted);
    y += 40 * s;

    static const Line processor[] = {{L"Destinova", 0, kBlue}, {L"Whole computer", 1, kOrange}};
    static const Line graphics[] = {{L"Drawing (3D)", 2, kBlue}, {L"Encoding", 3, kOrange}, {L"Decoding", 4, kAqua}};
    const int charts = has_gpu ? 2 : 1;
    const float gap = 16 * s;
    const float bottom = h - pad - 14 * s;
    const float each = (bottom - y - gap * (charts - 1)) / charts;
    if (each > 40 * s) {
      DrawChart(g, s, Gdiplus::RectF(pad, y, w - 2 * pad, each), L"Processor", processor, 2);
      if (has_gpu) DrawChart(g, s, Gdiplus::RectF(pad, y + each + gap, w - 2 * pad, each), L"Graphics card", graphics, 3);
    }
    Gdiplus::StringFormat right;
    right.SetAlignment(Gdiplus::StringAlignmentFar);
    g.DrawString(L"5 min ago", -1, &small_font, Gdiplus::PointF(pad + 34 * s, bottom + 2 * s), &muted);
    g.DrawString(L"now", -1, &small_font, Gdiplus::RectF(pad, bottom + 2 * s, w - 2 * pad, 14 * s), &right, &muted);
  }
  BitBlt(screen, 0, 0, w, h, memory, 0, 0, SRCCOPY);
  SelectObject(memory, old);
  DeleteObject(bitmap);
  DeleteDC(memory);
  EndPaint(hwnd, &ps);
}

void SetTopmost(HWND hwnd, bool on) {
  topmost = on;
  SetWindowPos(hwnd, on ? HWND_TOPMOST : HWND_NOTOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
}

LRESULT CALLBACK WndProc(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam) {
  switch (message) {
    case WM_PAINT:
      Paint(hwnd);
      return 0;
    case WM_ERASEBKGND:
      return 1;
    case WM_SIZE:
      InvalidateRect(hwnd, nullptr, FALSE);
      return 0;
    case WM_GETMINMAXINFO: {
      const UINT dpi = DpiOf(hwnd);
      auto* info = reinterpret_cast<MINMAXINFO*>(lparam);
      info->ptMinTrackSize.x = MulDiv(360, dpi, 96);
      info->ptMinTrackSize.y = MulDiv(260, dpi, 96);
      return 0;
    }
    case WM_DPICHANGED: {
      const RECT* suggested = reinterpret_cast<RECT*>(lparam);
      SetWindowPos(hwnd, nullptr, suggested->left, suggested->top, suggested->right - suggested->left,
                   suggested->bottom - suggested->top, SWP_NOZORDER | SWP_NOACTIVATE);
      InvalidateRect(hwnd, nullptr, FALSE);
      return 0;
    }
    case WM_CONTEXTMENU: {
      // Right-click: keep it above other windows (games in a window, the main app) or not.
      HMENU menu = CreatePopupMenu();
      AppendMenuW(menu, MF_STRING | (topmost ? MF_CHECKED : MF_UNCHECKED), kTopmostCommand, L"Always on top");
      POINT at = {static_cast<short>(LOWORD(lparam)), static_cast<short>(HIWORD(lparam))};
      if (at.x == -1 && at.y == -1) GetCursorPos(&at);
      const UINT chosen = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_RIGHTBUTTON, at.x, at.y, 0, hwnd, nullptr);
      DestroyMenu(menu);
      if (chosen == kTopmostCommand) SetTopmost(hwnd, !topmost);
      return 0;
    }
    case WM_DESTROY: {
      window = nullptr;
      if (closed) {
        auto on_closed = std::move(closed);
        closed = nullptr;
        on_closed();
      }
      return 0;
    }
  }
  return DefWindowProcW(hwnd, message, wparam, lparam);
}

}  // namespace

void Open(std::function<void()> on_closed) {
  closed = std::move(on_closed);
  if (window) {
    if (IsIconic(window)) ShowWindow(window, SW_RESTORE);
    SetForegroundWindow(window);
    return;
  }
  if (!gdiplus_token) {
    Gdiplus::GdiplusStartupInput input;
    if (Gdiplus::GdiplusStartup(&gdiplus_token, &input, nullptr) != Gdiplus::Ok) {
      gdiplus_token = 0;
      return;
    }
  }
  static bool registered = false;
  HINSTANCE instance = GetModuleHandleW(nullptr);
  if (!registered) {
    WNDCLASSEXW type = {};
    type.cbSize = sizeof(type);
    type.style = CS_HREDRAW | CS_VREDRAW;
    type.lpfnWndProc = WndProc;
    type.hInstance = instance;
    type.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    type.hIcon = LoadIconW(instance, MAKEINTRESOURCEW(IDI_APP_ICON));
    type.hIconSm = type.hIcon;
    type.lpszClassName = kClassName;
    if (!RegisterClassExW(&type)) return;
    registered = true;
  }
  // Top right of the main screen, out of a game's way.
  RECT work = {0, 0, 1280, 800};
  SystemParametersInfoW(SPI_GETWORKAREA, 0, &work, 0);
  const UINT dpi = [] {
    HDC screen = GetDC(nullptr);
    const int value = GetDeviceCaps(screen, LOGPIXELSX);
    ReleaseDC(nullptr, screen);
    return value > 0 ? static_cast<UINT>(value) : 96u;
  }();
  const int width = MulDiv(480, dpi, 96), height = MulDiv(400, dpi, 96), margin = MulDiv(16, dpi, 96);
  window = CreateWindowExW(topmost ? WS_EX_TOPMOST : 0, kClassName, L"Destinova performance", WS_OVERLAPPEDWINDOW,
                           work.right - width - margin, work.top + margin, width, height, nullptr, nullptr, instance,
                           nullptr);
  if (!window) return;
  // A dark title bar, like the chart (this window only; Windows 10 1809 and later).
  BOOL dark = TRUE;
  DwmSetWindowAttribute(window, 20 /* DWMWA_USE_IMMERSIVE_DARK_MODE */, &dark, sizeof(dark));
  ShowWindow(window, SW_SHOWNOACTIVATE);
  UpdateWindow(window);
}

void Close() {
  closed = nullptr;
  if (window) DestroyWindow(window);
}

void Update(const std::vector<double>& values, bool gpu, const std::wstring& status, const std::wstring& detail) {
  readings = values;
  const size_t keep = static_cast<size_t>(kSpan) * kValues;
  if (readings.size() > keep) readings.erase(readings.begin(), readings.end() - keep);
  readings.resize(readings.size() / kValues * kValues);
  has_gpu = gpu;
  status_text = status;
  detail_text = detail;
  if (window) InvalidateRect(window, nullptr, FALSE);
}

}  // namespace perf_graph
