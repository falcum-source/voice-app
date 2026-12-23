#include "overlay.h"

#include "capture_guard.h"
#include "resource.h"

#include <dwmapi.h>

#include <algorithm>
#include <cmath>
#include <cwchar>
#include <map>
#include <memory>

// GDI+'s headers use min and max, which NOMINMAX takes away.
namespace Gdiplus {
using std::max;
using std::min;
}  // namespace Gdiplus
#include <gdiplus.h>

namespace overlay {
namespace {

constexpr wchar_t kClassName[] = L"DestinovaOverlay";
constexpr wchar_t kWindowClassName[] = L"DestinovaOverlayWindow";
constexpr UINT_PTR kTimer = 1;
constexpr UINT kTimerMs = 500;  // how often it checks which window is in front, and stays above it
constexpr UINT_PTR kRedrawTimer = 2;
// Redrawn at most this often: each redraw makes Windows put the screen together again over the game, and speaking
// rings can flicker on and off many times a second.
constexpr ULONGLONG kRedrawGapMs = 100;
// More people than this: the rest as "+3 more". lib/ui/game_overlay.dart (_mostRows) has the same number.
constexpr size_t kMostRows = 10;
constexpr size_t kMostPictures = 150;
constexpr wchar_t kMoveHint[] = L"Drag it anywhere, then Done in Settings";

// The app's colours (lib/ui/theme.dart): the speaking ring's green, the text, a dark backing so it reads over a game.
const Gdiplus::Color kGreen(255, 0xC9, 0xF5, 0x69);
const Gdiplus::Color kInk(255, 0xF4, 0xF4, 0xF5);
const Gdiplus::Color kMuted(225, 0xC4, 0xC4, 0xCC);
const Gdiplus::Color kBacking(165, 0x10, 0x10, 0x14);
const Gdiplus::Color kBackingSpeaking(200, 0x10, 0x10, 0x14);
const Gdiplus::Color kRed(255, 0xEF, 0x44, 0x44);
// As a window (Settings::as_window): its background, plain dark or a green screen for OBS's chroma key.
constexpr COLORREF kWindowDark = RGB(0x10, 0x10, 0x14);
constexpr COLORREF kWindowGreen = RGB(0x00, 0xFF, 0x00);

HWND window = nullptr;
ULONG_PTR gdiplus_token = 0;
Settings settings;
std::wstring room_title;
std::vector<Member> members;
std::map<std::string, std::unique_ptr<Gdiplus::Bitmap>> pictures;
// What it was last drawn for: the twice-a-second check only draws again when something changed (else it's only kept
// on top), so it costs next to nothing while nobody talks.
bool changed = true;
HMONITOR drawn_on = nullptr;
ULONGLONG drawn_at = 0;   // GetTickCount64 of the last redraw
bool redraw_due = false;  // a redraw waits for [kRedrawTimer]
bool dragging = false;    // being dragged (Settings::moving): not put back where it was till you let go
std::function<void(double, double)> on_placed;

// As a window (Settings::as_window), for recording. [window] is then a normal window, drawn from [picture] when
// Windows asks; nothing above (staying on top, hiding behind the app or outside games) is done for it.
bool window_mode = false;     // what [window] was made as
bool closed_by_you = false;   // its close button: hidden until the next call
RECT window_place = {};       // where it was, for the next call (this time the app is open)
bool placed = false;
HBITMAP picture = nullptr;    // the last drawing, [picture_size], at [picture_scale]
SIZE picture_size = {};
float picture_scale = 1;

COLORREF WindowBackground() { return settings.green_background ? kWindowGreen : kWindowDark; }

// As a window, the backings are solid: half see-through over a green screen they'd turn green.
Gdiplus::Color Backing(const Gdiplus::Color& color) {
  return window_mode ? Gdiplus::Color(255, color.GetR(), color.GetG(), color.GetB()) : color;
}

bool StartGdiplus() {
  if (gdiplus_token) return true;
  Gdiplus::GdiplusStartupInput input;
  if (Gdiplus::GdiplusStartup(&gdiplus_token, &input, nullptr) != Gdiplus::Ok) {
    gdiplus_token = 0;
    return false;
  }
  return true;
}

UINT DpiOf(HMONITOR monitor) {
  using GetDpiForMonitorFn = HRESULT(WINAPI*)(HMONITOR, int, UINT*, UINT*);
  static const auto get_dpi = [] {
    HMODULE shcore = LoadLibraryW(L"shcore.dll");
    return shcore ? reinterpret_cast<GetDpiForMonitorFn>(GetProcAddress(shcore, "GetDpiForMonitor")) : nullptr;
  }();
  UINT x = 96, y = 96;
  if (get_dpi && SUCCEEDED(get_dpi(monitor, 0 /* MDT_EFFECTIVE_DPI */, &x, &y)) && x > 0) return x;
  return 96;
}

// Whether [front] is one of this app's own windows (the overlay hides then: the call is on screen already).
bool IsOurs(HWND front) {
  DWORD process = 0;
  GetWindowThreadProcessId(front, &process);
  return process == GetCurrentProcessId();
}

// Whether a window above the overlay hides part of it, so it has to be put back on top. Putting it on top when it
// already is costs the game: every z-order change makes Windows look at the windows over the game again. Other
// click-through overlays (NVIDIA's, Medal's, Steam's) are left out: they're see-through, and raising it above them
// every half second would only start a tug of war with them. So are windows Windows itself keeps hidden (cloaked:
// parts of the shell that aren't open, apps on another virtual desktop), which count as visible but show nothing.
bool Covered() {
  RECT mine;
  if (!GetWindowRect(window, &mine)) return true;
  for (HWND above = GetWindow(window, GW_HWNDPREV); above; above = GetWindow(above, GW_HWNDPREV)) {
    if (!IsWindowVisible(above)) continue;
    const LONG_PTR ex = GetWindowLongPtrW(above, GWL_EXSTYLE);
    if ((ex & WS_EX_TRANSPARENT) && (ex & WS_EX_LAYERED)) continue;
    RECT box, both;
    if (!GetWindowRect(above, &box) || !IntersectRect(&both, &box, &mine)) continue;
    DWORD cloaked = 0;
    if (SUCCEEDED(DwmGetWindowAttribute(above, DWMWA_CLOAKED, &cloaked, sizeof(cloaked))) && cloaked) continue;
    return true;
  }
  return false;
}

// Whether [front] covers its whole screen: a game in borderless or exclusive full screen, a video full screen. Not
// the desktop itself, which covers it too.
bool CoversScreen(HWND front) {
  wchar_t type[64] = L"";
  GetClassNameW(front, type, 64);
  if (wcscmp(type, L"Progman") == 0 || wcscmp(type, L"WorkerW") == 0 || wcscmp(type, L"Shell_TrayWnd") == 0) {
    return false;
  }
  RECT box;
  if (!GetWindowRect(front, &box)) return false;
  MONITORINFO screen = {sizeof(screen)};
  if (!GetMonitorInfoW(MonitorFromWindow(front, MONITOR_DEFAULTTONEAREST), &screen)) return false;
  return box.left <= screen.rcMonitor.left && box.top <= screen.rcMonitor.top && box.right >= screen.rcMonitor.right &&
         box.bottom >= screen.rcMonitor.bottom;
}

void RoundedRect(Gdiplus::GraphicsPath& path, float x, float y, float w, float h, float r) {
  r = (std::min)(r, (std::min)(w, h) / 2);
  const float d = r * 2;
  path.AddArc(x, y, d, d, 180, 90);
  path.AddArc(x + w - d, y, d, d, 270, 90);
  path.AddArc(x + w - d, y + h - d, d, d, 0, 90);
  path.AddArc(x, y + h - d, d, d, 90, 90);
  path.CloseFigure();
}

// A small icon from Windows' own icon font (the microphone, the headphones), crossed out in red.
void CrossedIcon(Gdiplus::Graphics& g, float s, float x, float y, float size, wchar_t glyph) {
  static Gdiplus::FontFamily icons(L"Segoe MDL2 Assets");
  if (icons.IsAvailable()) {
    Gdiplus::Font font(&icons, size * 0.78f, Gdiplus::FontStyleRegular, Gdiplus::UnitPixel);
    Gdiplus::SolidBrush brush(kMuted);
    Gdiplus::StringFormat centre;
    centre.SetAlignment(Gdiplus::StringAlignmentCenter);
    centre.SetLineAlignment(Gdiplus::StringAlignmentCenter);
    const wchar_t text[2] = {glyph, 0};
    g.DrawString(text, 1, &font, Gdiplus::RectF(x, y, size, size), &centre, &brush);
  }
  Gdiplus::Pen pen(kRed, 2 * s);
  pen.SetStartCap(Gdiplus::LineCapRound);
  pen.SetEndCap(Gdiplus::LineCapRound);
  const float in = size * 0.18f;
  g.DrawLine(&pen, x + in, y + in, x + size - in, y + size - in);
}

void Avatar(Gdiplus::Graphics& g, float s, float x, float y, float d, const Member& m) {
  Gdiplus::GraphicsPath circle;
  circle.AddEllipse(x, y, d, d);
  const auto found = m.picture.empty() ? pictures.end() : pictures.find(m.picture);
  if (found != pictures.end()) {
    g.SetClip(&circle);
    g.SetInterpolationMode(Gdiplus::InterpolationModeHighQualityBicubic);
    g.DrawImage(found->second.get(), Gdiplus::RectF(x, y, d, d));
    g.ResetClip();
  } else {
    Gdiplus::SolidBrush fill(Gdiplus::Color(m.color ? m.color : 0xFF8B5CF6));
    g.FillPath(&fill, &circle);
    std::wstring initial = m.name.empty() ? L"?" : m.name.substr(0, 1);
    // A letter and the second half of a pair (an emoji, some scripts) stay together.
    if (m.name.size() > 1 && IS_HIGH_SURROGATE(m.name[0])) initial = m.name.substr(0, 2);
    CharUpperBuffW(initial.data(), static_cast<DWORD>(initial.size()));
    Gdiplus::FontFamily family(L"Segoe UI");
    Gdiplus::Font font(&family, d * 0.46f, Gdiplus::FontStyleBold, Gdiplus::UnitPixel);
    Gdiplus::SolidBrush white(Gdiplus::Color(255, 255, 255, 255));
    Gdiplus::StringFormat centre;
    centre.SetAlignment(Gdiplus::StringAlignmentCenter);
    centre.SetLineAlignment(Gdiplus::StringAlignmentCenter);
    g.DrawString(initial.c_str(), -1, &font, Gdiplus::RectF(x, y + d * 0.03f, d, d), &centre, &white);
  }
  if (m.speaking) {
    Gdiplus::Pen ring(kGreen, 2.5f * s);
    g.DrawEllipse(&ring, x - 1.5f * s, y - 1.5f * s, d + 3 * s, d + 3 * s);
  }
}

// Draws it where it belongs, or hides it. Called on every change and every [kTimerMs] (games move it out of the way:
// it's put back on top).
void Render() {
  if (!window) return;
  std::vector<const Member*> shown;
  const bool moving = settings.moving && !window_mode;
  if (moving && dragging) return;  // Windows moves it; drawn again once it's let go
  for (const auto& m : members) {
    if (moving || !settings.only_talking || m.speaking) shown.push_back(&m);
  }
  HWND front = window_mode ? nullptr : GetForegroundWindow();
  // As a window: shown all through the call (empty while nobody talks, with only the people talking), so a recorder
  // keeps it.
  // Being placed: over everything, the app included.
  const bool visible = window_mode ? settings.on && !closed_by_you
                       : moving    ? settings.on && !shown.empty()
                                   : settings.on && !shown.empty() && front && front != window && !IsOurs(front) &&
                                      (!settings.only_full_screen || CoversScreen(front));
  if (!visible) {
    if (IsWindowVisible(window)) ShowWindow(window, SW_HIDE);
    return;
  }

  // Being placed: on the screen it's on (dragged to another), at first the app's.
  HMONITOR monitor = MonitorFromWindow(
      window_mode || (moving && IsWindowVisible(window)) ? window : (front ? front : GetDesktopWindow()),
      MONITOR_DEFAULTTONEAREST);
  if (!changed && monitor == drawn_on && IsWindowVisible(window)) {
    if (!window_mode && Covered()) {
      SetWindowPos(window, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
    }
    return;
  }
  // Shown already and redrawn a moment ago: this change waits for [kRedrawTimer], together with any after it.
  const ULONGLONG now = GetTickCount64();
  if (IsWindowVisible(window) && monitor == drawn_on && now - drawn_at < kRedrawGapMs) {
    if (!redraw_due) {
      redraw_due = true;
      SetTimer(window, kRedrawTimer, static_cast<UINT>(kRedrawGapMs - (now - drawn_at)), nullptr);
    }
    return;
  }
  MONITORINFO screen = {sizeof(screen)};
  if (!GetMonitorInfoW(monitor, &screen)) return;
  const float s = DpiOf(monitor) / 96.0f * static_cast<float>(std::clamp(settings.size, 0.5, 2.0));

  const float pad = 4 * s, d = 26 * s, row = d + 2 * pad, gap = 4 * s, icon = 18 * s, most_name = 190 * s;
  const bool header = (moving || !settings.only_talking) && !room_title.empty();
  const float header_h = header ? 20 * s : 0;
  const size_t rows = shown.size() > kMostRows ? kMostRows - 1 : shown.size();
  const size_t more = shown.size() - rows;

  Gdiplus::FontFamily family(L"Segoe UI");
  Gdiplus::Font name_font(&family, 13.5f * s, Gdiplus::FontStyleRegular, Gdiplus::UnitPixel);
  Gdiplus::Font bold_font(&family, 13.5f * s, Gdiplus::FontStyleBold, Gdiplus::UnitPixel);
  Gdiplus::Font small_font(&family, 11.5f * s, Gdiplus::FontStyleBold, Gdiplus::UnitPixel);
  Gdiplus::StringFormat line;
  line.SetFormatFlags(Gdiplus::StringFormatFlagsNoWrap);
  line.SetTrimming(Gdiplus::StringTrimmingEllipsisCharacter);
  line.SetLineAlignment(Gdiplus::StringAlignmentCenter);

  // Each row's width, from its name (measured in bold on a scratch surface: a row doesn't grow when they talk).
  std::vector<float> widths;
  float widest = 0;
  std::wstring more_text;
  if (more) more_text = L"+" + std::to_wstring(more) + L" more";
  HDC scratch_dc = CreateCompatibleDC(nullptr);
  {
    Gdiplus::Graphics measure(scratch_dc);
    measure.SetTextRenderingHint(Gdiplus::TextRenderingHintAntiAliasGridFit);
    auto text_width = [&](const std::wstring& text, const Gdiplus::Font& font) {
      Gdiplus::RectF box;
      measure.MeasureString(text.c_str(), -1, &font, Gdiplus::PointF(0, 0), &box);
      return (std::min)(box.Width, most_name);
    };
    for (size_t i = 0; i < rows; i++) {
      const Member& m = *shown[i];
      const int icons = (m.deafened ? 1 : 0) + (m.muted ? 1 : 0);
      const float w = pad + d + 8 * s + text_width(m.name, bold_font) + 4 * s +
                      static_cast<float>(icons) * (icon + 2 * s) + 10 * s;
      widths.push_back(w);
      widest = (std::max)(widest, w);
    }
    if (more) widest = (std::max)(widest, text_width(more_text, small_font) + 24 * s);
    if (header) widest = (std::max)(widest, text_width(room_title, small_font) + 8 * s);
    if (moving) widest = (std::max)(widest, text_width(kMoveHint, small_font) + 24 * s);
  }
  DeleteDC(scratch_dc);
  const float rows_h = static_cast<float>(rows) * row + (rows ? static_cast<float>(rows - 1) * gap : 0) +
                       (more ? gap + 22 * s : 0);
  const int width = (std::max)(1, static_cast<int>(std::ceil(widest + 4 * s)));
  const float hint_h = moving ? gap + 22 * s : 0;  // being placed: how to, under it
  const int height = (std::max)(1, static_cast<int>(std::ceil(header_h + rows_h + hint_h + 4 * s)));
  const bool custom = settings.corner == 4 && !window_mode;
  const bool right = custom ? settings.place_x > 0.5 : settings.corner == 1 || settings.corner == 3;
  const bool bottom = custom ? settings.place_y > 0.5 : settings.corner == 2 || settings.corner == 3;
  const int margin = static_cast<int>(16 * s);
  const RECT& area = screen.rcMonitor;
  POINT at = {right ? area.right - margin - width : area.left + margin,
              bottom ? area.bottom - margin - height : area.top + margin};
  if (custom) {
    // Your own spot, held by the edge on its side; kept on the screen.
    const LONG w = area.right - area.left, h = area.bottom - area.top;
    const LONG x = area.left + std::lround(std::clamp(settings.place_x, 0.0, 1.0) * w);
    const LONG y = area.top + std::lround(std::clamp(settings.place_y, 0.0, 1.0) * h);
    at = {right ? x - width : x, bottom ? y - height : y};
    at.x = std::clamp<LONG>(at.x, area.left, (std::max)(area.left, area.right - width));
    at.y = std::clamp<LONG>(at.y, area.top, (std::max)(area.top, area.bottom - height));
  }

  // Drawn into a see-through bitmap, given to Windows with its transparency (a layered window).
  BITMAPINFO info = {};
  info.bmiHeader.biSize = sizeof(info.bmiHeader);
  info.bmiHeader.biWidth = width;
  info.bmiHeader.biHeight = -height;  // top row first
  info.bmiHeader.biPlanes = 1;
  info.bmiHeader.biBitCount = 32;
  info.bmiHeader.biCompression = BI_RGB;
  void* bits = nullptr;
  HDC screen_dc = GetDC(nullptr);
  HDC memory = CreateCompatibleDC(screen_dc);
  HBITMAP bitmap = CreateDIBSection(screen_dc, &info, DIB_RGB_COLORS, &bits, nullptr, 0);
  if (!bitmap || !bits) {
    DeleteDC(memory);
    ReleaseDC(nullptr, screen_dc);
    return;
  }
  HGDIOBJ old = SelectObject(memory, bitmap);
  {
    Gdiplus::Bitmap canvas(width, height, width * 4, PixelFormat32bppPARGB, static_cast<BYTE*>(bits));
    Gdiplus::Graphics g(&canvas);
    if (window_mode) {
      const COLORREF back = WindowBackground();
      g.Clear(Gdiplus::Color(255, GetRValue(back), GetGValue(back), GetBValue(back)));
    } else {
      g.Clear(Gdiplus::Color(0, 0, 0, 0));
    }
    g.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
    g.SetPixelOffsetMode(Gdiplus::PixelOffsetModeHighQuality);
    g.SetTextRenderingHint(Gdiplus::TextRenderingHintAntiAliasGridFit);
    const float left = 2 * s;
    float y = 2 * s;

    if (header) {
      // The room's name, with a soft shadow so it reads on a bright game.
      Gdiplus::SolidBrush shadow(Gdiplus::Color(170, 0, 0, 0)), ink(kInk);
      Gdiplus::StringFormat side(&line);
      side.SetAlignment(right ? Gdiplus::StringAlignmentFar : Gdiplus::StringAlignmentNear);
      Gdiplus::RectF box(left + 4 * s, y, widest - 8 * s, header_h - 2 * s);
      Gdiplus::RectF moved = box;
      moved.Offset(1 * s, 1 * s);
      g.DrawString(room_title.c_str(), -1, &small_font, moved, &side, &shadow);
      g.DrawString(room_title.c_str(), -1, &small_font, box, &side, &ink);
      y += header_h;
    }

    for (size_t i = 0; i < rows; i++) {
      const Member& m = *shown[i];
      const float w = widths[i];
      const float x = right ? left + widest - w : left;
      Gdiplus::GraphicsPath pill;
      RoundedRect(pill, x, y, w, row, row / 2);
      Gdiplus::SolidBrush backing(Backing(m.speaking ? kBackingSpeaking : kBacking));
      g.FillPath(&backing, &pill);
      Avatar(g, s, x + pad, y + pad, d, m);
      float tx = x + pad + d + 8 * s;
      const float icons_w = static_cast<float>((m.deafened ? 1 : 0) + (m.muted ? 1 : 0)) * (icon + 2 * s);
      const float name_w = w - (tx - x) - 10 * s - icons_w - 4 * s;
      Gdiplus::SolidBrush ink(m.speaking ? kInk : kMuted);
      g.DrawString(m.name.c_str(), -1, m.speaking ? &bold_font : &name_font, Gdiplus::RectF(tx, y, name_w + 2 * s, row),
                   &line, &ink);
      tx += name_w + 4 * s;
      if (m.muted) {
        CrossedIcon(g, s, tx, y + (row - icon) / 2, icon, 0xE720);  // the microphone
        tx += icon + 2 * s;
      }
      if (m.deafened) CrossedIcon(g, s, tx, y + (row - icon) / 2, icon, 0xE7F6);  // the headphones
      y += row + gap;
    }

    if (more) {
      Gdiplus::RectF measured;
      g.MeasureString(more_text.c_str(), -1, &small_font, Gdiplus::PointF(0, 0), &measured);
      const float w = measured.Width + 20 * s, h = 22 * s;
      const float x = right ? left + widest - w : left;
      Gdiplus::GraphicsPath pill;
      RoundedRect(pill, x, y, w, h, h / 2);
      Gdiplus::SolidBrush backing(Backing(kBacking)), ink(kMuted);
      g.FillPath(&backing, &pill);
      Gdiplus::StringFormat centre(&line);
      centre.SetAlignment(Gdiplus::StringAlignmentCenter);
      g.DrawString(more_text.c_str(), -1, &small_font, Gdiplus::RectF(x, y, w, h), &centre, &ink);
      y += h + gap;
    }

    if (moving) {
      // How to place it, in a green-edged pill, and a dashed green edge round all of it.
      Gdiplus::RectF measured;
      g.MeasureString(kMoveHint, -1, &small_font, Gdiplus::PointF(0, 0), &measured);
      const float w = measured.Width + 20 * s, h = 22 * s;
      const float x = right ? left + widest - w : left;
      Gdiplus::GraphicsPath pill;
      RoundedRect(pill, x, y, w, h, h / 2);
      Gdiplus::SolidBrush backing(kBackingSpeaking), ink(kInk);
      Gdiplus::Pen edge(kGreen, 1.5f * s);
      g.FillPath(&backing, &pill);
      g.DrawPath(&edge, &pill);
      Gdiplus::StringFormat centre(&line);
      centre.SetAlignment(Gdiplus::StringAlignmentCenter);
      g.DrawString(kMoveHint, -1, &small_font, Gdiplus::RectF(x, y, w, h), &centre, &ink);
      Gdiplus::Pen dashed(kGreen, 1.5f * s);
      dashed.SetDashStyle(Gdiplus::DashStyleDash);
      g.DrawRectangle(&dashed, 1 * s, 1 * s, static_cast<float>(width) - 2 * s, static_cast<float>(height) - 2 * s);
    }
  }

  if (window_mode) {
    // Kept for WM_PAINT, which puts it in the window's corner.
    SelectObject(memory, old);
    DeleteDC(memory);
    ReleaseDC(nullptr, screen_dc);
    if (picture) DeleteObject(picture);
    picture = bitmap;
    picture_size = {width, height};
    picture_scale = s;
    InvalidateRect(window, nullptr, FALSE);
    if (!IsWindowVisible(window)) ShowWindow(window, SW_SHOWNOACTIVATE);
    changed = false;
    drawn_on = monitor;
    drawn_at = GetTickCount64();
    return;
  }

  SIZE size = {width, height};
  POINT origin = {0, 0};
  BLENDFUNCTION blend = {AC_SRC_OVER, 0,
                         static_cast<BYTE>(moving ? 255 : std::lround(std::clamp(settings.opacity, 0.2, 1.0) * 255)),
                         AC_SRC_ALPHA};
  UpdateLayeredWindow(window, screen_dc, &at, &size, memory, &origin, 0, &blend, ULW_ALPHA);
  SelectObject(memory, old);
  DeleteObject(bitmap);
  DeleteDC(memory);
  ReleaseDC(nullptr, screen_dc);
  // Above the game (which may have put itself on top since), without taking the keyboard from it: only when it was
  // hidden or something covers it.
  if (!IsWindowVisible(window) || Covered()) {
    SetWindowPos(window, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_SHOWWINDOW);
  }
  changed = false;
  drawn_on = monitor;
  drawn_at = GetTickCount64();
}

// As a window: the background, and the last drawing in the corner the settings say.
void Paint(HWND hwnd) {
  PAINTSTRUCT ps;
  HDC screen = BeginPaint(hwnd, &ps);
  RECT client;
  GetClientRect(hwnd, &client);
  const int w = (std::max)(1L, client.right), h = (std::max)(1L, client.bottom);
  HDC memory = CreateCompatibleDC(screen);
  HBITMAP bitmap = CreateCompatibleBitmap(screen, w, h);
  HGDIOBJ old = SelectObject(memory, bitmap);
  HBRUSH back = CreateSolidBrush(WindowBackground());
  RECT all = {0, 0, w, h};
  FillRect(memory, &all, back);
  DeleteObject(back);
  if (picture) {
    const int margin = static_cast<int>(10 * picture_scale);
    const bool right = settings.corner == 1 || settings.corner == 3;
    const bool bottom = settings.corner == 2 || settings.corner == 3;
    const int x = right ? w - margin - picture_size.cx : margin;
    const int y = bottom ? h - margin - picture_size.cy : margin;
    HDC source = CreateCompatibleDC(screen);
    HGDIOBJ was = SelectObject(source, picture);
    BitBlt(memory, x, y, picture_size.cx, picture_size.cy, source, 0, 0, SRCCOPY);
    SelectObject(source, was);
    DeleteDC(source);
  }
  BitBlt(screen, 0, 0, w, h, memory, 0, 0, SRCCOPY);
  SelectObject(memory, old);
  DeleteObject(bitmap);
  DeleteDC(memory);
  EndPaint(hwnd, &ps);
}

LRESULT CALLBACK WindowProc(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam) {
  switch (message) {
    case WM_PAINT:
      Paint(hwnd);
      return 0;
    case WM_ERASEBKGND:
      return 1;
    case WM_SIZE:
      InvalidateRect(hwnd, nullptr, FALSE);
      return 0;
    case WM_TIMER:
      if (wparam == kRedrawTimer) {
        KillTimer(hwnd, kRedrawTimer);
        redraw_due = false;
        Render();
      }
      return 0;
    case WM_DPICHANGED: {
      const RECT* suggested = reinterpret_cast<RECT*>(lparam);
      SetWindowPos(hwnd, nullptr, suggested->left, suggested->top, suggested->right - suggested->left,
                   suggested->bottom - suggested->top, SWP_NOZORDER | SWP_NOACTIVATE);
      changed = true;
      Render();
      return 0;
    }
    case WM_CLOSE:
      // Hidden till the next call (turning it off is in Settings).
      closed_by_you = true;
      ShowWindow(hwnd, SW_HIDE);
      return 0;
    case WM_DESTROY: {
      KillTimer(hwnd, kRedrawTimer);
      redraw_due = false;
      WINDOWPLACEMENT where = {sizeof(where)};
      if (GetWindowPlacement(hwnd, &where)) {
        window_place = where.rcNormalPosition;
        placed = true;
      }
      if (picture) DeleteObject(picture);
      picture = nullptr;
      if (window == hwnd) window = nullptr;
      return 0;
    }
  }
  return DefWindowProcW(hwnd, message, wparam, lparam);
}

LRESULT CALLBACK WndProc(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam) {
  switch (message) {
    case WM_TIMER:
      if (wparam == kRedrawTimer) {
        KillTimer(hwnd, kRedrawTimer);
        redraw_due = false;
      }
      if (wparam == kTimer && redraw_due) return 0;  // the redraw timer comes soon
      Render();
      return 0;
    case WM_NCHITTEST:
      // Clicks go to the game under it; while it's being placed, it's dragged by any part of it.
      return settings.moving ? HTCAPTION : HTTRANSPARENT;
    case WM_SETCURSOR:
      if (settings.moving) {
        SetCursor(LoadCursorW(nullptr, IDC_SIZEALL));
        return TRUE;
      }
      break;
    case WM_MOUSEACTIVATE:
      return MA_NOACTIVATE;
    case WM_ENTERSIZEMOVE:
      dragging = true;
      return 0;
    case WM_EXITSIZEMOVE: {
      // Let go: the spot, held by the edge on its side (overlay.h), for the app to keep.
      dragging = false;
      RECT box;
      MONITORINFO screen = {sizeof(screen)};
      if (GetWindowRect(hwnd, &box) && GetMonitorInfoW(MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST), &screen)) {
        const RECT& area = screen.rcMonitor;
        const double w = (std::max)(1L, area.right - area.left), h = (std::max)(1L, area.bottom - area.top);
        const bool right = (box.left + box.right) / 2 > (area.left + area.right) / 2;
        const bool bottom = (box.top + box.bottom) / 2 > (area.top + area.bottom) / 2;
        const double x = std::clamp(((right ? box.right : box.left) - area.left) / w, 0.0, 1.0);
        const double y = std::clamp(((bottom ? box.bottom : box.top) - area.top) / h, 0.0, 1.0);
        settings.corner = 4;
        settings.place_x = x;
        settings.place_y = y;
        if (on_placed) on_placed(x, y);
      }
      changed = true;
      Render();
      return 0;
    }
    case WM_DESTROY:
      KillTimer(hwnd, kTimer);
      KillTimer(hwnd, kRedrawTimer);
      redraw_due = false;
      if (window == hwnd) window = nullptr;
      return 0;
  }
  return DefWindowProcW(hwnd, message, wparam, lparam);
}

// As a window (Settings::as_window): on the taskbar, moved and sized like any other, for recorders to capture.
void CreateAsWindow() {
  static bool registered = false;
  HINSTANCE instance = GetModuleHandleW(nullptr);
  if (!registered) {
    WNDCLASSEXW type = {};
    type.cbSize = sizeof(type);
    type.lpfnWndProc = WindowProc;
    type.hInstance = instance;
    type.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    type.hIcon = LoadIconW(instance, MAKEINTRESOURCEW(IDI_APP_ICON));
    type.hIconSm = type.hIcon;
    type.lpszClassName = kWindowClassName;
    if (!RegisterClassExW(&type)) return;
    registered = true;
  }
  int x = CW_USEDEFAULT, y = CW_USEDEFAULT, width = 0, height = 0;
  if (placed) {
    x = window_place.left;
    y = window_place.top;
    width = window_place.right - window_place.left;
    height = window_place.bottom - window_place.top;
  } else {
    const UINT dpi = DpiOf(MonitorFromPoint({0, 0}, MONITOR_DEFAULTTOPRIMARY));
    width = MulDiv(300, dpi, 96);
    height = MulDiv(360, dpi, 96);
  }
  window_mode = true;
  window = CreateWindowExW(0, kWindowClassName, L"Destinova voice overlay", WS_OVERLAPPEDWINDOW & ~WS_MAXIMIZEBOX, x,
                           y, width, height, nullptr, nullptr, instance, nullptr);
  if (!window) return;
  BOOL dark = TRUE;
  DwmSetWindowAttribute(window, 20 /* DWMWA_USE_IMMERSIVE_DARK_MODE */, &dark, sizeof(dark));
  // Not kept out of capture, even while you share your screen: it's there to be recorded.
}

void Create() {
  if (window || !StartGdiplus()) return;
  if (settings.as_window) {
    CreateAsWindow();
    return;
  }
  window_mode = false;
  static bool registered = false;
  HINSTANCE instance = GetModuleHandleW(nullptr);
  if (!registered) {
    WNDCLASSEXW type = {};
    type.cbSize = sizeof(type);
    type.lpfnWndProc = WndProc;
    type.hInstance = instance;
    type.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    type.lpszClassName = kClassName;
    if (!RegisterClassExW(&type)) return;
    registered = true;
  }
  // See-through and clicked through, above other windows, never taking the keyboard, not on the taskbar or in
  // Alt+Tab.
  window = CreateWindowExW(WS_EX_LAYERED | WS_EX_TRANSPARENT | WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE,
                           kClassName, L"Destinova overlay", WS_POPUP, 0, 0, 1, 1, nullptr, nullptr, instance, nullptr);
  if (!window) return;
  // Kept out of shared screens while you share yours (capture_guard.h: not otherwise, or ShadowPlay stops).
  capture_guard::Track(window);
  SetTimer(window, kTimer, kTimerMs, nullptr);
}

}  // namespace

void SetPicture(const std::string& key, int width, int height, const std::vector<uint8_t>& rgba) {
  if (key.empty() || width <= 0 || height <= 0 || rgba.size() < static_cast<size_t>(width) * height * 4) return;
  if (!StartGdiplus()) return;
  if (pictures.size() >= kMostPictures && pictures.find(key) == pictures.end()) pictures.clear();
  auto made = std::make_unique<Gdiplus::Bitmap>(width, height, PixelFormat32bppARGB);
  Gdiplus::BitmapData data;
  Gdiplus::Rect all(0, 0, width, height);
  if (made->LockBits(&all, Gdiplus::ImageLockModeWrite, PixelFormat32bppARGB, &data) != Gdiplus::Ok) return;
  for (int y = 0; y < height; y++) {
    auto* out = static_cast<uint8_t*>(data.Scan0) + static_cast<ptrdiff_t>(y) * data.Stride;
    const uint8_t* in = rgba.data() + static_cast<size_t>(y) * width * 4;
    for (int x = 0; x < width; x++, in += 4, out += 4) {
      out[0] = in[2];  // blue
      out[1] = in[1];
      out[2] = in[0];  // red
      out[3] = in[3];
    }
  }
  made->UnlockBits(&data);
  pictures[key] = std::move(made);
  changed = true;
  Render();
}

void Update(const Settings& given, const std::wstring& title, const std::vector<Member>& list) {
  settings = given;
  room_title = title;
  members = list;
  // Dart sends fresh bitmaps when the overlay is enabled or a new call starts.
  if (!settings.on || members.empty()) pictures.clear();
  changed = true;
  // Switched between the overlay and a window: the other kind is made.
  if (window && window_mode != settings.as_window) {
    DestroyWindow(window);
    window = nullptr;
  }
  if (!settings.on) closed_by_you = false;
  if (settings.on) Create();
  if (window && !window_mode) {
    // Clicked through, except while it's being placed (a layered window that's WS_EX_TRANSPARENT never gets the
    // mouse).
    const LONG_PTR ex = GetWindowLongPtrW(window, GWL_EXSTYLE);
    const LONG_PTR want = settings.moving ? ex & ~WS_EX_TRANSPARENT : ex | WS_EX_TRANSPARENT;
    if (want != ex) SetWindowLongPtrW(window, GWL_EXSTYLE, want);
  }
  if (!settings.on && window) {
    DestroyWindow(window);
    window = nullptr;
    return;
  }
  Render();
}

void SetOnPlaced(std::function<void(double x, double y)> callback) { on_placed = std::move(callback); }

void Close() {
  if (window) DestroyWindow(window);
  window = nullptr;
  pictures.clear();
}

}  // namespace overlay
