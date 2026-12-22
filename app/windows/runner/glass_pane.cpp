#include "glass_pane.h"

// Before the C++/WinRT headers, so they can implement classic COM interfaces.
#include <unknwn.h>

#include <d2d1_1.h>
#include <d2d1effects.h>
#include <dispatcherqueue.h>
#include <dwmapi.h>
#include <windows.graphics.effects.interop.h>
#include <windows.ui.composition.interop.h>

#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Foundation.Numerics.h>
#include <winrt/Windows.Graphics.Effects.h>
#include <winrt/Windows.System.h>
#include <winrt/Windows.UI.Composition.h>
#include <winrt/Windows.UI.Composition.Desktop.h>

#include <algorithm>
#include <cwchar>

namespace glass_pane {
namespace {

namespace abi = ABI::Windows::Graphics::Effects;
namespace comp = winrt::Windows::UI::Composition;
namespace effects = winrt::Windows::Graphics::Effects;
using winrt::Windows::Foundation::PropertyValue;

constexpr const wchar_t kClassName[] = L"DESTINOVA_GLASS_PANE";
constexpr float kMostBlur = 48.f;  // the strongest extra blur, in pixels at 100% scale

// Direct2D's Gaussian blur, described for the compositor (what Win2D's GaussianBlurEffect does).
struct Blur : winrt::implements<Blur, effects::IGraphicsEffect, effects::IGraphicsEffectSource,
                                abi::IGraphicsEffectD2D1Interop> {
  explicit Blur(effects::IGraphicsEffectSource source) : source_(std::move(source)) {}

  winrt::hstring Name() const { return name_; }
  void Name(const winrt::hstring& name) { name_ = name; }

  IFACEMETHODIMP GetEffectId(GUID* id) noexcept override {
    if (!id) return E_POINTER;
    // CLSID_D2D1GaussianBlur, written out so dxguid.lib isn't needed.
    *id = {0x1feb6d69, 0x2fe6, 0x4ac9, {0x8c, 0x58, 0x1d, 0x7f, 0x93, 0xe7, 0xa6, 0xa5}};
    return S_OK;
  }
  IFACEMETHODIMP GetNamedPropertyMapping(LPCWSTR name, UINT* index,
                                         abi::GRAPHICS_EFFECT_PROPERTY_MAPPING* mapping) noexcept override {
    if (!name || !index || !mapping) return E_POINTER;
    if (wcscmp(name, L"BlurAmount") != 0) return E_INVALIDARG;
    *index = D2D1_GAUSSIANBLUR_PROP_STANDARD_DEVIATION;
    *mapping = abi::GRAPHICS_EFFECT_PROPERTY_MAPPING_DIRECT;
    return S_OK;
  }
  IFACEMETHODIMP GetPropertyCount(UINT* count) noexcept override {
    if (!count) return E_POINTER;
    *count = 3;
    return S_OK;
  }
  IFACEMETHODIMP GetProperty(UINT index, ABI::Windows::Foundation::IPropertyValue** value) noexcept override {
    if (!value) return E_POINTER;
    *value = nullptr;
    try {
      winrt::Windows::Foundation::IInspectable made{nullptr};
      switch (index) {
        case D2D1_GAUSSIANBLUR_PROP_STANDARD_DEVIATION: made = PropertyValue::CreateSingle(0.f); break;
        case D2D1_GAUSSIANBLUR_PROP_OPTIMIZATION:
          made = PropertyValue::CreateUInt32(D2D1_GAUSSIANBLUR_OPTIMIZATION_BALANCED);
          break;
        // Hard: the edges don't fade to see-through.
        case D2D1_GAUSSIANBLUR_PROP_BORDER_MODE: made = PropertyValue::CreateUInt32(D2D1_BORDER_MODE_HARD); break;
        default: return E_BOUNDS;
      }
      return winrt::get_unknown(made)->QueryInterface(__uuidof(ABI::Windows::Foundation::IPropertyValue),
                                                      reinterpret_cast<void**>(value));
    } catch (...) {
      return winrt::to_hresult();
    }
  }
  IFACEMETHODIMP GetSource(UINT index, abi::IGraphicsEffectSource** source) noexcept override {
    if (!source) return E_POINTER;
    *source = nullptr;
    if (index != 0) return E_BOUNDS;
    return winrt::get_unknown(source_)->QueryInterface(__uuidof(abi::IGraphicsEffectSource),
                                                       reinterpret_cast<void**>(source));
  }
  IFACEMETHODIMP GetSourceCount(UINT* count) noexcept override {
    if (!count) return E_POINTER;
    *count = 1;
    return S_OK;
  }

 private:
  winrt::hstring name_{L"Blur"};
  effects::IGraphicsEffectSource source_;
};

// The compositor needs a dispatcher queue on its thread. Made once and kept as long as the app runs. Never freed on
// purpose: that would happen after COM has shut down, and crash the app as it closes.
struct Core {
  winrt::Windows::System::DispatcherQueueController queue{nullptr};
  comp::Compositor compositor{nullptr};
};
Core& core = *new Core;

struct Pane {
  HWND window = nullptr;
  comp::Desktop::DesktopWindowTarget target{nullptr};
  comp::SpriteVisual visual{nullptr};
  comp::CompositionEffectBrush brush{nullptr};
  comp::CompositionRoundedRectangleGeometry shape{nullptr};
};
Pane pane;
HWND main_window = nullptr;
double blur = 0;
HWINEVENTHOOK cloaks = nullptr;

LRESULT CALLBACK Proc(HWND window, UINT message, WPARAM wparam, LPARAM lparam) {
  // Never takes the keyboard: a click on it (only possible at the main window's rounded corners) does nothing.
  if (message == WM_MOUSEACTIVATE) return MA_NOACTIVATE;
  return DefWindowProcW(window, message, wparam, lparam);
}

// The main window went to another virtual desktop, or came back: Windows hides it ("cloaks") without telling it.
void CALLBACK Cloaked(HWINEVENTHOOK, DWORD, HWND window, LONG object, LONG, DWORD, DWORD) {
  if (window == main_window && object == OBJID_WINDOW) Follow();
}

void EnsureCompositor() {
  if (core.compositor) return;
  if (!winrt::Windows::System::DispatcherQueue::GetForCurrentThread()) {
    // Not linked, so nothing new has to load when the app starts.
    using CreateFn = HRESULT(WINAPI*)(DispatcherQueueOptions, ABI::Windows::System::IDispatcherQueueController**);
    const HMODULE library = LoadLibraryExW(L"CoreMessaging.dll", nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32);
    const auto create =
        library ? reinterpret_cast<CreateFn>(GetProcAddress(library, "CreateDispatcherQueueController")) : nullptr;
    if (!create) winrt::throw_hresult(E_NOTIMPL);
    const DispatcherQueueOptions options = {sizeof(options), DQTYPE_THREAD_CURRENT, DQTAT_COM_NONE};
    winrt::check_hresult(create(
        options, reinterpret_cast<ABI::Windows::System::IDispatcherQueueController**>(winrt::put_abi(core.queue))));
  }
  core.compositor = comp::Compositor();
}

void Create() {
  EnsureCompositor();
  static const bool registered = [] {
    WNDCLASSW type = {};
    type.lpfnWndProc = Proc;
    type.hInstance = GetModuleHandle(nullptr);
    type.hCursor = LoadCursor(nullptr, IDC_ARROW);
    type.lpszClassName = kClassName;
    return RegisterClassW(&type) != 0;
  }();
  if (!registered) winrt::throw_last_error();
  // No title and a tool window: not in Alt+Tab, the taskbar or the list of windows to share.
  pane.window = CreateWindowExW(WS_EX_NOREDIRECTIONBITMAP | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE, kClassName, L"",
                                WS_POPUP, 0, 0, 0, 0, nullptr, nullptr, GetModuleHandle(nullptr), nullptr);
  if (!pane.window) winrt::throw_last_error();
  const BOOL on = TRUE;
  // Lets it see what's behind it (Windows 11).
  winrt::check_hresult(
      DwmSetWindowAttribute(pane.window, 17 /* DWMWA_USE_HOSTBACKDROPBRUSH */, &on, sizeof(on)));
  DwmSetWindowAttribute(pane.window, DWMWA_TRANSITIONS_FORCEDISABLED, &on, sizeof(on));

  const auto interop = core.compositor.as<ABI::Windows::UI::Composition::Desktop::ICompositorDesktopInterop>();
  winrt::check_hresult(interop->CreateDesktopWindowTarget(
      pane.window, FALSE,
      reinterpret_cast<ABI::Windows::UI::Composition::Desktop::IDesktopWindowTarget**>(winrt::put_abi(pane.target))));

  const auto effect = winrt::make<Blur>(comp::CompositionEffectSourceParameter(L"behind"));
  pane.brush = core.compositor.CreateEffectFactory(effect, {L"Blur.BlurAmount"}).CreateBrush();
  pane.brush.SetSourceParameter(L"behind", core.compositor.CreateHostBackdropBrush());
  pane.shape = core.compositor.CreateRoundedRectangleGeometry();
  pane.visual = core.compositor.CreateSpriteVisual();
  pane.visual.Brush(pane.brush);
  pane.visual.Clip(core.compositor.CreateGeometricClip(pane.shape));
  pane.target.Root(pane.visual);

  // From every process: Windows' shell does the cloaking. Rare, and answered on this thread.
  cloaks = SetWinEventHook(0x8017 /* EVENT_OBJECT_CLOAKED */, 0x8018 /* EVENT_OBJECT_UNCLOAKED */, nullptr, Cloaked,
                           0, 0, WINEVENT_OUTOFCONTEXT);
}

float Scale() { return static_cast<float>(GetDpiForWindow(main_window)) / 96.f; }

// What's behind a window reaches it already blurred by Windows, by a fixed amount. So the first half fades that in
// over the unblurred view, and the second half blurs it further.
void Update() {
  const float amount = static_cast<float>(blur);
  pane.visual.Opacity((std::min)(1.f, amount * 2));
  pane.brush.Properties().InsertScalar(L"Blur.BlurAmount", (std::max)(0.f, amount * 2 - 1) * kMostBlur * Scale());
}

// Windows 11 squares the corners of a window that's maximized, snapped or full screen.
bool Rounded() {
  if (IsZoomed(main_window) || !(GetWindowLongPtr(main_window, GWL_STYLE) & WS_CAPTION)) return false;
  using IsArrangedFn = BOOL(WINAPI*)(HWND);
  static const auto arranged =
      reinterpret_cast<IsArrangedFn>(GetProcAddress(GetModuleHandleW(L"user32.dll"), "IsWindowArranged"));
  return !arranged || !arranged(main_window);
}

}  // namespace

bool Show(HWND main, double amount) {
  main_window = main;
  blur = (std::max)(0., (std::min)(1., amount));
  try {
    if (!pane.window) Create();
    Update();
  } catch (...) {
    Close();
    return false;
  }
  Follow();
  return true;
}

void Follow() {
  if (!pane.window || !main_window) return;
  DWORD cloaked = 0;
  DwmGetWindowAttribute(main_window, DWMWA_CLOAKED, &cloaked, sizeof(cloaked));
  RECT client = {};
  GetClientRect(main_window, &client);
  if (!IsWindowVisible(main_window) || IsIconic(main_window) || cloaked || IsRectEmpty(&client)) {
    if (IsWindowVisible(pane.window)) ShowWindow(pane.window, SW_HIDE);
    return;
  }
  POINT corner = {0, 0};
  ClientToScreen(main_window, &corner);
  try {
    const winrt::Windows::Foundation::Numerics::float2 size{static_cast<float>(client.right),
                                                            static_cast<float>(client.bottom)};
    const float radius = Rounded() ? 8.f * Scale() : 0.f;
    pane.visual.Size(size);
    pane.shape.Size(size);
    pane.shape.CornerRadius({radius, radius});
  } catch (...) {
    Close();
    return;
  }
  SetWindowPos(pane.window, main_window, corner.x, corner.y, client.right, client.bottom,
               SWP_NOACTIVATE | SWP_NOOWNERZORDER | SWP_SHOWWINDOW);
}

void Close() {
  if (cloaks) UnhookWinEvent(cloaks);
  cloaks = nullptr;
  const HWND window = pane.window;
  pane = {};
  if (window) DestroyWindow(window);
}

}  // namespace glass_pane
