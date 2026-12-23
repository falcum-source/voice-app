#include "flutter_window.h"

#include <commctrl.h>
#include <dwmapi.h>
#include <shellapi.h>
#include <wtsapi32.h>
#include <flutter/standard_method_codec.h>

#include <algorithm>
#include <cstdlib>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <vector>

#include "admin.h"
#include "crash_windows.h"
#include "banner.h"
#include "chat_window.h"
#include "desktop.h"
#include "flutter/generated_plugin_registrant.h"
#include "glass_pane.h"
#include "links_windows.h"
#include "mic_chain_windows.h"
#include "mirror_recorder.h"
#include "overlay.h"
#include "capture_guard.h"
#include "perf_graph.h"
#include "quiet.h"
#include "tray.h"
#include "utils.h"
#include "voice_plugins.h"
#include "worker.h"

namespace phone_video {
int64_t Open(FlutterDesktopPluginRegistrarRef plugin, bool hardware);
void Close();
bool Push(const std::vector<uint8_t>& data);
int64_t Stats();
}

namespace {
mirror::Recorder clips;
bool buffering = false;

// Windows' own, undocumented way to put a blur behind a window (user32's SetWindowCompositionAttribute).
struct AccentPolicy {
  int state;
  int flags;
  DWORD gradient_color;  // 0xAABBGGRR: the tint over the blur
  int animation_id;
};
struct WindowCompositionAttribData {
  int attribute;  // 15: active appearance, 19: accent policy
  PVOID data;
  SIZE_T size;
};
using SetWindowCompositionAttributeFn = BOOL(WINAPI*)(HWND, WindowCompositionAttribData*);

#ifndef DWMWA_SYSTEMBACKDROP_TYPE
#define DWMWA_SYSTEMBACKDROP_TYPE 38
#endif

constexpr UINT kRestoreGlass = WM_APP + 0x55;
constexpr UINT_PTR kGlassTimer = 0x44474C;

glass::Result SetGlass(HWND window, glass::Style style, bool reset) {
  static const auto set_composition = reinterpret_cast<SetWindowCompositionAttributeFn>(
      GetProcAddress(GetModuleHandle(L"user32.dll"), "SetWindowCompositionAttribute"));
  // window_manager consumes WM_NCACTIVATE for a hidden title bar. Ask Windows to keep
  // *drawing* the active backdrop even when activation was missed or another app has focus.
  // WCA_FORCE_ACTIVEWINDOW_APPEARANCE affects appearance only. Never take the keyboard.
  auto active_appearance = [window](BOOL on) {
    WindowCompositionAttribData data = {15, &on, sizeof(on)};
    return set_composition && set_composition(window, &data);
  };
  const bool foreground = GetForegroundWindow() == window;
  const bool system_backdrop = style == glass::Style::Acrylic || style == glass::Style::Wallpaper;
  if (system_backdrop && foreground) {
    // Sync the actual activation without repainting the system caption, including on
    // versions which ignore WCA_FORCE_ACTIVEWINDOW_APPEARANCE.
    DefWindowProcW(window, WM_NCACTIVATE, TRUE, -1);
  }
  const bool pinned = active_appearance(system_backdrop ? TRUE : FALSE);
  auto accent = [window](int state, DWORD tint) {
    if (!set_composition) return false;
    AccentPolicy policy = {state, state ? 2 : 0, tint, 0};
    WindowCompositionAttribData data = {19, &policy, sizeof(policy)};
    return set_composition(window, &data) != FALSE;
  };
  auto backdrop = [window](int type) {
    if (SUCCEEDED(DwmSetWindowAttribute(window, DWMWA_SYSTEMBACKDROP_TYPE, &type, sizeof(type)))) {
      // Some builds only support setting this attribute, so only reject an explicit mismatch.
      int actual = 0;
      return FAILED(DwmGetWindowAttribute(window, DWMWA_SYSTEMBACKDROP_TYPE, &actual, sizeof(actual))) ||
             actual == type;
    }
    // Windows 11 21H2 has Mica only. Disabling Mica is never a successful acrylic request.
    if (type == 3) return false;
    BOOL mica = type == 2;
    return SUCCEEDED(DwmSetWindowAttribute(window, 1029, &mica, sizeof(mica)));
  };
  auto extend = [window](bool on) {
    MARGINS margins = on ? MARGINS{-1, -1, -1, -1} : MARGINS{0, 0, 0, 0};
    return SUCCEEDED(DwmExtendFrameIntoClientArea(window, &margins));
  };
  const auto applied = glass::Apply(style, foreground || pinned, reset, accent, backdrop, extend);
  if (system_backdrop && pinned && applied != glass::Result::Applied) active_appearance(FALSE);
  return applied;
}

// Report policy changes even when Windows accepted the API call but drew an opaque background.
std::string GlassStatus(glass::Result result) {
  HIGHCONTRASTW contrast = {sizeof(HIGHCONTRASTW)};
  if (SystemParametersInfoW(SPI_GETHIGHCONTRAST, sizeof(contrast), &contrast, 0) &&
      (contrast.dwFlags & HCF_HIGHCONTRASTON)) return "contrast";
  SYSTEM_POWER_STATUS power = {};
  if (GetSystemPowerStatus(&power) && power.SystemStatusFlag == 1) return "saver";
  DWORD enabled = 0, size = sizeof(enabled);
  if (RegGetValueW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
                   L"EnableTransparency", RRF_RT_REG_DWORD, nullptr, &enabled, &size) == ERROR_SUCCESS && !enabled) {
    return "disabled";
  }
  if (result == glass::Result::Failed) return "failed";
  if (result == glass::Result::UsingClear) return "fallback";
  if (GetSystemMetrics(SM_REMOTESESSION)) return "remote";
  return "ok";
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

// Goes through the sound devices' sessions, which can take long to open (Bluetooth headsets especially). What it keeps
// of them (desktop::DontDuckOtherSounds) stays on this thread.
worker::Thread& SoundThread() {
  static worker::Thread* const thread = new worker::Thread(L"sound devices", COINIT_MULTITHREADED);
  return *thread;
}

// The apps that are open, their icons, the song Spotify plays and the fonts. Finding them reads other programs' files
// and can wait for another program's window. Only here: what games.cpp keeps between looks isn't shared between threads.
worker::Thread& AppsThread() {
  static worker::Thread* const thread = new worker::Thread(L"open apps", COINIT_APARTMENTTHREADED);
  return *thread;
}

// A picture's size and pixels (blue, green, red, alpha), without copying them: they can be megabytes.
flutter::EncodableValue PixelsAnswer(int width, int height, std::vector<uint8_t> pixels) {
  flutter::EncodableMap picture{
      {flutter::EncodableValue("width"), flutter::EncodableValue(width)},
      {flutter::EncodableValue("height"), flutter::EncodableValue(height)},
  };
  picture[flutter::EncodableValue("pixels")] = std::move(pixels);
  flutter::EncodableValue answer;
  answer = std::move(picture);
  return answer;
}

flutter::EncodableValue UsageDetailAnswer(const desktop::UsageDetail& detail) {
  flutter::EncodableList threads;
  for (const desktop::ThreadUse& thread : detail.threads) {
    threads.push_back(flutter::EncodableValue(flutter::EncodableMap{
        {flutter::EncodableValue("name"), flutter::EncodableValue(thread.name)},
        {flutter::EncodableValue("percent"), flutter::EncodableValue(thread.percent)},
    }));
  }
  return flutter::EncodableValue(flutter::EncodableMap{
      {flutter::EncodableValue("threads"), flutter::EncodableValue(threads)},
      {flutter::EncodableValue("threadCount"), flutter::EncodableValue(detail.thread_count)},
      {flutter::EncodableValue("workingSetMb"), flutter::EncodableValue(detail.working_set_mb)},
      {flutter::EncodableValue("privateMb"), flutter::EncodableValue(detail.private_mb)},
      {flutter::EncodableValue("heapsMb"), flutter::EncodableValue(detail.heaps_mb)},
      {flutter::EncodableValue("heapsUsedMb"), flutter::EncodableValue(detail.heaps_used_mb)},
      {flutter::EncodableValue("bigBlocksMb"), flutter::EncodableValue(detail.big_blocks_mb)},
      {flutter::EncodableValue("bigBlocks"), flutter::EncodableValue(detail.big_blocks)},
      {flutter::EncodableValue("bigBlocksDetail"), flutter::EncodableValue(detail.big_blocks_detail)},
      {flutter::EncodableValue("imageMb"), flutter::EncodableValue(detail.image_mb)},
      {flutter::EncodableValue("mappedMb"), flutter::EncodableValue(detail.mapped_mb)},
  });
}

const UINT kTaskbarButtonCreated = RegisterWindowMessageW(L"TaskbarButtonCreated");

// The files in a WM_DROPFILES drop, as UTF-8 paths (no length limit). The drop is let go of here.
flutter::EncodableList DroppedPaths(HDROP drop) {
  flutter::EncodableList paths;
  const UINT count = DragQueryFileW(drop, 0xFFFFFFFF, nullptr, 0);
  for (UINT i = 0; i < count; ++i) {
    const UINT length = DragQueryFileW(drop, i, nullptr, 0);
    if (length == 0) continue;
    std::wstring wide(length + 1, L'\0');
    DragQueryFileW(drop, i, wide.data(), length + 1);
    wide.resize(length);
    const int size = WideCharToMultiByte(CP_UTF8, 0, wide.c_str(), static_cast<int>(wide.size()), nullptr, 0, nullptr, nullptr);
    if (size <= 0) continue;
    std::string path(size, '\0');
    WideCharToMultiByte(CP_UTF8, 0, wide.c_str(), static_cast<int>(wide.size()), path.data(), size, nullptr, nullptr);
    paths.push_back(flutter::EncodableValue(path));
  }
  DragFinish(drop);
  return paths;
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {
  // Quitting may only end the message loop, without OnDestroy.
  worker::Stop();
}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  // Before any voice stream opens, so joining a call doesn't turn other apps' sound down. In the background: it can
  // take seconds, and joining sets it again anyway.
  desktop::DontDuckOtherSoundsSoon();
  desktop::LeaveHiddenPointerOutOfShares();
  // Run as administrator: a second copy's link or "come forward", and Explorer's messages, still get through.
  admin::LetNormalAppsReach(GetHandle());
  // Maximised, the window fills the whole screen (no gap at the edges), and Windows would take it for a full screen
  // window (a game, a video) and not bring up a taskbar that hides itself. This tells it the window isn't one. Taken
  // off in our own full screen (SetFullScreen), where the taskbar should stay away.
  SetPropW(GetHandle(), L"NonRudeHWND", reinterpret_cast<HANDLE>(TRUE));

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  // The voice plugins start later, when the app first needs voice (voice_plugins.h).
  voice_plugins::RegisterOthers(flutter_controller_->engine());
  StartMicChain(flutter_controller_->engine()->messenger());
  links::Start(flutter_controller_->engine()->messenger());
  crash::Start(flutter_controller_->engine()->messenger());
  crash::Watch(GetHandle());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());
  SetWindowSubclass(flutter_controller_->view()->GetNativeWindow(), ViewTouched, 2, reinterpret_cast<DWORD_PTR>(this));

  glass_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "destinova/glass",
      &flutter::StandardMethodCodec::GetInstance());
  glass_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        const auto* style = std::get_if<std::string>(call.arguments());
        const bool restore = call.method_name() == "restore";
        if ((!restore && call.method_name() != "set") || !style) {
          result->NotImplemented();
          return;
        }
        const auto previous = glass_;
        if (*style == "acrylic") glass_ = glass::Style::Acrylic;
        else if (*style == "wallpaper") glass_ = glass::Style::Wallpaper;
        else if (*style == "clear") glass_ = glass::Style::Clear;
        else if (*style == "blur") glass_ = glass::Style::Blur;
        else if (*style == "plain") glass_ = glass::Style::Plain;
        else if (style->rfind("custom:", 0) == 0) {  // with its blur, 0 to 100
          glass_ = glass::Style::Custom;
          custom_blur_ = std::atoi(style->c_str() + 7) / 100.;
        }
        else glass_ = glass::Style::Off;
        // Choosing it again or "Refresh glass" makes the custom blur anew.
        if (!restore) glass_pane::Close();
        // The launcher's delayed restores should not flash a working backdrop off and on.
        ReapplyGlass(!restore || previous != glass_);
        result->Success(flutter::EncodableValue(glass_status_));
      });
  WTSRegisterSessionNotification(GetHandle(), NOTIFY_FOR_THIS_SESSION);
  // GUID_POWER_SAVING_STATUS and its Windows 11 24H2 replacement GUID_ENERGY_SAVER_STATUS.
  // Some SDKs don't declare both. A system that only knows one ignores the other.
  constexpr GUID saver = {0xe00958c0, 0xc213, 0x4ace, {0xac, 0x77, 0xfe, 0xcc, 0xed, 0x2e, 0xee, 0xa5}};
  constexpr GUID energy = {0x550e8400, 0xe29b, 0x41d4, {0xa7, 0x16, 0x44, 0x66, 0x55, 0x44, 0x00, 0x00}};
  saver_notification_ = RegisterPowerSettingNotification(GetHandle(), &saver, DEVICE_NOTIFY_WINDOW_HANDLE);
  energy_notification_ = RegisterPowerSettingNotification(GetHandle(), &energy, DEVICE_NOTIFY_WINDOW_HANDLE);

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
        if (method == "openMainWindow") {
          if (launching_) {
            RECT bounds;
            bool maximized = false;
            if (!desktop::SavedPlacement(&bounds, &maximized)) bounds = desktop::DefaultPlacement();
            HWND window = GetHandle();
            SetWindowPos(window, nullptr, bounds.left, bounds.top, bounds.right - bounds.left,
                         bounds.bottom - bounds.top, SWP_NOZORDER | SWP_NOACTIVATE);
            if (maximized) ShowWindow(window, SW_SHOWMAXIMIZED);
            launching_ = false;
            ReapplyGlass();
          }
          result->Success();
        } else if (method == "mirrorControls") {
          const auto action = WideArgument(args, "action");
          if (action == L"open" || action == L"close") {
            clips.Reset();
            buffering = action == L"open";
          }
          result->Success(flutter::EncodableValue(clips.Command(action == L"record" ? 'r' :
                                                               action == L"save" ? 's' : 0)));
        } else if (method == "mirrorAudio" || method == "mirrorJpeg") {
          const auto item = args.find(flutter::EncodableValue("bytes"));
          const auto* bytes = item == args.end() ? nullptr : std::get_if<mirror::Bytes>(&item->second);
          if (buffering && bytes) {
            clips.Feed(std::make_shared<mirror::Bytes>(*bytes), method == "mirrorJpeg" ? "MJPG" : "",
                       static_cast<int>(IntArgument(args, "width")), static_cast<int>(IntArgument(args, "height")),
                       static_cast<int>(IntArgument(args, "rate")), static_cast<int>(IntArgument(args, "channels")));
          }
          result->Success();
        } else if (method == "phoneVideoOpen") {
          auto plugin = flutter_controller_->engine()->GetRegistrarForPlugin("DestinovaPhoneVideo");
          result->Success(flutter::EncodableValue(phone_video::Open(plugin, BoolArgument(args, "hardware"))));
        } else if (method == "phoneVideoClose") {
          phone_video::Close();
          result->Success();
        } else if (method == "phoneVideoFrame") {
          auto bytes = std::get_if<std::vector<uint8_t>>(call.arguments());
          if (buffering && bytes) {
            auto dimensions = phone_video::Stats();
            clips.Feed(std::make_shared<mirror::Bytes>(*bytes), "H264",
                       static_cast<int>((dimensions >> 16) & 65535), static_cast<int>(dimensions & 65535));
          }
          result->Success(flutter::EncodableValue(bytes && phone_video::Push(*bytes)));
        } else if (method == "phoneVideoStats") {
          result->Success(flutter::EncodableValue(phone_video::Stats()));
        } else if (method == "badge") {
          result->Success(flutter::EncodableValue(desktop::SetBadge(GetHandle(), static_cast<int>(IntArgument(args, "count")),
                                                                      BoolArgument(args, "inCall"))));
        } else if (method == "foregroundOurs") {
          // Whether the window in front is one of the app's own (a file picker or a dialog counts).
          DWORD process = 0;
          HWND front = GetForegroundWindow();
          if (front) GetWindowThreadProcessId(front, &process);
          result->Success(flutter::EncodableValue(front != nullptr && process == GetCurrentProcessId()));
        } else if (method == "gameChatReveal") {
          chat_window::Reveal();
          result->Success();
        } else if (method == "gameChatHandBack") {
          chat_window::HandBack();
          result->Success();
        } else if (method == "gameChatDrag") {
          chat_window::Drag();
          result->Success();
        } else if (method == "gameChat") {
          // The in-game chat's own window (chat_window.h): its view's id, or -1.
          int64_t view = -1;
          chat_window::SetOnCloseAsked([this]() {
            if (desktop_channel_) desktop_channel_->InvokeMethod("gameChatCloseAsked", nullptr);
          });
          if (BoolArgument(args, "on")) {
            view = chat_window::Open(IntArgument(args, "engine"), static_cast<int>(IntArgument(args, "width")),
                                     static_cast<int>(IntArgument(args, "height")));
          } else {
            chat_window::Close();
          }
          result->Success(flutter::EncodableValue(view));
        } else if (method == "fullScreen") {
          SetFullScreen(BoolArgument(args, "on"));
          result->Success();
        } else if (method == "comeForward") {
          // Files were just dropped from Explorer: the window comes in front, so Enter sends them here.
          if (GetForegroundWindow() != GetHandle()) desktop::TakeForeground(GetHandle());
          result->Success();
        } else if (method == "flash") {
          desktop::Flash(GetHandle());
          result->Success();
        } else if (method == "focused") {
          result->Success(flutter::EncodableValue(desktop::IsFocused(GetHandle())));
        } else if (method == "pushToTalkKey") {
          const bool held = BoolArgument(args, "held");
          desktop::SetPushToTalkKey(static_cast<int>(IntArgument(args, "key")), held, [this](bool down) {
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
          // The app opens the call's sound once this is answered, so only when it's done.
          SoundThread().Ask(std::move(result), [] {
            desktop::DontDuckOtherSounds();
            return flutter::EncodableValue();
          });
        } else if (method == "defaultDeviceId") {
          const bool input = IntArgument(args, "input") != 0;
          result->Success(flutter::EncodableValue(Utf8FromUtf16(desktop::DefaultDeviceId(input).c_str())));
        } else if (method == "outputDevice") {
          const desktop::OutputKind kind = desktop::OutputDevice(WideArgument(args, "id"));
          result->Success(flutter::EncodableValue(flutter::EncodableMap{
              {flutter::EncodableValue("formFactor"), flutter::EncodableValue(kind.form_factor)},
              {flutter::EncodableValue("name"), flutter::EncodableValue(Utf8FromUtf16(kind.name.c_str()))},
          }));
        } else if (method == "screenSharpen") {
          // The desktop capturer in libwebrtc reads this before handing off each frame.
          const wchar_t* strength = BoolArgument(args, "gentle") ? L"2" : L"1";
          SetEnvironmentVariableW(L"DESTINOVA_SCREEN_SHARPEN", BoolArgument(args, "on") ? strength : nullptr);
          result->Success();
        } else if (method == "screenUpscale") {
          SetEnvironmentVariableW(L"DESTINOVA_SCREEN_UPSCALE", BoolArgument(args, "on") ? L"1" : nullptr);
          result->Success();
        } else if (method == "screenSoundDevice") {
          // Read by our screen-sound capture in flutter_webrtc (native/flutter_webrtc), in this same process.
          const std::wstring id = WideArgument(args, "id");
          SetEnvironmentVariableW(L"DESTINOVA_SCREEN_SOUND_DEVICE", id.empty() ? nullptr : id.c_str());
          result->Success();
        } else if (method == "fullSpeed") {
          desktop::FullSpeed(BoolArgument(args, "on"));
          result->Success();
        } else if (method == "screenCaptureStatus") {
          // Set by our screen capturer (native/libwebrtc), in this same process.
          wchar_t buffer[512] = {};
          const DWORD length = GetEnvironmentVariableW(L"DESTINOVA_SCREEN_CAPTURE_STATUS", buffer, 512);
          const std::wstring status = (length > 0 && length < 512) ? std::wstring(buffer, length) : std::wstring();
          result->Success(flutter::EncodableValue(Utf8FromUtf16(status.c_str())));
        } else if (method == "screenSoundStatus") {
          // Set by our screen-sound capture (native/flutter_webrtc), in this same process.
          wchar_t buffer[2048] = {};
          const DWORD length = GetEnvironmentVariableW(L"DESTINOVA_SCREEN_SOUND_STATUS", buffer, 2048);
          const std::wstring status = (length > 0 && length < 2048) ? std::wstring(buffer, length) : std::wstring();
          result->Success(flutter::EncodableValue(Utf8FromUtf16(status.c_str())));
        } else if (method == "runAsAdmin") {
          // "Run as administrator" (Settings; admin.h): the setting, whether this copy is, and whether it can be.
          result->Success(flutter::EncodableValue(flutter::EncodableMap{
              {flutter::EncodableValue("on"), flutter::EncodableValue(admin::Wanted())},
              {flutter::EncodableValue("now"), flutter::EncodableValue(admin::Elevated())},
              {flutter::EncodableValue("possible"), flutter::EncodableValue(admin::CanElevate())},
          }));
        } else if (method == "setRunAsAdmin") {
          result->Success(flutter::EncodableValue(admin::SetWanted(BoolArgument(args, "on"))));
        } else if (method == "soundSessions") {
          SoundThread().Ask(std::move(result), [] {
            return flutter::EncodableValue(Utf8FromUtf16(desktop::SoundSessions().c_str()));
          });
        } else if (method == "soundLog") {
          flutter::EncodableList lines;
          for (const std::wstring& line : desktop::TakeSoundLog()) {
            lines.push_back(flutter::EncodableValue(Utf8FromUtf16(line.c_str())));
          }
          result->Success(flutter::EncodableValue(lines));
        } else if (method == "windowsDucking") {
          result->Success(flutter::EncodableValue(desktop::WindowsDucking()));
        } else if (method == "setWindowsDucking") {
          result->Success(flutter::EncodableValue(
              desktop::SetWindowsDucking(static_cast<int>(IntArgument(args, "setting")))));
        } else if (method == "setMicLevel") {
          result->Success(flutter::EncodableValue(
              desktop::SetMicLevel(WideArgument(args, "name"), DoubleArgument(args, "level"))));
        } else if (method == "usage") {
          desktop::ReceiverUsage receiver;
          const desktop::Usage usage = desktop::ReadUsage(static_cast<DWORD>(IntArgument(args, "receiverPid")), receiver);
          flutter::EncodableList gpu;
          for (const desktop::GpuEngineUse& engine : usage.gpu) {
            gpu.push_back(flutter::EncodableValue(flutter::EncodableMap{
                {flutter::EncodableValue("adapter"), flutter::EncodableValue(engine.adapter)},
                {flutter::EncodableValue("engine"), flutter::EncodableValue(engine.engine)},
                {flutter::EncodableValue("percent"), flutter::EncodableValue(engine.percent)},
            }));
          }
          result->Success(flutter::EncodableValue(flutter::EncodableMap{
              {flutter::EncodableValue("receiverCpu"), flutter::EncodableValue(receiver.cpu)},
              {flutter::EncodableValue("receiverRam"), flutter::EncodableValue(receiver.ram)},
              {flutter::EncodableValue("receiverCommit"), flutter::EncodableValue(receiver.commit)},
              {flutter::EncodableValue("receiverDecode"), flutter::EncodableValue(receiver.decode)},
              {flutter::EncodableValue("receiverRender"), flutter::EncodableValue(receiver.render)},
              {flutter::EncodableValue("ready"), flutter::EncodableValue(usage.ready)},
              {flutter::EncodableValue("cpu"), flutter::EncodableValue(usage.cpu_percent)},
              {flutter::EncodableValue("systemCpu"), flutter::EncodableValue(usage.system_cpu_percent)},
              {flutter::EncodableValue("cores"), flutter::EncodableValue(usage.cores)},
              {flutter::EncodableValue("memoryMb"), flutter::EncodableValue(usage.memory_mb)},
              {flutter::EncodableValue("privateRamMb"), flutter::EncodableValue(usage.private_ram_mb)},
              {flutter::EncodableValue("gpuMemoryMb"), flutter::EncodableValue(usage.gpu_memory_mb)},
              {flutter::EncodableValue("gpu"), flutter::EncodableValue(gpu)},
          }));
        } else if (method == "usageDetail") {
          // Tens of milliseconds, and more the more memory the app uses. All on this one thread: each reading goes on
          // from the one before.
          static worker::Thread* const thread = new worker::Thread(L"performance report", COINIT_MULTITHREADED);
          thread->Ask(std::move(result), [] { return UsageDetailAnswer(desktop::ReadUsageDetail()); });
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
          settings.as_window = BoolArgument(args, "asWindow");
          settings.green_background = BoolArgument(args, "greenBackground");
          settings.place_x = DoubleArgument(args, "placeX");
          settings.place_y = DoubleArgument(args, "placeY");
          settings.moving = BoolArgument(args, "moving");
          // Dragged to a new spot while being placed: the app keeps it.
          overlay::SetOnPlaced([this](double x, double y) {
            if (!desktop_channel_) return;
            desktop_channel_->InvokeMethod("overlayPlaced", std::make_unique<flutter::EncodableValue>(
                                                                flutter::EncodableList{flutter::EncodableValue(x),
                                                                                       flutter::EncodableValue(y)}));
          });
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
        } else if (method == "shareCapture") {
          // Whether you're sharing your screen: the windows over games are kept out of it only then (capture_guard).
          capture_guard::SetSharing(BoolArgument(args, "sharing"));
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
          content.answer = text_of("answer");
          content.decline = text_of("decline");
          const auto pixels = args.find(flutter::EncodableValue("pixels"));
          if (pixels != args.end()) {
            if (const auto* bytes = std::get_if<std::vector<uint8_t>>(&pixels->second)) content.picture = *bytes;
          }
          content.picture_width = static_cast<int>(IntArgument(args, "width"));
          content.picture_height = static_cast<int>(IntArgument(args, "height"));
          content.color = static_cast<uint32_t>(IntArgument(args, "color"));
          // Custom emojis' pictures, in the order of the U+FFFCs in the text.
          const auto emojis = args.find(flutter::EncodableValue("emojis"));
          const auto* emoji_list = emojis == args.end() ? nullptr : std::get_if<flutter::EncodableList>(&emojis->second);
          if (emoji_list) {
            for (const auto& item : *emoji_list) {
              banner::Content::Emoji emoji;
              if (const auto* one = std::get_if<flutter::EncodableMap>(&item)) {
                const auto rgba = one->find(flutter::EncodableValue("pixels"));
                if (rgba != one->end()) {
                  if (const auto* bytes = std::get_if<std::vector<uint8_t>>(&rgba->second)) emoji.rgba = *bytes;
                }
                emoji.width = static_cast<int>(IntArgument(*one, "width"));
                emoji.height = static_cast<int>(IntArgument(*one, "height"));
              }
              content.emojis.push_back(std::move(emoji));
            }
          }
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
        } else if (method == "setAppIcon") {
          // The app's icon in the appearance's colours (lib/ui/app_logo.dart), in several sizes; none: its own.
          std::vector<int> sizes;
          std::vector<std::vector<uint8_t>> pixels;
          const auto size_list = args.find(flutter::EncodableValue("sizes"));
          const auto pixel_list = args.find(flutter::EncodableValue("pixels"));
          if (size_list != args.end() && pixel_list != args.end()) {
            const auto* got_sizes = std::get_if<flutter::EncodableList>(&size_list->second);
            const auto* got_pixels = std::get_if<flutter::EncodableList>(&pixel_list->second);
            if (got_sizes && got_pixels) {
              for (size_t i = 0; i < got_sizes->size() && i < got_pixels->size(); i++) {
                const auto* size = std::get_if<int32_t>(&(*got_sizes)[i]);
                const auto* bytes = std::get_if<std::vector<uint8_t>>(&(*got_pixels)[i]);
                if (!size || !bytes) continue;
                sizes.push_back(*size);
                pixels.push_back(*bytes);
              }
            }
          }
          desktop::SetAppIcon(GetHandle(), sizes, pixels);
          result->Success();
        } else if (method == "setShortcutIcon") {
          // The shortcuts' icon (Start menu, desktop, pinned taskbar button) in the appearance's colours; none: the
          // installed one.
          std::vector<uint8_t> ico;
          const auto got = args.find(flutter::EncodableValue("ico"));
          if (got != args.end()) {
            if (const auto* bytes = std::get_if<std::vector<uint8_t>>(&got->second)) ico = *bytes;
          }
          desktop::SetShortcutIcon(ico, WideArgument(args, "name"));
          result->Success();
        } else if (method == "hideToTray") {
          tray::HideWindow(GetHandle());
          result->Success();
        } else if (method == "videoFrame") {
          // A video's first frame (lib/video_poster_io.dart), for one sent to an encrypted chat: its pixels, or null.
          // Windows reads the video for it, which can take long: on a thread nothing else waits for.
          static worker::Thread* const thread = new worker::Thread(L"video pictures", COINIT_APARTMENTTHREADED);
          thread->Ask(std::move(result),
                      [path = WideArgument(args, "path"), size = static_cast<int>(IntArgument(args, "size"))] {
                        int width = 0, height = 0;
                        std::vector<uint8_t> pixels;
                        if (!desktop::VideoFrame(path, size, &width, &height, &pixels)) return flutter::EncodableValue();
                        return PixelsAnswer(width, height, std::move(pixels));
                      });
        } else if (method == "runningApps") {
          AppsThread().Ask(std::move(result), [] {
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
            return flutter::EncodableValue(apps);
          });
        } else if (method == "spotifyTitle") {
          AppsThread().Ask(std::move(result), [] {
            return flutter::EncodableValue(Utf8FromUtf16(desktop::SpotifyTitle().c_str()));
          });
        } else if (method == "quietMoment") {
          const quiet::Moment moment = quiet::Read();
          result->Success(flutter::EncodableValue(flutter::EncodableMap{
              {flutter::EncodableValue("idle"), flutter::EncodableValue(moment.idle_seconds)},
              {flutter::EncodableValue("fullScreen"), flutter::EncodableValue(moment.full_screen)},
              {flutter::EncodableValue("metered"), flutter::EncodableValue(moment.metered)},
          }));
        } else if (method == "installedFonts") {
          AppsThread().Ask(std::move(result), [] {
            flutter::EncodableList fonts;
            for (const std::wstring& font : desktop::InstalledFonts()) {
              fonts.push_back(flutter::EncodableValue(Utf8FromUtf16(font.c_str())));
            }
            return flutter::EncodableValue(fonts);
          });
        } else if (method == "appIcon") {
          AppsThread().Ask(std::move(result), [path = WideArgument(args, "path"),
                                               size = static_cast<int>(IntArgument(args, "size")),
                                               window = BoolArgument(args, "window")] {
            int width = 0, height = 0;
            std::vector<uint8_t> pixels;
            if (!desktop::AppIcon(path, size, window, &width, &height, &pixels)) return flutter::EncodableValue();
            return PixelsAnswer(width, height, std::move(pixels));
          });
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
                // Its app runs as administrator and this one doesn't: Windows won't let its window be shared.
                flutter::EncodableValue(admin::WindowNeedsAdmin(window)),
            }));
          } else {
            result->Success();
          }
        } else if (method == "loadVoice") {
          // lib/voice_library.dart: the voice plugins start now (only the first time).
          voice_plugins::Load();
          result->Success();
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
    if (!IsWindowVisible(GetHandle())) this->Show();
    // Opened by the installer after an update (or by a restart): Windows keeps it behind the window in front, where
    // the Windows acrylic glass is drawn plain grey. It comes to the front, as when opened from its shortcut.
    if (come_forward_ && GetForegroundWindow() != GetHandle()) desktop::TakeForeground(GetHandle());
    come_forward_ = false;
    // The glass may have been set before the window was first shown, which Windows can drop on the first start.
    ReapplyGlass();
  });

  AcceptDropsAsAdministrator();

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::AcceptDropsAsAdministrator() {
  if (!admin::Elevated()) return;
  HWND view = flutter_controller_->view()->GetNativeWindow();
  // desktop_drop's drop target (OLE) can't be reached from Explorer now: taken off, so Windows falls back to
  // WM_DROPFILES, let through from normal apps. Only on Flutter's view, which fills the window (the main window's own
  // styles are left alone, for the see-through glass); its drops are heard in ViewDropped.
  RevokeDragDrop(view);
  ChangeWindowMessageFilterEx(view, WM_DROPFILES, MSGFLT_ALLOW, nullptr);
  ChangeWindowMessageFilterEx(view, WM_COPYDATA, MSGFLT_ALLOW, nullptr);
  ChangeWindowMessageFilterEx(view, 0x0049 /* WM_COPYGLOBALDATA */, MSGFLT_ALLOW, nullptr);
  DragAcceptFiles(view, TRUE);
  SetWindowSubclass(view, ViewDropped, 1, reinterpret_cast<DWORD_PTR>(this));
}

LRESULT CALLBACK FlutterWindow::ViewDropped(HWND window, UINT message, WPARAM wparam, LPARAM lparam, UINT_PTR,
                                            DWORD_PTR self) {
  if (message == WM_DROPFILES) {
    reinterpret_cast<FlutterWindow*>(self)->FilesDropped(reinterpret_cast<HDROP>(wparam));
    return 0;
  }
  if (message == WM_NCDESTROY) RemoveWindowSubclass(window, ViewDropped, 1);
  return DefSubclassProc(window, message, wparam, lparam);
}

void FlutterWindow::FilesDropped(HDROP drop) {
  auto paths = DroppedPaths(drop);
  if (paths.empty() || !desktop_channel_) return;
  desktop_channel_->InvokeMethod("filesDropped", std::make_unique<flutter::EncodableValue>(std::move(paths)));
}

void FlutterWindow::ReapplyGlass(bool reset) {
  HWND window = GetHandle();
  if (!window || (glass_ == glass::Style::Off && !reset)) return;
  applying_glass_ = true;
  const auto applied = SetGlass(window, glass_, reset);
  applying_glass_ = false;
  if (glass_ != glass::Style::Custom) glass_pane::Close();
  if (glass_ == glass::Style::Off) {
    KillTimer(window, kGlassTimer);
    glass_reset_ = false;
    glass_status_.clear();
    return;
  }
  auto status = GlassStatus(applied);
  if (glass_ == glass::Style::Custom) {
    // Where Windows turns its effects off, the blur would be solid black: without it, what's behind still shows.
    if (status != "ok") glass_pane::Close();
    else if (!glass_pane::Show(window, custom_blur_)) status = "failed";
  }
  if (status != glass_status_) {
    glass_status_ = status;
    if (glass_channel_) glass_channel_->InvokeMethod("status", std::make_unique<flutter::EncodableValue>(status));
  }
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
    RemovePropW(window, L"NonRudeHWND");
    // Without a caption and sizing frame, so Windows takes it as a full screen window and keeps the taskbar under it.
    SetWindowLongPtr(window, GWL_STYLE, style_before_full_screen_ & ~(WS_CAPTION | WS_THICKFRAME));
    const RECT& r = monitor.rcMonitor;
    SetWindowPos(window, HWND_TOP, r.left, r.top, r.right - r.left, r.bottom - r.top,
                 SWP_NOOWNERZORDER | SWP_FRAMECHANGED);
  } else {
    full_screen_ = false;
    crash::SetFullScreen(false);
    SetPropW(window, L"NonRudeHWND", reinterpret_cast<HANDLE>(TRUE));
    SetWindowLongPtr(window, GWL_STYLE, style_before_full_screen_);
    SetWindowPlacement(window, &placement_before_full_screen_);
    SetWindowPos(window, nullptr, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOOWNERZORDER | SWP_FRAMECHANGED);
    desktop::PlacementChanged(window);
  }
  ReapplyGlass();
}

void FlutterWindow::OnDestroy() {
  clips.Reset(true);
  perf_graph::Close();
  chat_window::Close();
  overlay::Close();
  glass_pane::Close();
  banner::Close();
  tray::Remove();
  desktop::SavePlacementNow();
  desktop::Stop();
  links::Stop();
  crash::Stop();
  phone_video::Close();
  worker::Stop();
  if (GetHandle()) RemovePropW(GetHandle(), L"NonRudeHWND");
  desktop_channel_ = nullptr;
  glass_channel_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

namespace {
// The timer that hands unused memory back to Windows while the window is away (see MessageHandler).
constexpr UINT_PTR kTrimMemoryTimer = 0x44544D;
// The timer that checks, while another window is in use, whether this one can still be seen (see MessageHandler).
constexpr UINT_PTR kCoveredTimer = 0x44434F;
bool window_covered = false;
// Flutter's own timer on its view, which moves a touchpad's two-finger scroll and pinch along. It sets it once and
// never stops it, so it woke the app 64 times a second, also in the tray or behind a game (see SetTouchpadTimer).
// From flutter_window.cc in Flutter 3.50's engine (kDirectManipulationTimer, SetTimer in InitializeChild): look
// there again when Flutter is updated.
constexpr UINT_PTR kTouchpadTimer = 1;
constexpr UINT kTouchpadTimerMs = 14;

// The window's visible bounds: without the invisible resize borders Windows 10 and 11 add around a window.
RECT VisibleBounds(HWND window) {
  RECT r{};
  if (FAILED(DwmGetWindowAttribute(window, DWMWA_EXTENDED_FRAME_BOUNDS, &r, sizeof(r)))) GetWindowRect(window, &r);
  return r;
}

// Whether other windows hide all of [window]'s part of the screens. Only windows that are surely solid count: one
// that may be see-through (layered or click-through, e.g. overlays) or that Windows keeps hidden (cloaked, e.g. on
// another virtual desktop) doesn't, so the answer is "covered" only when nothing of the window can show.
bool FullyCovered(HWND window) {
  RECT mine = VisibleBounds(window);
  const RECT screens{GetSystemMetrics(SM_XVIRTUALSCREEN), GetSystemMetrics(SM_YVIRTUALSCREEN),
                     GetSystemMetrics(SM_XVIRTUALSCREEN) + GetSystemMetrics(SM_CXVIRTUALSCREEN),
                     GetSystemMetrics(SM_YVIRTUALSCREEN) + GetSystemMetrics(SM_CYVIRTUALSCREEN)};
  if (!IntersectRect(&mine, &mine, &screens)) return false;
  HRGN left = CreateRectRgnIndirect(&mine);
  if (!left) return false;
  bool covered = false;
  for (HWND above = GetWindow(window, GW_HWNDPREV); above && !covered; above = GetWindow(above, GW_HWNDPREV)) {
    if (!IsWindowVisible(above) || IsIconic(above)) continue;
    if (GetWindowLongPtr(above, GWL_EXSTYLE) & (WS_EX_LAYERED | WS_EX_TRANSPARENT)) continue;
    DWORD cloaked = 0;
    if (SUCCEEDED(DwmGetWindowAttribute(above, DWMWA_CLOAKED, &cloaked, sizeof(cloaked))) && cloaked) continue;
    const RECT r = VisibleBounds(above);
    HRGN cover = CreateRectRgnIndirect(&r);
    if (!cover) continue;
    covered = CombineRgn(left, left, cover, RGN_DIFF) == NULLREGION;
    DeleteObject(cover);
  }
  DeleteObject(left);
  return covered;
}
}  // namespace

void FlutterWindow::SetCovered(bool covered) {
  if (covered == window_covered) return;
  window_covered = covered;
  if (desktop_channel_) {
    desktop_channel_->InvokeMethod("windowCovered", std::make_unique<flutter::EncodableValue>(covered));
  }
}

void FlutterWindow::SetTouchpadTimer(bool on) {
  if (on == touchpad_timer_ || !flutter_controller_ || !flutter_controller_->view()) return;
  HWND view = flutter_controller_->view()->GetNativeWindow();
  if (on) {
    if (!SetTimer(view, kTouchpadTimer, kTouchpadTimerMs, nullptr)) return;  // still off: the next call tries again
  } else {
    KillTimer(view, kTouchpadTimer);
    SetTimer(GetHandle(), kCoveredTimer, 1000, nullptr);  // off only while this looks whether the window is back
  }
  touchpad_timer_ = on;
}

LRESULT CALLBACK FlutterWindow::ViewTouched(HWND window, UINT message, WPARAM wparam, LPARAM lparam, UINT_PTR,
                                            DWORD_PTR self) {
  // Fingers on a touchpad, over this window: the timer is needed now, whatever was thought.
  if (message == 0x0250 /* DM_POINTERHITTEST */) reinterpret_cast<FlutterWindow*>(self)->SetTouchpadTimer(true);
  if (message == WM_NCDESTROY) RemoveWindowSubclass(window, ViewTouched, 2);
  return DefSubclassProc(window, message, wparam, lparam);
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Full screen: the whole window is the app's (window_manager would otherwise keep its hidden title bar's borders).
  if (full_screen_ && message == WM_NCCALCSIZE && wparam) return 0;

  // Remembered for the next launch (before the plugins, which may keep some of these messages to themselves); not
  // the full screen size.
  if (!launching_ && !full_screen_ &&
      (message == WM_WINDOWPOSCHANGED || message == WM_SIZE || message == WM_EXITSIZEMOVE)) {
    desktop::PlacementChanged(hwnd);
  }

  // Minimised or hidden in the tray: after 10 seconds the memory the app isn't using is handed back to Windows (for
  // the game you're playing), and again every 10 minutes while it stays away; what it needs again comes back as it
  // uses it. Only the process's working set: nothing about the window itself changes.
  if ((message == WM_SIZE && wparam == SIZE_MINIMIZED) || (message == WM_SHOWWINDOW && !wparam)) {
    SetTimer(hwnd, kTrimMemoryTimer, 10 * 1000, nullptr);
  }
  // Behind another window (a game in front): the same after 30 seconds. Back in front, the timer stops.
  if (message == WM_ACTIVATE) {
    if (LOWORD(wparam) == WA_INACTIVE) {
      SetTimer(hwnd, kTrimMemoryTimer, 30 * 1000, nullptr);
    } else {
      KillTimer(hwnd, kTrimMemoryTimer);
    }
  }
  // Behind another window, it's checked every second whether any of it still shows: pictures that keep moving behind
  // other windows ("Keep profile pictures moving") stop while it's fully covered, e.g. by a game. Back in front (or
  // minimised: Flutter stops them then anyway), it counts as seen again. The same check stops the touchpad's timer
  // while nothing of the window shows, minimised or in the tray too; whatever brings it back starts it at once.
  if (message == WM_ACTIVATE) {
    if (LOWORD(wparam) == WA_INACTIVE) {
      SetTimer(hwnd, kCoveredTimer, 1000, nullptr);
    } else {
      KillTimer(hwnd, kCoveredTimer);
      SetCovered(false);
      SetTouchpadTimer(true);
    }
  }
  if ((message == WM_SHOWWINDOW && wparam) || (message == WM_SIZE && wparam != SIZE_MINIMIZED)) SetTouchpadTimer(true);
  if (message == WM_TIMER && wparam == kCoveredTimer) {
    if (GetForegroundWindow() == hwnd) {
      KillTimer(hwnd, kCoveredTimer);
      SetCovered(false);
      SetTouchpadTimer(true);
    } else {
      const bool shown = IsWindowVisible(hwnd) && !IsIconic(hwnd);
      const bool covered = shown && FullyCovered(hwnd);
      SetCovered(covered);
      SetTouchpadTimer(shown && !covered);
    }
    return 0;
  }
  if (message == WM_TIMER && wparam == kTrimMemoryTimer) {
    if (!IsWindowVisible(hwnd) || IsIconic(hwnd) || GetForegroundWindow() != hwnd) {
      SetProcessWorkingSetSize(GetCurrentProcess(), static_cast<SIZE_T>(-1), static_cast<SIZE_T>(-1));
      SetTimer(hwnd, kTrimMemoryTimer, 10 * 60 * 1000, nullptr);
    } else {
      KillTimer(hwnd, kTrimMemoryTimer);
    }
    return 0;
  }

  // The custom blur's pane stays right under this window.
  if (message == WM_WINDOWPOSCHANGED) glass_pane::Follow();

  // The tray icon's clicks and menu (tray.h).
  if (message == WM_SHOWWINDOW && wparam) tray::WindowShown();
  if (tray::Handle(hwnd, message, wparam, lparam)) return 0;

  // An invite or friend link, or "come forward", from another copy of the app (see links_windows.h).
  if (message == WM_COPYDATA) {
    LRESULT answer = FALSE;
    if (links::Received(hwnd, lparam, &answer)) return answer;
  }

  // Observe transitions before plugins can consume them. Coalesce each burst, and apply once
  // more after Windows finishes its show/restore animation. No polling while idle or hidden.
  if (message == WM_DESTROY) {
    WTSUnRegisterSessionNotification(hwnd);
    if (saver_notification_) UnregisterPowerSettingNotification(saver_notification_);
    if (energy_notification_) UnregisterPowerSettingNotification(energy_notification_);
    saver_notification_ = energy_notification_ = nullptr;
    KillTimer(hwnd, kGlassTimer);
  }
  if (message == kRestoreGlass || (message == WM_TIMER && wparam == kGlassTimer)) {
    const bool posted = message == kRestoreGlass;
    if (posted) glass_posted_ = false;
    KillTimer(hwnd, kGlassTimer);
    if (glass_ != glass::Style::Off && IsWindowVisible(hwnd) && !IsIconic(hwnd)) {
      // A theme or power change may have happened while hidden. Keep the reset until now.
      const bool reset = glass_reset_;
      glass_reset_ = false;
      ReapplyGlass(reset);
      if (posted) SetTimer(hwnd, kGlassTimer, 250, nullptr);
    }
    return 0;
  }
  const bool resized = message == WM_SIZE && size_state_ != wparam && wparam != SIZE_MINIMIZED;
  if (message == WM_SIZE) size_state_ = wparam;
  const bool power = message == WM_POWERBROADCAST &&
                     (wparam == PBT_APMRESUMEAUTOMATIC || wparam == PBT_APMRESUMESUSPEND ||
                      wparam == PBT_APMPOWERSTATUSCHANGE || wparam == PBT_POWERSETTINGCHANGE);
  const bool reconnect = message == WM_WTSSESSION_CHANGE &&
                         (wparam == WTS_SESSION_UNLOCK || wparam == WTS_CONSOLE_CONNECT || wparam == WTS_REMOTE_CONNECT);
  const bool reset = power || reconnect || message == WM_DWMCOMPOSITIONCHANGED || message == WM_THEMECHANGED ||
                     message == WM_SETTINGCHANGE || message == WM_DISPLAYCHANGE ||
                     message == WM_DWMCOLORIZATIONCOLORCHANGED || message == kTaskbarButtonCreated;
  const bool restore = reset || resized || message == WM_ACTIVATE || message == WM_NCACTIVATE ||
                       message == WM_DPICHANGED || message == WM_EXITSIZEMOVE || (message == WM_SHOWWINDOW && wparam);
  if (restore && !applying_glass_ && glass_ != glass::Style::Off) {
    glass_reset_ = glass_reset_ || reset;
    if (!glass_posted_) glass_posted_ = PostMessage(hwnd, kRestoreGlass, 0, 0) != FALSE;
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
  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
