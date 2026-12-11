#include "flutter_window.h"

#include <dwmapi.h>
#include <flutter/standard_method_codec.h>

#include <algorithm>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <vector>

#include "crash_windows.h"
#include "banner.h"
#include "desktop.h"
#include "flutter/generated_plugin_registrant.h"
#include "links_windows.h"
#include "mic_chain_windows.h"
#include "overlay.h"
#include "perf_graph.h"
#include "tray.h"
#include "utils.h"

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
// backdrop: Windows 11's own backdrop (1 none, 2 Mica, 3 acrylic). [extend]: the window's frame is stretched over all of
// it, so the parts the app leaves see-through let the backdrop show (Windows 11's own backdrops and Windows 10's blur
// need it; on Windows 11 the accent blur must go without, or DWM draws the frame over the blur).
void SetGlass(HWND window, int accent, DWORD tint, int backdrop, bool extend) {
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
  MARGINS margins = extend ? MARGINS{-1, -1, -1, -1} : MARGINS{0, 0, 0, 0};
  DwmExtendFrameIntoClientArea(window, &margins);
}

int64_t IntArgument(const flutter::EncodableMap& args, const char* name) {
  const auto found = args.find(flutter::EncodableValue(name));
  return found == args.end() ? 0 : found->second.LongValue();
}

bool BoolArgument(const flutter::EncodableMap& args, const char* name) {
  const auto found = args.find(flutter::EncodableValue(name));
  const auto* value = found == args.end() ? nullptr : std::get_if<bool>(&found->second);
  return value && *value;
}

double DoubleArgument(const flutter::EncodableMap& args, const char* name) {
  const auto found = args.find(flutter::EncodableValue(name));
  if (found == args.end()) return 0;
  if (const auto* value = std::get_if<double>(&found->second)) return *value;
  return static_cast<double>(found->second.LongValue());
}

std::wstring WideArgument(const flutter::EncodableMap& args, const char* name) {
  const auto found = args.find(flutter::EncodableValue(name));
  const auto* text = found == args.end() ? nullptr : std::get_if<std::string>(&found->second);
  if (!text || text->empty()) return std::wstring();
  const int length = MultiByteToWideChar(CP_UTF8, 0, text->c_str(), -1, nullptr, 0);
  if (length <= 0) return std::wstring();
  std::wstring wide(length - 1, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, text->c_str(), -1, wide.data(), length);
  return wide;
}

const UINT kTaskbarButtonCreated = RegisterWindowMessageW(L"TaskbarButtonCreated");

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  // Before any voice stream opens, so joining a call doesn't turn other apps' sound down. In the background: it can
  // take seconds, and joining sets it again anyway.
  desktop::DontDuckOtherSoundsSoon();
  desktop::LeaveHiddenPointerOutOfShares();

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
  StartMicChain(flutter_controller_->engine()->messenger());
  links::Start(flutter_controller_->engine()->messenger());
  crash::Start(flutter_controller_->engine()->messenger());
  crash::Watch(GetHandle());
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
        glass_ = {true, static_cast<int>(IntArgument(*args, "accent")), static_cast<DWORD>(IntArgument(*args, "tint")),
                  static_cast<int>(IntArgument(*args, "backdrop")), BoolArgument(*args, "extend")};
        ReapplyGlass();
        // Whether Windows' energy saver is on, which turns its transparency (and so the glass) off.
        SYSTEM_POWER_STATUS power = {};
        result->Success(flutter::EncodableValue(GetSystemPowerStatus(&power) && power.SystemStatusFlag == 1));
      });

  desktop_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "destinova/desktop",
      &flutter::StandardMethodCodec::GetInstance());
  desktop_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        const flutter::EncodableMap none;
        const auto* given = std::get_if<flutter::EncodableMap>(call.arguments());
        const flutter::EncodableMap& args = given ? *given : none;
        const std::string& method = call.method_name();
        if (method == "badge") {
          result->Success(flutter::EncodableValue(desktop::SetBadge(GetHandle(), static_cast<int>(IntArgument(args, "count")))));
        } else if (method == "foregroundOurs") {
          // Whether the window in front is one of the app's own (a file picker or a dialog counts).
          DWORD process = 0;
          HWND front = GetForegroundWindow();
          if (front) GetWindowThreadProcessId(front, &process);
          result->Success(flutter::EncodableValue(front != nullptr && process == GetCurrentProcessId()));
        } else if (method == "gameChatReveal") {
          RevealGameChat();
          result->Success();
        } else if (method == "gameChat") {
          result->Success(flutter::EncodableValue(SetGameChat(BoolArgument(args, "on"),
                                                              static_cast<int>(IntArgument(args, "width")),
                                                              static_cast<int>(IntArgument(args, "height")))));
        } else if (method == "fullScreen") {
          SetFullScreen(BoolArgument(args, "on"));
          result->Success();
        } else if (method == "flash") {
          desktop::Flash(GetHandle());
          result->Success();
        } else if (method == "focused") {
          result->Success(flutter::EncodableValue(desktop::IsFocused(GetHandle())));
        } else if (method == "pushToTalkKey") {
          desktop::SetPushToTalkKey(static_cast<int>(IntArgument(args, "key")), [this](bool down) {
            if (desktop_channel_) {
              desktop_channel_->InvokeMethod("pushToTalk", std::make_unique<flutter::EncodableValue>(down));
            }
          });
          result->Success();
        } else if (method == "toggleKeys") {
          desktop::SetToggleKeys(static_cast<int>(IntArgument(args, "mute")), static_cast<int>(IntArgument(args, "deafen")),
                                 static_cast<int>(IntArgument(args, "chat")),
                                 [this](int which) {
                                   if (desktop_channel_) {
                                     desktop_channel_->InvokeMethod("toggleKey",
                                                                    std::make_unique<flutter::EncodableValue>(which));
                                   }
                                 });
          result->Success();
        } else if (method == "captureKey") {
          // Answered when the next key is pressed.
          std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>> waiting(std::move(result));
          desktop::CaptureKey(IntArgument(args, "combo") != 0, [waiting](int key, int mods, const std::wstring& name) {
            waiting->Success(flutter::EncodableValue(flutter::EncodableMap{
                {flutter::EncodableValue("key"), flutter::EncodableValue(key)},
                {flutter::EncodableValue("mods"), flutter::EncodableValue(mods)},
                {flutter::EncodableValue("name"), flutter::EncodableValue(Utf8FromUtf16(name.c_str()))},
            }));
          });
        } else if (method == "keyName") {
          const std::wstring name = desktop::KeyName(static_cast<int>(IntArgument(args, "key")));
          result->Success(flutter::EncodableValue(Utf8FromUtf16(name.c_str())));
        } else if (method == "micLevel") {
          result->Success(flutter::EncodableValue(desktop::MicLevel(WideArgument(args, "name"))));
        } else if (method == "dontDuck") {
          desktop::DontDuckOtherSounds();
          result->Success();
        } else if (method == "defaultDeviceId") {
          const bool input = IntArgument(args, "input") != 0;
          result->Success(flutter::EncodableValue(Utf8FromUtf16(desktop::DefaultDeviceId(input).c_str())));
        } else if (method == "outputDevice") {
          const desktop::OutputKind kind = desktop::OutputDevice(WideArgument(args, "id"));
          result->Success(flutter::EncodableValue(flutter::EncodableMap{
              {flutter::EncodableValue("formFactor"), flutter::EncodableValue(kind.form_factor)},
              {flutter::EncodableValue("name"), flutter::EncodableValue(Utf8FromUtf16(kind.name.c_str()))},
          }));
        } else if (method == "screenSoundDevice") {
          // Read by our screen-sound capture in flutter_webrtc (native/flutter_webrtc), in this same process.
          const std::wstring id = WideArgument(args, "id");
          SetEnvironmentVariableW(L"DESTINOVA_SCREEN_SOUND_DEVICE", id.empty() ? nullptr : id.c_str());
          result->Success();
        } else if (method == "screenSoundStatus") {
          // Set by our screen-sound capture (native/flutter_webrtc), in this same process.
          wchar_t buffer[2048] = {};
          const DWORD length = GetEnvironmentVariableW(L"DESTINOVA_SCREEN_SOUND_STATUS", buffer, 2048);
          const std::wstring status = (length > 0 && length < 2048) ? std::wstring(buffer, length) : std::wstring();
          result->Success(flutter::EncodableValue(Utf8FromUtf16(status.c_str())));
        } else if (method == "windowsDucking") {
          result->Success(flutter::EncodableValue(desktop::WindowsDucking()));
        } else if (method == "setWindowsDucking") {
          result->Success(flutter::EncodableValue(
              desktop::SetWindowsDucking(static_cast<int>(IntArgument(args, "setting")))));
        } else if (method == "setMicLevel") {
          result->Success(flutter::EncodableValue(
              desktop::SetMicLevel(WideArgument(args, "name"), DoubleArgument(args, "level"))));
        } else if (method == "usage") {
          const desktop::Usage usage = desktop::ReadUsage();
          flutter::EncodableList gpu;
          for (const desktop::GpuEngineUse& engine : usage.gpu) {
            gpu.push_back(flutter::EncodableValue(flutter::EncodableMap{
                {flutter::EncodableValue("adapter"), flutter::EncodableValue(engine.adapter)},
                {flutter::EncodableValue("engine"), flutter::EncodableValue(engine.engine)},
                {flutter::EncodableValue("percent"), flutter::EncodableValue(engine.percent)},
            }));
          }
          result->Success(flutter::EncodableValue(flutter::EncodableMap{
              {flutter::EncodableValue("ready"), flutter::EncodableValue(usage.ready)},
              {flutter::EncodableValue("cpu"), flutter::EncodableValue(usage.cpu_percent)},
              {flutter::EncodableValue("systemCpu"), flutter::EncodableValue(usage.system_cpu_percent)},
              {flutter::EncodableValue("cores"), flutter::EncodableValue(usage.cores)},
              {flutter::EncodableValue("memoryMb"), flutter::EncodableValue(usage.memory_mb)},
              {flutter::EncodableValue("gpuMemoryMb"), flutter::EncodableValue(usage.gpu_memory_mb)},
              {flutter::EncodableValue("gpu"), flutter::EncodableValue(gpu)},
          }));
        } else if (method == "perfGraphOpen") {
          perf_graph::Open([this]() {
            if (desktop_channel_) desktop_channel_->InvokeMethod("perfGraphClosed", nullptr);
          });
          result->Success();
        } else if (method == "perfGraphClose") {
          perf_graph::Close();
          result->Success();
        } else if (method == "perfGraphUpdate") {
          const auto found = args.find(flutter::EncodableValue("readings"));
          const auto* values = found == args.end() ? nullptr : std::get_if<std::vector<double>>(&found->second);
          perf_graph::Update(values ? *values : std::vector<double>(), BoolArgument(args, "hasGpu"),
                             WideArgument(args, "status"), WideArgument(args, "detail"));
          result->Success();
        } else if (method == "overlayUpdate") {
          // The in-game overlay (overlay.cpp, lib/game_overlay.dart).
          overlay::Settings settings;
          settings.on = BoolArgument(args, "on");
          settings.corner = static_cast<int>(IntArgument(args, "corner"));
          settings.size = DoubleArgument(args, "size");
          settings.opacity = DoubleArgument(args, "opacity");
          settings.only_talking = BoolArgument(args, "onlyTalking");
          settings.only_full_screen = BoolArgument(args, "onlyFullScreen");
          std::vector<overlay::Member> members;
          const auto found = args.find(flutter::EncodableValue("members"));
          const auto* list = found == args.end() ? nullptr : std::get_if<flutter::EncodableList>(&found->second);
          for (const auto& item : list ? *list : flutter::EncodableList()) {
            const auto* member = std::get_if<flutter::EncodableMap>(&item);
            if (!member) continue;
            overlay::Member m;
            m.name = WideArgument(*member, "name");
            const auto picture = member->find(flutter::EncodableValue("picture"));
            if (picture != member->end()) {
              if (const auto* key = std::get_if<std::string>(&picture->second)) m.picture = *key;
            }
            m.color = static_cast<uint32_t>(IntArgument(*member, "color"));
            m.speaking = BoolArgument(*member, "speaking");
            m.muted = BoolArgument(*member, "muted");
            m.deafened = BoolArgument(*member, "deafened");
            m.you = BoolArgument(*member, "you");
            members.push_back(std::move(m));
          }
          overlay::Update(settings, WideArgument(args, "title"), members);
          result->Success();
        } else if (method == "bannerShow") {
          // A notification in the app's own style (banner.cpp, lib/ui/banner.dart).
          banner::Content content;
          content.title = WideArgument(args, "title");
          content.subtitle = WideArgument(args, "subtitle");
          content.text = WideArgument(args, "text");
          const auto text_of = [&args](const char* name) {
            const auto found = args.find(flutter::EncodableValue(name));
            const auto* text = found == args.end() ? nullptr : std::get_if<std::string>(&found->second);
            return text ? *text : std::string();
          };
          content.target = text_of("target");
          content.about = text_of("about");
          const auto pixels = args.find(flutter::EncodableValue("pixels"));
          if (pixels != args.end()) {
            if (const auto* bytes = std::get_if<std::vector<uint8_t>>(&pixels->second)) content.picture = *bytes;
          }
          content.picture_width = static_cast<int>(IntArgument(args, "width"));
          content.picture_height = static_cast<int>(IntArgument(args, "height"));
          content.color = static_cast<uint32_t>(IntArgument(args, "color"));
          banner::Show(content, [this](const std::string& target) {
            if (desktop_channel_) {
              desktop_channel_->InvokeMethod("bannerClicked", std::make_unique<flutter::EncodableValue>(target));
            }
          });
          result->Success();
        } else if (method == "bannerHide") {
          const auto about = args.find(flutter::EncodableValue("about"));
          const auto* text = about == args.end() ? nullptr : std::get_if<std::string>(&about->second);
          if (text) banner::Hide(*text);
          result->Success();
        } else if (method == "overlayPicture") {
          const auto key = args.find(flutter::EncodableValue("key"));
          const auto* key_text = key == args.end() ? nullptr : std::get_if<std::string>(&key->second);
          const auto pixels = args.find(flutter::EncodableValue("pixels"));
          const auto* bytes = pixels == args.end() ? nullptr : std::get_if<std::vector<uint8_t>>(&pixels->second);
          if (key_text && bytes) {
            overlay::SetPicture(*key_text, static_cast<int>(IntArgument(args, "width")),
                                static_cast<int>(IntArgument(args, "height")), *bytes);
          }
          result->Success();
        } else if (method == "tray") {
          std::function<void()> check_update;
          if (BoolArgument(args, "checkUpdates")) {
            check_update = [this]() {
              if (desktop_channel_) desktop_channel_->InvokeMethod("trayCheckUpdates", nullptr);
            };
          }
          tray::Set(
              GetHandle(), BoolArgument(args, "on"), WideArgument(args, "tooltip"),
              [this]() {
                if (desktop_channel_) desktop_channel_->InvokeMethod("trayQuit", nullptr);
              },
              std::move(check_update));
          result->Success();
        } else if (method == "hideToTray") {
          tray::HideWindow(GetHandle());
          result->Success();
        } else if (method == "videoFrame") {
          // A video's first frame (lib/video_poster_io.dart), for one sent to an encrypted chat: its pixels, or null.
          int width = 0, height = 0;
          std::vector<uint8_t> pixels;
          if (desktop::VideoFrame(WideArgument(args, "path"), static_cast<int>(IntArgument(args, "size")), &width,
                                  &height, &pixels)) {
            result->Success(flutter::EncodableValue(flutter::EncodableMap{
                {flutter::EncodableValue("width"), flutter::EncodableValue(width)},
                {flutter::EncodableValue("height"), flutter::EncodableValue(height)},
                {flutter::EncodableValue("pixels"), flutter::EncodableValue(std::move(pixels))},
            }));
          } else {
            result->Success();
          }
        } else if (method == "runningApps") {
          flutter::EncodableList apps;
          for (const desktop::RunningApp& app : desktop::RunningApps()) {
            apps.push_back(flutter::EncodableValue(flutter::EncodableMap{
                {flutter::EncodableValue("path"), flutter::EncodableValue(Utf8FromUtf16(app.path.c_str()))},
                {flutter::EncodableValue("title"), flutter::EncodableValue(Utf8FromUtf16(app.title.c_str()))},
                {flutter::EncodableValue("foreground"), flutter::EncodableValue(app.foreground)},
                {flutter::EncodableValue("fullscreen"), flutter::EncodableValue(app.fullscreen)},
                {flutter::EncodableValue("name"), flutter::EncodableValue(Utf8FromUtf16(app.name.c_str()))},
                {flutter::EncodableValue("game"), flutter::EncodableValue(app.game)},
            }));
          }
          result->Success(flutter::EncodableValue(apps));
        } else if (method == "installedFonts") {
          flutter::EncodableList fonts;
          for (const std::wstring& font : desktop::InstalledFonts()) {
            fonts.push_back(flutter::EncodableValue(Utf8FromUtf16(font.c_str())));
          }
          result->Success(flutter::EncodableValue(fonts));
        } else if (method == "appIcon") {
          int width = 0, height = 0;
          std::vector<uint8_t> pixels;
          if (desktop::AppIcon(WideArgument(args, "path"), static_cast<int>(IntArgument(args, "size")), &width, &height,
                               &pixels)) {
            result->Success(flutter::EncodableValue(flutter::EncodableMap{
                {flutter::EncodableValue("width"), flutter::EncodableValue(width)},
                {flutter::EncodableValue("height"), flutter::EncodableValue(height)},
                {flutter::EncodableValue("pixels"), flutter::EncodableValue(std::move(pixels))},
            }));
          } else {
            result->Success();
          }
        } else if (method == "windowSize") {
          // The size in pixels of a window that can be shared (its source id is its handle), so the Go live dialog
          // offers no quality bigger than it. Only reads; nothing about any window changes.
          HWND window = reinterpret_cast<HWND>(static_cast<intptr_t>(IntArgument(args, "id")));
          RECT bounds{};
          if (window && IsWindow(window) &&
              SUCCEEDED(DwmGetWindowAttribute(window, DWMWA_EXTENDED_FRAME_BOUNDS, &bounds, sizeof(bounds))) &&
              bounds.right > bounds.left && bounds.bottom > bounds.top) {
            result->Success(flutter::EncodableValue(flutter::EncodableList{
                flutter::EncodableValue(static_cast<int>(bounds.right - bounds.left)),
                flutter::EncodableValue(static_cast<int>(bounds.bottom - bounds.top)),
            }));
          } else {
            result->Success();
          }
        } else if (method == "machine") {
          flutter::EncodableList cards;
          for (const std::string& card : desktop::GraphicsCards()) cards.push_back(flutter::EncodableValue(card));
          result->Success(flutter::EncodableValue(flutter::EncodableMap{
              {flutter::EncodableValue("processor"), flutter::EncodableValue(desktop::ProcessorName())},
              {flutter::EncodableValue("graphicsCards"), flutter::EncodableValue(cards)},
          }));
        } else {
          result->NotImplemented();
        }
      });

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
    // The glass may have been set before the window was first shown, which Windows can drop on the first start.
    ReapplyGlass();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::ReapplyGlass() {
  if (glass_.set && GetHandle()) SetGlass(GetHandle(), glass_.accent, glass_.tint, glass_.backdrop, glass_.extend);
}

void FlutterWindow::SetFullScreen(bool on) {
  HWND window = GetHandle();
  if (!window || on == full_screen_) return;
  if (on) {
    style_before_full_screen_ = GetWindowLongPtr(window, GWL_STYLE);
    placement_before_full_screen_.length = sizeof(WINDOWPLACEMENT);
    if (!GetWindowPlacement(window, &placement_before_full_screen_)) return;
    MONITORINFO monitor = {sizeof(MONITORINFO)};
    if (!GetMonitorInfo(MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST), &monitor)) return;
    full_screen_ = true;
    crash::SetFullScreen(true);
    // Without a caption and sizing frame, so Windows takes it as a full screen window and keeps the taskbar under it.
    SetWindowLongPtr(window, GWL_STYLE, style_before_full_screen_ & ~(WS_CAPTION | WS_THICKFRAME));
    const RECT& r = monitor.rcMonitor;
    SetWindowPos(window, HWND_TOP, r.left, r.top, r.right - r.left, r.bottom - r.top,
                 SWP_NOOWNERZORDER | SWP_FRAMECHANGED);
  } else {
    full_screen_ = false;
    crash::SetFullScreen(false);
    SetWindowLongPtr(window, GWL_STYLE, style_before_full_screen_);
    SetWindowPlacement(window, &placement_before_full_screen_);
    SetWindowPos(window, nullptr, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOOWNERZORDER | SWP_FRAMECHANGED);
    desktop::PlacementChanged(window);
  }
  ReapplyGlass();
}

namespace {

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

// Brings [window] in front of the game with the keyboard. Windows only lets the app in front (or the one that had
// the last input) do that, and the shortcut's key went to the game: joining the game's input for a moment lets it.
void TakeForeground(HWND window) {
  HWND front = GetForegroundWindow();
  const DWORD own = GetCurrentThreadId();
  const DWORD theirs = front ? GetWindowThreadProcessId(front, nullptr) : 0;
  const bool joined = theirs && theirs != own && AttachThreadInput(theirs, own, TRUE);
  BringWindowToTop(window);
  SetForegroundWindow(window);
  if (joined) AttachThreadInput(theirs, own, FALSE);
  if (GetForegroundWindow() != window) {
    // Still refused: a tap of Alt counts as input of ours.
    INPUT alt[2] = {};
    alt[0].type = alt[1].type = INPUT_KEYBOARD;
    alt[0].ki.wVk = alt[1].ki.wVk = VK_MENU;
    alt[1].ki.dwFlags = KEYEVENTF_KEYUP;
    SendInput(2, alt, sizeof(INPUT));
    SetForegroundWindow(window);
  }
}

}  // namespace

bool FlutterWindow::SetGameChat(bool on, int width, int height) {
  HWND window = GetHandle();
  if (!window || full_screen_) return false;
  if (on) {
    if (game_chat_) {
      TakeForeground(window);
      return true;
    }
    HWND game = GetForegroundWindow();
    placement_before_game_chat_.length = sizeof(WINDOWPLACEMENT);
    if (!GetWindowPlacement(window, &placement_before_game_chat_)) return false;
    MONITORINFO monitor = {sizeof(MONITORINFO)};
    HMONITOR on_monitor = MonitorFromWindow(game ? game : window, MONITOR_DEFAULTTONEAREST);
    if (!GetMonitorInfo(on_monitor, &monitor)) return false;
    visible_before_game_chat_ = IsWindowVisible(window) != FALSE;
    game_window_ = game == window ? nullptr : game;
    game_chat_ = true;  // from here, its size and place aren't remembered for the next launch
    // Invisible (cloaked: Windows still treats it as shown, so Flutter draws) until the box has been drawn at its
    // size: the app's last picture was the whole app (RevealGameChat).
    BOOL cloak = TRUE;
    DwmSetWindowAttribute(window, 13 /* DWMWA_CLOAK */, &cloak, sizeof(cloak));
    const UINT dpi = MonitorDpi(on_monitor);
    const RECT& r = monitor.rcMonitor;
    const int margin = MulDiv(24, dpi, 96);
    const int w = (std::min)(MulDiv(width, dpi, 96), static_cast<int>(r.right - r.left) - 2 * margin);
    const int h = (std::min)(MulDiv(height, dpi, 96), static_cast<int>(r.bottom - r.top) - 2 * margin);
    int x = r.right - margin - w, y = r.top + (r.bottom - r.top - h) / 2;
    if (game_chat_moved_) {
      x = r.left + game_chat_offset_.x;
      y = r.top + game_chat_offset_.y;
    }
    x = (std::max)(static_cast<int>(r.left), (std::min)(x, static_cast<int>(r.right) - w));
    y = (std::max)(static_cast<int>(r.top), (std::min)(y, static_cast<int>(r.bottom) - h));
    // Minimized, maximized or in the tray: it comes back straight at the box's size and place (restoring it first
    // showed the whole app for a moment), through its placement, which also tells Flutter it's shown again (it draws
    // nothing until then). Placements are in workspace coordinates: the primary screen's work area's top left is 0, 0.
    if (IsIconic(window) || IsZoomed(window) || !IsWindowVisible(window)) {
      MONITORINFO primary = {sizeof(MONITORINFO)};
      GetMonitorInfo(MonitorFromPoint(POINT{0, 0}, MONITOR_DEFAULTTOPRIMARY), &primary);
      const int dx = primary.rcWork.left - primary.rcMonitor.left, dy = primary.rcWork.top - primary.rcMonitor.top;
      WINDOWPLACEMENT to = placement_before_game_chat_;
      to.flags = 0;
      to.showCmd = SW_SHOWNOACTIVATE;
      to.rcNormalPosition = RECT{x - dx, y - dy, x - dx + w, y - dy + h};
      SetWindowPlacement(window, &to);
    } else {
      SetWindowPos(window, nullptr, x, y, w, h, SWP_NOZORDER | SWP_NOACTIVATE);
    }
    SetWindowPos(window, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_SHOWWINDOW);
    GetWindowRect(window, &game_chat_opened_);
    ReapplyGlass();
    if (flutter_controller_) flutter_controller_->ForceRedraw();
    return true;
  }
  if (!game_chat_) return false;
  BOOL uncloak = FALSE;
  DwmSetWindowAttribute(window, 13 /* DWMWA_CLOAK */, &uncloak, sizeof(uncloak));
  // Where it was dragged to, for next time (only once it's been moved: until then it opens on the right of any screen).
  RECT box;
  MONITORINFO monitor = {sizeof(MONITORINFO)};
  if (GetWindowRect(window, &box) && !EqualRect(&box, &game_chat_opened_) &&
      GetMonitorInfo(MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST), &monitor)) {
    game_chat_moved_ = true;
    game_chat_offset_ = {box.left - monitor.rcMonitor.left, box.top - monitor.rcMonitor.top};
  }
  SetWindowPos(window, HWND_NOTOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
  WINDOWPLACEMENT back = placement_before_game_chat_;
  if (!visible_before_game_chat_) {
    back.showCmd = SW_HIDE;
  } else if (back.showCmd == SW_SHOWMINIMIZED) {
    back.showCmd = SW_SHOWMINNOACTIVE;
  } else if (back.showCmd != SW_SHOWMAXIMIZED) {
    back.showCmd = SW_SHOWNOACTIVATE;
  }
  game_chat_ = false;
  SetWindowPlacement(window, &back);
  if (!visible_before_game_chat_) tray::HideWindow(window);  // back in the tray
  // The game gets the keyboard back (the app is in front now, so Windows lets it).
  if (game_window_ && IsWindow(game_window_)) SetForegroundWindow(game_window_);
  game_window_ = nullptr;
  ReapplyGlass();
  return true;
}

void FlutterWindow::RevealGameChat() {
  HWND window = GetHandle();
  if (!window || !game_chat_) return;
  BOOL uncloak = FALSE;
  DwmSetWindowAttribute(window, 13 /* DWMWA_CLOAK */, &uncloak, sizeof(uncloak));
  TakeForeground(window);
}

void FlutterWindow::OnDestroy() {
  perf_graph::Close();
  overlay::Close();
  banner::Close();
  tray::Remove();
  desktop::SavePlacementNow();
  desktop::Stop();
  links::Stop();
  crash::Stop();
  desktop_channel_ = nullptr;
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
  // Full screen: the whole window is the app's (window_manager would otherwise keep its hidden title bar's borders).
  if (full_screen_ && message == WM_NCCALCSIZE && wparam) return 0;

  // Remembered for the next launch (before the plugins, which may keep some of these messages to themselves); not
  // the full screen size or the in-game chat's.
  if (!full_screen_ && !game_chat_ &&
      (message == WM_WINDOWPOSCHANGED || message == WM_SIZE || message == WM_EXITSIZEMOVE)) {
    desktop::PlacementChanged(hwnd);
  }

  // The tray icon's clicks and menu (tray.h).
  if (message == WM_SHOWWINDOW && wparam) tray::WindowShown();
  if (tray::Handle(hwnd, message, wparam, lparam)) return 0;

  // An invite or friend link, or "come forward", from another copy of the app (see links_windows.h).
  if (message == WM_COPYDATA) {
    LRESULT answer = FALSE;
    if (links::Received(hwnd, lparam, &answer)) return answer;
  }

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
  // The taskbar button was made again (or the window came to the front): the badge goes back on it.
  if (message == kTaskbarButtonCreated || (message == WM_ACTIVATE && LOWORD(wparam) != WA_INACTIVE)) {
    desktop::TaskbarButtonCreated(hwnd);
  }
  // Windows can drop the see-through glass (the window shown or brought to the front, Windows' look or transparency
  // setting changed, the desktop redrawn after sleep or a display change): it goes back on each time.
  if (message == WM_ACTIVATE || message == WM_DWMCOMPOSITIONCHANGED || message == WM_THEMECHANGED ||
      message == WM_SETTINGCHANGE || message == WM_DISPLAYCHANGE || (message == WM_SHOWWINDOW && wparam)) {
    ReapplyGlass();
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
