#include "flutter_window.h"

#include <dwmapi.h>
#include <flutter/standard_method_codec.h>

#include <optional>

#include "flutter/generated_plugin_registrant.h"

namespace {

// Windows' own, undocumented way to put a blur behind a window (user32's SetWindowCompositionAttribute).
enum AccentState { kAccentDisabled = 0, kAccentBlurBehind = 3, kAccentAcrylicBlurBehind = 4 };
struct AccentPolicy {
  int state;
  int flags;
  DWORD gradient_color;  // 0xAABBGGRR: the tint over the blur
  int animation_id;
};
struct WindowCompositionAttribData {
  int attribute;  // 19: the accent policy
  PVOID data;
  SIZE_T size;
};
using SetWindowCompositionAttributeFn = BOOL(WINAPI*)(HWND, WindowCompositionAttribData*);

#ifndef DWMWA_SYSTEMBACKDROP_TYPE
#define DWMWA_SYSTEMBACKDROP_TYPE 38
#endif

// The see-through window. accent: 0 none, 3 plain blur, 4 acrylic blur (with [tint] over it, 0xAABBGGRR).
// backdrop: Windows 11's own backdrop (1 none, 2 Mica, 3 acrylic). With either, the window's frame is stretched over all of
// it, so the parts the app leaves see-through let the effect show; without, the window is solid again.
void SetGlass(HWND window, int accent, DWORD tint, int backdrop) {
  static const auto set_composition = reinterpret_cast<SetWindowCompositionAttributeFn>(
      GetProcAddress(GetModuleHandle(L"user32.dll"), "SetWindowCompositionAttribute"));
  if (set_composition) {
    AccentPolicy policy = {accent, accent == kAccentDisabled ? 0 : 2, tint, 0};
    WindowCompositionAttribData data = {19, &policy, sizeof(policy)};
    set_composition(window, &data);
  }
  // Fails harmlessly before Windows 11 22H2. The first Windows 11 turns Mica on with its own, undocumented attribute.
  if (FAILED(DwmSetWindowAttribute(window, DWMWA_SYSTEMBACKDROP_TYPE, &backdrop, sizeof(backdrop)))) {
    BOOL mica = backdrop == 2;
    DwmSetWindowAttribute(window, 1029, &mica, sizeof(mica));
  }
  const bool on = accent != kAccentDisabled || backdrop > 1;
  MARGINS margins = on ? MARGINS{-1, -1, -1, -1} : MARGINS{0, 0, 0, 0};
  DwmExtendFrameIntoClientArea(window, &margins);
}

int64_t IntArgument(const flutter::EncodableMap& args, const char* name) {
  const auto found = args.find(flutter::EncodableValue(name));
  return found == args.end() ? 0 : found->second.LongValue();
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  glass_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "destinova/glass",
      &flutter::StandardMethodCodec::GetInstance());
  glass_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
        if (call.method_name() != "set" || !args) {
          result->NotImplemented();
          return;
        }
        SetGlass(GetHandle(), static_cast<int>(IntArgument(*args, "accent")),
                 static_cast<DWORD>(IntArgument(*args, "tint")),
                 static_cast<int>(IntArgument(*args, "backdrop")));
        result->Success();
      });

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  glass_channel_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
