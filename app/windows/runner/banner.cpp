#include "banner.h"

#include "capture_guard.h"

#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <cwctype>
#include <memory>
#include <vector>

// GDI+'s headers use min and max, which NOMINMAX takes away.
namespace Gdiplus {
using std::max;
using std::min;
}  // namespace Gdiplus
#include <gdiplus.h>

#include <d2d1.h>
#include <dwrite.h>
#include <wrl/client.h>

namespace banner {
namespace {

constexpr wchar_t kClassName[] = L"DestinovaBanner";
constexpr UINT_PTR kTimer = 1;
constexpr ULONGLONG kStayMs = 5000;    // how long it stays
constexpr ULONGLONG kCallStayMs = 90000;  // a call's: until it stops ringing (Hide), at most this long
constexpr ULONGLONG kAfterHoverMs = 2000;  // and after the mouse leaves it
constexpr ULONGLONG kInMs = 380, kOutMs = 220, kBackMs = 200;

const Gdiplus::Color kCard(244, 0x1C, 0x1C, 0x1E);
const Gdiplus::Color kEdge(30, 0xFF, 0xFF, 0xFF);
const Gdiplus::Color kInk(255, 0xF5, 0xF5, 0xF7);
const Gdiplus::Color kSoft(255, 0xD1, 0xD1, 0xD6);
const Gdiplus::Color kMuted(255, 0x8E, 0x8E, 0x93);
const Gdiplus::Color kDecline(255, 0xED, 0x42, 0x45);
const Gdiplus::Color kAnswer(255, 0x3B, 0xA5, 0x5C);

HWND window = nullptr;
ULONG_PTR gdiplus_token = 0;
Content content;
std::unique_ptr<Gdiplus::Bitmap> picture;
std::function<void(const std::string&)> clicked;

// The drawn card (with its shadow around it), kept while it moves.
HDC memory = nullptr;
HBITMAP bitmap = nullptr;
HGDIOBJ old_bitmap = nullptr;
SIZE size = {0, 0};
int left = 0;      // the window's left edge on screen
int shown_y = 0;   // its top while shown
int hidden_y = 0;  // and above the screen, where it slides from
float scale = 1;

enum class Phase { hidden, moving, shown, leaving };
Phase phase = Phase::hidden;
// The move under way: from and to (top, opacity), when it started and how long it takes.
int from_y = 0, to_y = 0;
double from_alpha = 0, to_alpha = 0;
ULONGLONG move_start = 0, move_ms = 0;
bool move_springs = false;  // overshoots a little and settles, like a phone's
int now_y = 0;
double now_alpha = 0;
ULONGLONG stay_until = 0;
bool hovered = false;
bool pressed = false;
bool dragged = false;
int press_y = 0;
int press_top = 0;
// A call's buttons, where they are in the window (empty for a message).
Gdiplus::RectF answer_box, decline_box;

bool IsCall() { return !content.answer.empty() || !content.decline.empty(); }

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

void RoundedRect(Gdiplus::GraphicsPath& path, float x, float y, float w, float h, float r) {
  r = (std::min)(r, (std::min)(w, h) / 2);
  const float d = r * 2;
  path.AddArc(x, y, d, d, 180, 90);
  path.AddArc(x + w - d, y, d, d, 270, 90);
  path.AddArc(x + w - d, y + h - d, d, d, 0, 90);
  path.AddArc(x, y + h - d, d, d, 90, 90);
  path.CloseFigure();
}

// The words (who, where, the message, the first letter) are drawn with Direct2D and DirectWrite: GDI+ has no font
// fallback, so an emoji came out as an empty box. DirectWrite finds it in Segoe UI Emoji and draws it in colour.
using Microsoft::WRL::ComPtr;

IDWriteFactory* Writer() {
  static IDWriteFactory* const made = [] {
    IDWriteFactory* f = nullptr;
    if (FAILED(DWriteCreateFactory(DWRITE_FACTORY_TYPE_SHARED, __uuidof(IDWriteFactory),
                                   reinterpret_cast<IUnknown**>(&f)))) {
      return static_cast<IDWriteFactory*>(nullptr);
    }
    return f;
  }();
  return made;
}

ID2D1Factory* Painter() {
  static ID2D1Factory* const made = [] {
    ID2D1Factory* f = nullptr;
    if (FAILED(D2D1CreateFactory(D2D1_FACTORY_TYPE_SINGLE_THREADED, &f))) return static_cast<ID2D1Factory*>(nullptr);
    return f;
  }();
  return made;
}

D2D1_COLOR_F ColorOf(const Gdiplus::Color& c) {
  return D2D1::ColorF(c.GetR() / 255.0f, c.GetG() / 255.0f, c.GetB() / 255.0f, c.GetA() / 255.0f);
}

// A custom emoji's picture in the message, a square on the line like a letter (DirectWrite asks it where it goes).
class EmojiPicture : public IDWriteInlineObject {
 public:
  EmojiPicture(const Content::Emoji& emoji, float side) : side_(side) {
    if (emoji.width <= 0 || emoji.height <= 0 || emoji.rgba.size() < static_cast<size_t>(emoji.width) * emoji.height * 4) {
      return;
    }
    width_ = emoji.width;
    height_ = emoji.height;
    // Blue green red, alpha premultiplied, as Direct2D takes it.
    pixels_.resize(emoji.rgba.size());
    for (size_t i = 0; i + 3 < emoji.rgba.size(); i += 4) {
      const unsigned a = emoji.rgba[i + 3];
      pixels_[i] = static_cast<uint8_t>(emoji.rgba[i + 2] * a / 255);
      pixels_[i + 1] = static_cast<uint8_t>(emoji.rgba[i + 1] * a / 255);
      pixels_[i + 2] = static_cast<uint8_t>(emoji.rgba[i] * a / 255);
      pixels_[i + 3] = static_cast<uint8_t>(a);
    }
  }
  virtual ~EmojiPicture() = default;

  // Where it's drawn (set before the text is drawn).
  void DrawOn(ID2D1RenderTarget* target) {
    target_ = target;
    drawn_.Reset();
  }

  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID id, void** out) override {
    if (id == __uuidof(IUnknown) || id == __uuidof(IDWriteInlineObject)) {
      *out = static_cast<IDWriteInlineObject*>(this);
      AddRef();
      return S_OK;
    }
    *out = nullptr;
    return E_NOINTERFACE;
  }
  ULONG STDMETHODCALLTYPE AddRef() override { return static_cast<ULONG>(InterlockedIncrement(&refs_)); }
  ULONG STDMETHODCALLTYPE Release() override {
    const ULONG left_refs = static_cast<ULONG>(InterlockedDecrement(&refs_));
    if (left_refs == 0) delete this;
    return left_refs;
  }

  HRESULT STDMETHODCALLTYPE Draw(void*, IDWriteTextRenderer*, FLOAT x, FLOAT y, BOOL, BOOL, IUnknown*) override {
    if (!target_ || pixels_.empty()) return S_OK;
    if (!drawn_) {
      const D2D1_BITMAP_PROPERTIES props =
          D2D1::BitmapProperties(D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_PREMULTIPLIED));
      if (FAILED(target_->CreateBitmap(D2D1::SizeU(width_, height_), pixels_.data(), width_ * 4, props, &drawn_))) {
        return S_OK;
      }
    }
    // Its own shape, fitted in the square.
    const float fit = side_ / static_cast<float>((std::max)(width_, height_));
    const float w = static_cast<float>(width_) * fit, h = static_cast<float>(height_) * fit;
    const float ox = x + (side_ - w) / 2, oy = y + (side_ - h) / 2;
    target_->DrawBitmap(drawn_.Get(), D2D1::RectF(ox, oy, ox + w, oy + h), 1.0f,
                        D2D1_BITMAP_INTERPOLATION_MODE_LINEAR);
    return S_OK;
  }
  HRESULT STDMETHODCALLTYPE GetMetrics(DWRITE_INLINE_OBJECT_METRICS* metrics) override {
    metrics->width = side_ + side_ * 0.1f;  // a little room after it, as a letter has
    metrics->height = side_;
    metrics->baseline = side_ * 0.84f;
    metrics->supportsSideways = FALSE;
    return S_OK;
  }
  HRESULT STDMETHODCALLTYPE GetOverhangMetrics(DWRITE_OVERHANG_METRICS* overhangs) override {
    *overhangs = {0, 0, 0, 0};
    return S_OK;
  }
  HRESULT STDMETHODCALLTYPE GetBreakConditions(DWRITE_BREAK_CONDITION* before, DWRITE_BREAK_CONDITION* after) override {
    *before = *after = DWRITE_BREAK_CONDITION_NEUTRAL;
    return S_OK;
  }

 private:
  LONG refs_ = 1;
  float side_;
  UINT32 width_ = 0, height_ = 0;
  std::vector<uint8_t> pixels_;
  ID2D1RenderTarget* target_ = nullptr;
  ComPtr<ID2D1Bitmap> drawn_;
};

ComPtr<IDWriteTextFormat> FormatOf(float px, DWRITE_FONT_WEIGHT weight) {
  ComPtr<IDWriteTextFormat> format;
  if (!Writer() || FAILED(Writer()->CreateTextFormat(L"Segoe UI", nullptr, weight, DWRITE_FONT_STYLE_NORMAL,
                                                     DWRITE_FONT_STRETCH_NORMAL, px, L"", &format))) {
    return nullptr;
  }
  return format;
}

// One line, cut with "…" where it doesn't fit.
ComPtr<IDWriteTextLayout> OneLine(const std::wstring& words, IDWriteTextFormat* format, float width, float height) {
  ComPtr<IDWriteTextLayout> layout;
  if (FAILED(Writer()->CreateTextLayout(words.c_str(), static_cast<UINT32>(words.size()), format, (std::max)(width, 1.0f),
                                        height, &layout))) {
    return nullptr;
  }
  layout->SetWordWrapping(DWRITE_WORD_WRAPPING_NO_WRAP);
  ComPtr<IDWriteInlineObject> ellipsis;
  if (SUCCEEDED(Writer()->CreateEllipsisTrimmingSign(layout.Get(), &ellipsis))) {
    DWRITE_TRIMMING trimming = {DWRITE_TRIMMING_GRANULARITY_CHARACTER, 0, 0};
    layout->SetTrimming(&trimming, ellipsis.Get());
  }
  return layout;
}

// The message in up to [max_lines] lines of [line_h], cut after the last with "…". Its custom emojis are [emojis],
// in the order of the U+FFFCs in it.
ComPtr<IDWriteTextLayout> Lines(const std::wstring& words, IDWriteTextFormat* format, float width, float line_h,
                                UINT32 max_lines, const std::vector<ComPtr<EmojiPicture>>& emojis) {
  const auto make = [&](const std::wstring& t) {
    ComPtr<IDWriteTextLayout> layout;
    if (FAILED(Writer()->CreateTextLayout(t.c_str(), static_cast<UINT32>(t.size()), format, (std::max)(width, 1.0f),
                                          100000.0f, &layout))) {
      return layout;
    }
    layout->SetWordWrapping(DWRITE_WORD_WRAPPING_WRAP);
    layout->SetLineSpacing(DWRITE_LINE_SPACING_METHOD_UNIFORM, line_h, line_h * 0.8f);
    size_t next = 0;
    for (UINT32 i = 0; i < t.size() && next < emojis.size(); i++) {
      if (t[i] != L'\xFFFC') continue;
      if (emojis[next]) layout->SetInlineObject(emojis[next].Get(), {i, 1});
      next++;
    }
    return layout;
  };
  const auto line_count = [](IDWriteTextLayout* layout) {
    DWRITE_TEXT_METRICS metrics = {};
    return layout && SUCCEEDED(layout->GetMetrics(&metrics)) ? metrics.lineCount : 0;
  };
  auto layout = make(words);
  if (!layout || line_count(layout.Get()) <= max_lines) return layout;
  // Too long: keep what fits in the lines, then take words off the end until it and "…" fit.
  std::vector<DWRITE_LINE_METRICS> lines(line_count(layout.Get()));
  UINT32 got = 0;
  if (FAILED(layout->GetLineMetrics(lines.data(), static_cast<UINT32>(lines.size()), &got))) return layout;
  size_t keep = 0;
  for (UINT32 i = 0; i < max_lines && i < got; i++) keep += lines[i].length;
  std::wstring cut = words.substr(0, (std::min)(keep, words.size()));
  for (int tries = 0; tries < 60 && !cut.empty(); tries++) {
    while (!cut.empty() && (std::iswspace(cut.back()) || IS_HIGH_SURROGATE(cut.back()))) cut.pop_back();
    auto shortened = make(cut + L"\x2026");
    if (shortened && line_count(shortened.Get()) <= max_lines) return shortened;
    const size_t space = cut.find_last_of(L" \t\r\n");
    if (space != std::wstring::npos && space > 0) {
      cut.resize(space);
    } else {
      cut.pop_back();
    }
  }
  return make(cut + L"\x2026");
}

void FreeDrawing() {
  if (memory) {
    SelectObject(memory, old_bitmap);
    DeleteDC(memory);
    memory = nullptr;
  }
  if (bitmap) DeleteObject(bitmap);
  bitmap = nullptr;
}

// Puts the window at [now_y] with [now_alpha] (the drawing given again only when [redraw]).
void Place(bool redraw) {
  if (!window || !memory) return;
  POINT at = {left, now_y};
  BLENDFUNCTION blend = {AC_SRC_OVER, 0, static_cast<BYTE>(std::lround(std::clamp(now_alpha, 0.0, 1.0) * 255)),
                         AC_SRC_ALPHA};
  if (redraw) {
    HDC screen = GetDC(nullptr);
    POINT origin = {0, 0};
    UpdateLayeredWindow(window, screen, &at, &size, memory, &origin, 0, &blend, ULW_ALPHA);
    ReleaseDC(nullptr, screen);
  } else {
    UpdateLayeredWindow(window, nullptr, &at, nullptr, nullptr, nullptr, 0, &blend, ULW_ALPHA);
  }
}

// Draws the card for [content] on the screen with the window in front, and works out where it goes.
bool Draw() {
  HWND front = GetForegroundWindow();
  HMONITOR monitor = MonitorFromWindow(front ? front : GetDesktopWindow(), MONITOR_DEFAULTTOPRIMARY);
  MONITORINFO screen = {sizeof(screen)};
  if (!GetMonitorInfoW(monitor, &screen)) return false;
  const float s = scale = DpiOf(monitor) / 96.0f;

  const float shadow = 18 * s;  // room around the card for its shadow
  const float card_w = 400 * s, pad = 14 * s, d = 42 * s, gap = 12 * s;
  // A call: room on the right for its two round buttons.
  const float button = 40 * s, button_gap = 10 * s;
  const float buttons_w = IsCall() ? 2 * button + button_gap + gap : 0;
  const float text_x = pad + d + gap, text_w = card_w - text_x - pad - buttons_w;

  Gdiplus::FontFamily family(L"Segoe UI");
  Gdiplus::FontFamily semibold_family(L"Segoe UI Semibold");
  Gdiplus::FontFamily& strong = semibold_family.IsAvailable() ? semibold_family : family;
  Gdiplus::Font title_font(&strong, 14.5f * s, Gdiplus::FontStyleRegular, Gdiplus::UnitPixel);
  Gdiplus::Font subtitle_font(&strong, 12.5f * s, Gdiplus::FontStyleRegular, Gdiplus::UnitPixel);
  Gdiplus::Font text_font(&family, 13.5f * s, Gdiplus::FontStyleRegular, Gdiplus::UnitPixel);
  Gdiplus::Font time_font(&family, 12 * s, Gdiplus::FontStyleRegular, Gdiplus::UnitPixel);
  Gdiplus::StringFormat line;
  line.SetFormatFlags(Gdiplus::StringFormatFlagsNoWrap);
  line.SetTrimming(Gdiplus::StringTrimmingEllipsisCharacter);
  Gdiplus::StringFormat lines;
  lines.SetFormatFlags(Gdiplus::StringFormatFlagsLineLimit);
  lines.SetTrimming(Gdiplus::StringTrimmingEllipsisWord);

  // The message's height: up to 3 lines.
  const float line_h = 18.5f * s;
  float text_h = line_h;
  // With DirectWrite (emojis and all); GDI+ only if it can't be had.
  ComPtr<IDWriteTextFormat> title_format, subtitle_format, text_format, letter_format;
  ComPtr<IDWriteTextLayout> text_layout;
  std::vector<ComPtr<EmojiPicture>> emojis;
  const bool direct = Writer() && Painter();
  if (direct) {
    title_format = FormatOf(14.5f * s, DWRITE_FONT_WEIGHT_SEMI_BOLD);
    subtitle_format = FormatOf(12.5f * s, DWRITE_FONT_WEIGHT_SEMI_BOLD);
    text_format = FormatOf(13.5f * s, DWRITE_FONT_WEIGHT_REGULAR);
    letter_format = FormatOf(d * 0.44f, DWRITE_FONT_WEIGHT_BOLD);
    for (const auto& emoji : content.emojis) {
      ComPtr<EmojiPicture> one;
      one.Attach(new EmojiPicture(emoji, 17 * s));
      emojis.push_back(one);
    }
    if (text_format) text_layout = Lines(content.text, text_format.Get(), text_w, line_h, 3, emojis);
  }
  if (text_layout) {
    DWRITE_TEXT_METRICS metrics = {};
    if (SUCCEEDED(text_layout->GetMetrics(&metrics))) text_h = std::clamp(metrics.height, line_h, line_h * 3 + 2 * s);
  } else {
    HDC scratch = CreateCompatibleDC(nullptr);
    {
      Gdiplus::Graphics measure(scratch);
      measure.SetTextRenderingHint(Gdiplus::TextRenderingHintAntiAliasGridFit);
      Gdiplus::RectF box;
      measure.MeasureString(content.text.c_str(), -1, &text_font, Gdiplus::RectF(0, 0, text_w, line_h * 3 + 2 * s),
                            &lines, &box);
      text_h = std::clamp(box.Height, line_h, line_h * 3 + 2 * s);
    }
    DeleteDC(scratch);
  }
  const float title_h = 20 * s;
  const float subtitle_h = content.subtitle.empty() ? 0 : 17 * s;
  const float card_h = (std::max)(pad * 2 + d, pad + title_h + subtitle_h + text_h + pad - 2 * s);

  FreeDrawing();
  size = {static_cast<LONG>(std::ceil(card_w + 2 * shadow)), static_cast<LONG>(std::ceil(card_h + 2 * shadow))};
  BITMAPINFO info = {};
  info.bmiHeader.biSize = sizeof(info.bmiHeader);
  info.bmiHeader.biWidth = size.cx;
  info.bmiHeader.biHeight = -size.cy;  // top row first
  info.bmiHeader.biPlanes = 1;
  info.bmiHeader.biBitCount = 32;
  info.bmiHeader.biCompression = BI_RGB;
  void* bits = nullptr;
  HDC screen_dc = GetDC(nullptr);
  memory = CreateCompatibleDC(screen_dc);
  bitmap = CreateDIBSection(screen_dc, &info, DIB_RGB_COLORS, &bits, nullptr, 0);
  ReleaseDC(nullptr, screen_dc);
  if (!memory || !bitmap || !bits) {
    FreeDrawing();
    return false;
  }
  old_bitmap = SelectObject(memory, bitmap);
  // Where the words go (drawn after the rest, with DirectWrite).
  Gdiplus::RectF title_box, subtitle_box, text_box, letter_box;
  std::wstring letter_text;
  ComPtr<ID2D1DCRenderTarget> target;
  if (direct) {
    const D2D1_RENDER_TARGET_PROPERTIES props = D2D1::RenderTargetProperties(
        D2D1_RENDER_TARGET_TYPE_DEFAULT, D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_PREMULTIPLIED),
        96, 96);
    const RECT all = {0, 0, size.cx, size.cy};
    if (FAILED(Painter()->CreateDCRenderTarget(&props, &target)) || FAILED(target->BindDC(memory, &all))) {
      // Not to be had: GDI+ draws the words after all.
      target.Reset();
      title_format.Reset();
      subtitle_format.Reset();
      letter_format.Reset();
      text_layout.Reset();
    }
  }
  {
    Gdiplus::Bitmap canvas(size.cx, size.cy, size.cx * 4, PixelFormat32bppPARGB, static_cast<BYTE*>(bits));
    Gdiplus::Graphics g(&canvas);
    g.Clear(Gdiplus::Color(0, 0, 0, 0));
    g.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
    g.SetPixelOffsetMode(Gdiplus::PixelOffsetModeHighQuality);
    g.SetTextRenderingHint(Gdiplus::TextRenderingHintAntiAliasGridFit);
    const float x = shadow, y = shadow, radius = 22 * s;

    // A soft shadow under it: rings fading outwards, a little lower than the card.
    for (int i = 8; i >= 1; i--) {
      const float grow = i * 2 * s;
      Gdiplus::GraphicsPath ring;
      RoundedRect(ring, x - grow, y - grow + 5 * s, card_w + 2 * grow, card_h + 2 * grow, radius + grow);
      Gdiplus::SolidBrush dark(Gdiplus::Color(static_cast<BYTE>(9 - i), 0, 0, 0));
      g.FillPath(&dark, &ring);
    }
    Gdiplus::GraphicsPath card;
    RoundedRect(card, x, y, card_w, card_h, radius);
    Gdiplus::SolidBrush fill(kCard);
    g.FillPath(&fill, &card);
    Gdiplus::Pen edge(kEdge, 1 * s);
    g.DrawPath(&edge, &card);

    // The sender's picture (or a coloured circle with their first letter), in the middle of the card's height.
    const float px = x + pad, py = y + (std::min)(pad, (card_h - d) / 2);
    Gdiplus::GraphicsPath circle;
    circle.AddEllipse(px, py, d, d);
    if (picture) {
      g.SetClip(&circle);
      g.SetInterpolationMode(Gdiplus::InterpolationModeHighQualityBicubic);
      g.DrawImage(picture.get(), Gdiplus::RectF(px, py, d, d));
      g.ResetClip();
    } else {
      Gdiplus::SolidBrush dot(Gdiplus::Color(content.color ? content.color : 0xFF8B5CF6));
      g.FillPath(&dot, &circle);
      std::wstring initial = content.title.empty() ? L"?" : content.title.substr(0, 1);
      if (content.title.size() > 1 && IS_HIGH_SURROGATE(content.title[0])) initial = content.title.substr(0, 2);
      CharUpperBuffW(initial.data(), static_cast<DWORD>(initial.size()));
      letter_box = Gdiplus::RectF(px, py + d * 0.03f, d, d);
      letter_text = initial;
    }
    if (!picture && !letter_format) {
      const std::wstring& initial = letter_text;
      Gdiplus::Font letter(&family, d * 0.44f, Gdiplus::FontStyleBold, Gdiplus::UnitPixel);
      Gdiplus::SolidBrush white(Gdiplus::Color(255, 255, 255, 255));
      Gdiplus::StringFormat centre;
      centre.SetAlignment(Gdiplus::StringAlignmentCenter);
      centre.SetLineAlignment(Gdiplus::StringAlignmentCenter);
      g.DrawString(initial.c_str(), -1, &letter, Gdiplus::RectF(px, py + d * 0.03f, d, d), &centre, &white);
    }

    // "now" on the right of the title's row, then the title, where it's from and the message.
    Gdiplus::SolidBrush ink(kInk), soft(kSoft), muted(kMuted);
    Gdiplus::RectF now_box;
    g.MeasureString(L"now", -1, &time_font, Gdiplus::PointF(0, 0), &now_box);
    float ty = y + pad - 2 * s;
    const float tx = x + text_x;
    const float now_w = IsCall() ? 0 : now_box.Width + 6 * s;  // a call has its buttons there instead
    if (!IsCall()) {
      g.DrawString(L"now", -1, &time_font, Gdiplus::PointF(x + card_w - pad - now_box.Width, ty + 2 * s), &muted);
    }
    title_box = Gdiplus::RectF(tx, ty, text_w - now_w, title_h);
    ty += title_h;
    if (!content.subtitle.empty()) {
      subtitle_box = Gdiplus::RectF(tx, ty, text_w, subtitle_h);
      ty += subtitle_h;
    }
    text_box = Gdiplus::RectF(tx, ty, text_w, text_h + 2 * s);
    if (!title_format) {
      g.DrawString(content.title.c_str(), -1, &title_font, title_box, &line, &ink);
    }
    if (!subtitle_format && !content.subtitle.empty()) {
      g.DrawString(content.subtitle.c_str(), -1, &subtitle_font, subtitle_box, &line, &muted);
    }
    if (!text_layout) {
      g.DrawString(content.text.c_str(), -1, &text_font, text_box, &lines, &soft);
    }

    // A call: Decline (red, the phone put down) and Answer (green, the phone), in the middle of the card's height.
    answer_box = decline_box = Gdiplus::RectF();
    if (IsCall()) {
      const float by = y + (card_h - button) / 2;
      answer_box = Gdiplus::RectF(x + card_w - pad - button, by, button, button);
      decline_box = Gdiplus::RectF(answer_box.X - button_gap - button, by, button, button);
      // The phone glyphs of Windows 11's icon font, or Windows 10's.
      Gdiplus::FontFamily fluent(L"Segoe Fluent Icons");
      Gdiplus::FontFamily mdl2(L"Segoe MDL2 Assets");
      Gdiplus::FontFamily& icons = fluent.IsAvailable() ? fluent : mdl2;
      Gdiplus::Font glyph(&icons, button * 0.42f, Gdiplus::FontStyleRegular, Gdiplus::UnitPixel);
      Gdiplus::StringFormat centre;
      centre.SetAlignment(Gdiplus::StringAlignmentCenter);
      centre.SetLineAlignment(Gdiplus::StringAlignmentCenter);
      Gdiplus::SolidBrush white(Gdiplus::Color(255, 255, 255, 255));
      const struct {
        const Gdiplus::RectF& box;
        const Gdiplus::Color& color;
        const wchar_t* glyph;
        bool shown;
      } buttons[] = {{decline_box, kDecline, L"\xE778", !content.decline.empty()},
                     {answer_box, kAnswer, L"\xE717", !content.answer.empty()}};
      for (const auto& b : buttons) {
        if (!b.shown) continue;
        Gdiplus::SolidBrush round(b.color);
        g.FillEllipse(&round, b.box);
        g.DrawString(b.glyph, -1, &glyph, b.box, &centre, &white);
      }
    }
  }

  if (target) {
    // The words, over what GDI+ drew (its Graphics is gone, so all of that is in the bitmap now).
    {
      target->BeginDraw();
      target->SetTextAntialiasMode(D2D1_TEXT_ANTIALIAS_MODE_GRAYSCALE);  // ClearType can't go on a see-through card
      const auto draw = [&target](IDWriteTextLayout* layout, const Gdiplus::RectF& box, const Gdiplus::Color& color) {
        if (!layout) return;
        ComPtr<ID2D1SolidColorBrush> brush;
        if (FAILED(target->CreateSolidColorBrush(ColorOf(color), &brush))) return;
        target->PushAxisAlignedClip(D2D1::RectF(box.X, box.Y, box.X + box.Width, box.Y + box.Height),
                                    D2D1_ANTIALIAS_MODE_ALIASED);
        target->DrawTextLayout(D2D1::Point2F(box.X, box.Y), layout, brush.Get(),
                               D2D1_DRAW_TEXT_OPTIONS_ENABLE_COLOR_FONT);
        target->PopAxisAlignedClip();
      };
      if (title_format) {
        draw(OneLine(content.title, title_format.Get(), title_box.Width, title_box.Height).Get(), title_box, kInk);
      }
      if (subtitle_format && !content.subtitle.empty()) {
        draw(OneLine(content.subtitle, subtitle_format.Get(), subtitle_box.Width, subtitle_box.Height).Get(),
             subtitle_box, kMuted);
      }
      for (const auto& emoji : emojis) emoji->DrawOn(target.Get());
      draw(text_layout.Get(), text_box, kSoft);
      if (letter_format && !letter_text.empty()) {
        auto letter = OneLine(letter_text, letter_format.Get(), letter_box.Width, letter_box.Height);
        if (letter) {
          letter->SetTextAlignment(DWRITE_TEXT_ALIGNMENT_CENTER);
          letter->SetParagraphAlignment(DWRITE_PARAGRAPH_ALIGNMENT_CENTER);
        }
        draw(letter.Get(), letter_box, Gdiplus::Color(255, 255, 255, 255));
      }
      target->EndDraw();
      for (const auto& emoji : emojis) emoji->DrawOn(nullptr);
    }
  }

  const RECT& area = screen.rcMonitor;
  left = area.left + (area.right - area.left - size.cx) / 2;
  shown_y = area.top + static_cast<int>(10 * s - shadow);
  hidden_y = area.top - size.cy;
  return true;
}

void Move(int to, double alpha, ULONGLONG ms, bool spring) {
  from_y = now_y;
  from_alpha = now_alpha;
  to_y = to;
  to_alpha = alpha;
  move_start = GetTickCount64();
  move_ms = ms;
  move_springs = spring;
  SetTimer(window, kTimer, 10, nullptr);
}

void Leave() {
  if (phase == Phase::hidden || phase == Phase::leaving) return;
  phase = Phase::leaving;
  Move(hidden_y, 0, kOutMs, false);
}

// A game has the mouse: it hid the cursor (aiming in a shooter) or keeps it inside its window. Then the card lets the
// mouse go through to the game (no hand cursor appearing over the game, no click landing on the card by accident).
bool GameHasMouse() {
  CURSORINFO info = {sizeof(info)};
  if (GetCursorInfo(&info) && info.flags == 0) return true;  // hidden (not just suppressed for touch or a pen)
  RECT clip;
  if (GetClipCursor(&clip)) {
    const LONG x = GetSystemMetrics(SM_XVIRTUALSCREEN), y = GetSystemMetrics(SM_YVIRTUALSCREEN);
    const LONG w = GetSystemMetrics(SM_CXVIRTUALSCREEN), h = GetSystemMetrics(SM_CYVIRTUALSCREEN);
    if (clip.left > x || clip.top > y || clip.right < x + w || clip.bottom < y + h) return true;
  }
  return false;
}

// Clicks go through the card while a game has the mouse (see GameHasMouse). Looked at only while the cursor isn't on
// the card: there, the cursor is the card's own and says nothing about the game.
void UpdatePassThrough() {
  if (!window || hovered || pressed) return;
  const LONG_PTR style = GetWindowLongPtrW(window, GWL_EXSTYLE);
  const bool through = (style & WS_EX_TRANSPARENT) != 0;
  POINT cursor;
  RECT card;
  if (!through && IsWindowVisible(window) && GetCursorPos(&cursor) && GetWindowRect(window, &card) &&
      PtInRect(&card, cursor)) {
    return;
  }
  const bool want = GameHasMouse();
  if (want != through) {
    SetWindowLongPtrW(window, GWL_EXSTYLE, want ? (style | WS_EX_TRANSPARENT) : (style & ~WS_EX_TRANSPARENT));
  }
}

void Tick() {
  const ULONGLONG now = GetTickCount64();
  UpdatePassThrough();
  if (phase == Phase::moving || phase == Phase::leaving) {
    const double t =
        move_ms ? (std::min)(1.0, static_cast<double>(now - move_start) / static_cast<double>(move_ms)) : 1.0;
    double eased;
    if (phase == Phase::leaving) {
      eased = t * t * t;  // speeds up as it goes
    } else if (move_springs) {
      // Overshoots a little and settles (an ease-out with a bounce, like a phone's banner).
      const double c = 1.4;
      eased = 1 + (c + 1) * std::pow(t - 1, 3) + c * std::pow(t - 1, 2);
    } else {
      eased = 1 - std::pow(1 - t, 3);
    }
    now_y = from_y + static_cast<int>(std::lround((to_y - from_y) * eased));
    now_alpha = from_alpha + (to_alpha - from_alpha) * (std::min)(1.0, t * 1.6);
    Place(false);
    if (t < 1) return;
    if (phase == Phase::leaving) {
      phase = Phase::hidden;
      KillTimer(window, kTimer);
      ShowWindow(window, SW_HIDE);
      FreeDrawing();
      picture.reset();
      return;
    }
    phase = Phase::shown;
    SetTimer(window, kTimer, 100, nullptr);
    return;
  }
  if (phase == Phase::shown && !hovered && !pressed && now >= stay_until) Leave();
}

LRESULT CALLBACK WndProc(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam) {
  switch (message) {
    case WM_TIMER:
      if (wparam == kTimer) Tick();
      return 0;
    case WM_MOUSEACTIVATE:
      return MA_NOACTIVATE;  // a click doesn't take the keyboard from the game
    case WM_SETCURSOR:
      SetCursor(LoadCursorW(nullptr, IDC_HAND));
      return TRUE;
    case WM_MOUSEMOVE: {
      if (!hovered) {
        hovered = true;
        TRACKMOUSEEVENT track = {sizeof(track), TME_LEAVE, hwnd, 0};
        TrackMouseEvent(&track);
      }
      if (pressed) {
        POINT at;
        GetCursorPos(&at);
        const int dy = at.y - press_y;
        if (std::abs(dy) > static_cast<int>(4 * scale)) dragged = true;
        if (dragged && phase != Phase::leaving) {
          // Up follows the mouse; down only a little, as if held on a string.
          now_y = press_top + (dy < 0 ? dy : static_cast<int>(dy * 0.25));
          Place(false);
        }
      }
      return 0;
    }
    case WM_MOUSELEAVE:
      hovered = false;
      stay_until = (std::max)(stay_until, GetTickCount64() + kAfterHoverMs);
      return 0;
    case WM_LBUTTONDOWN: {
      if (phase == Phase::leaving || phase == Phase::hidden) return 0;
      POINT at;
      GetCursorPos(&at);
      pressed = true;
      dragged = false;
      press_y = at.y;
      press_top = now_y;
      // Stops it where it is (were it still sliding in) while it's held.
      if (phase == Phase::moving) {
        phase = Phase::shown;
        SetTimer(window, kTimer, 100, nullptr);
      }
      SetCapture(hwnd);
      return 0;
    }
    case WM_LBUTTONUP:
    case WM_CAPTURECHANGED: {
      if (!pressed) return 0;
      pressed = false;
      if (message == WM_LBUTTONUP) ReleaseCapture();
      if (dragged) {
        if (now_y < shown_y - static_cast<int>(24 * scale)) {
          Leave();  // flicked up: away
        } else {
          phase = Phase::moving;  // back into place
          Move(shown_y, 1, kBackMs, false);
          stay_until = (std::max)(stay_until, GetTickCount64() + kAfterHoverMs);
        }
      } else if (message == WM_LBUTTONUP) {
        // On a call's button: answers or declines; anywhere else opens the chat.
        const Gdiplus::PointF at(static_cast<float>(static_cast<short>(LOWORD(lparam))),
                                 static_cast<float>(static_cast<short>(HIWORD(lparam))));
        const std::string target = !content.answer.empty() && answer_box.Contains(at)     ? content.answer
                                   : !content.decline.empty() && decline_box.Contains(at) ? content.decline
                                                                                           : content.target;
        Leave();
        if (clicked && !target.empty()) clicked(target);
      }
      return 0;
    }
    case WM_DESTROY:
      KillTimer(hwnd, kTimer);
      if (window == hwnd) window = nullptr;
      return 0;
  }
  return DefWindowProcW(hwnd, message, wparam, lparam);
}

bool Create() {
  if (window) return true;
  if (!StartGdiplus()) return false;
  static bool registered = false;
  HINSTANCE instance = GetModuleHandleW(nullptr);
  if (!registered) {
    WNDCLASSEXW type = {};
    type.cbSize = sizeof(type);
    type.lpfnWndProc = WndProc;
    type.hInstance = instance;
    type.hCursor = LoadCursorW(nullptr, IDC_HAND);
    type.lpszClassName = kClassName;
    if (!RegisterClassExW(&type)) return false;
    registered = true;
  }
  // Above other windows, never taking the keyboard, not on the taskbar or in Alt+Tab.
  window = CreateWindowExW(WS_EX_LAYERED | WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE, kClassName,
                           L"Destinova notification", WS_POPUP, 0, 0, 1, 1, nullptr, nullptr, instance, nullptr);
  if (!window) return false;
  // Kept out of shared screens while you share yours (capture_guard.h: not otherwise, or ShadowPlay stops).
  capture_guard::Track(window);
  return true;
}

std::unique_ptr<Gdiplus::Bitmap> PictureOf(const Content& c) {
  const int w = c.picture_width, h = c.picture_height;
  if (w <= 0 || h <= 0 || c.picture.size() < static_cast<size_t>(w) * h * 4) return nullptr;
  auto made = std::make_unique<Gdiplus::Bitmap>(w, h, PixelFormat32bppARGB);
  Gdiplus::BitmapData data;
  Gdiplus::Rect all(0, 0, w, h);
  if (made->LockBits(&all, Gdiplus::ImageLockModeWrite, PixelFormat32bppARGB, &data) != Gdiplus::Ok) return nullptr;
  for (int y = 0; y < h; y++) {
    auto* out = static_cast<uint8_t*>(data.Scan0) + static_cast<ptrdiff_t>(y) * data.Stride;
    const uint8_t* in = c.picture.data() + static_cast<size_t>(y) * w * 4;
    for (int x = 0; x < w; x++, in += 4, out += 4) {
      out[0] = in[2];
      out[1] = in[1];
      out[2] = in[0];
      out[3] = in[3];
    }
  }
  made->UnlockBits(&data);
  return made;
}

}  // namespace

void Show(const Content& given, std::function<void(const std::string&)> on_click) {
  if (!Create()) return;
  clicked = std::move(on_click);
  content = given;
  content.picture.clear();  // made into [picture]; not kept twice
  picture = PictureOf(given);
  pressed = false;
  if (GetCapture() == window) ReleaseCapture();
  const bool was_showing = phase == Phase::shown || phase == Phase::moving;
  if (!Draw()) return;
  UpdatePassThrough();
  stay_until = GetTickCount64() + kInMs + (IsCall() ? kCallStayMs : kStayMs);
  if (was_showing) {
    // A new one in place of the one showing: it settles where it is, with a small drop.
    now_y = shown_y - static_cast<int>(8 * scale);
    now_alpha = 1;
  } else {
    now_y = hidden_y;
    now_alpha = 0;
  }
  Place(true);
  SetWindowPos(window, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_SHOWWINDOW);
  phase = Phase::moving;
  Move(shown_y, 1, was_showing ? kBackMs : kInMs, !was_showing);
}

void Hide(const std::string& about) {
  if (!about.empty() && about == content.about) Leave();
}

void Close() {
  if (window) DestroyWindow(window);
  window = nullptr;
  FreeDrawing();
  picture.reset();
  phase = Phase::hidden;
}

}  // namespace banner
