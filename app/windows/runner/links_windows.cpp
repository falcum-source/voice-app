#include "links_windows.h"

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <string.h>

#include <memory>

#include "tray.h"

namespace links {

namespace {

// Marks a WM_COPYDATA as one of these links ("DSLK").
constexpr ULONG_PTR kLinkData = 0x44534C4B;
constexpr size_t kMaxLink = 2048;

std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> g_channel;
std::string g_waiting;     // a link that came before the app asked for one
bool g_listening = false;  // the app has asked once: later links are sent to it straight away

bool StartsWith(const std::string& text, const char* start) {
  return _strnicmp(text.c_str(), start, strlen(start)) == 0;
}

bool IsLink(const std::string& text) {
  return text.size() <= kMaxLink && (StartsWith(text, "destinova://") || StartsWith(text, "destinova-test://"));
}

std::wstring ExePath() {
  wchar_t path[MAX_PATH * 4];
  const DWORD length = GetModuleFileNameW(nullptr, path, ARRAYSIZE(path));
  return std::wstring(path, length);
}

struct Search {
  std::wstring exe;
  HWND found = nullptr;
};

// The app's own main window (Win32Window's class) in another process of the same destinova.exe. The test app and
// the normal app live in different folders, so each only finds itself.
BOOL CALLBACK FindOpenApp(HWND window, LPARAM lparam) {
  auto* search = reinterpret_cast<Search*>(lparam);
  wchar_t name[64];
  if (!GetClassNameW(window, name, ARRAYSIZE(name)) || wcscmp(name, L"FLUTTER_RUNNER_WIN32_WINDOW") != 0) {
    return TRUE;
  }
  DWORD process_id = 0;
  GetWindowThreadProcessId(window, &process_id);
  if (process_id == GetCurrentProcessId()) return TRUE;
  HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, process_id);
  if (!process) return TRUE;
  wchar_t path[MAX_PATH * 4];
  DWORD size = ARRAYSIZE(path);
  const bool same = QueryFullProcessImageNameW(process, 0, path, &size) && _wcsicmp(path, search->exe.c_str()) == 0;
  CloseHandle(process);
  if (!same) return TRUE;
  search->found = window;
  return FALSE;
}

void Give(const std::string& link) {
  if (g_listening && g_channel) {
    g_channel->InvokeMethod("link", std::make_unique<flutter::EncodableValue>(link));
  } else {
    g_waiting = link;
  }
}

}  // namespace

std::string LinkArgument(const std::vector<std::string>& arguments) {
  for (const auto& argument : arguments) {
    if (IsLink(argument)) return argument;
  }
  return std::string();
}

bool PassToRunningApp(const std::string& link) {
  Search search{ExePath()};
  EnumWindows(FindOpenApp, reinterpret_cast<LPARAM>(&search));
  if (!search.found) return false;
  // This copy was started by the browser, so it may bring a window forward: it lets the open app do so.
  DWORD process_id = 0;
  GetWindowThreadProcessId(search.found, &process_id);
  AllowSetForegroundWindow(process_id);
  COPYDATASTRUCT data = {kLinkData, static_cast<DWORD>(link.size()), const_cast<char*>(link.data())};
  DWORD_PTR answer = 0;
  return SendMessageTimeoutW(search.found, WM_COPYDATA, 0, reinterpret_cast<LPARAM>(&data), SMTO_ABORTIFHUNG, 5000,
                             &answer) != 0 &&
         answer == TRUE;
}

bool ShowRunningApp() {
  Search search{ExePath()};
  EnumWindows(FindOpenApp, reinterpret_cast<LPARAM>(&search));
  if (!search.found) return false;
  DWORD process_id = 0;
  GetWindowThreadProcessId(search.found, &process_id);
  AllowSetForegroundWindow(process_id);
  static const UINT show = RegisterWindowMessageW(L"DestinovaShowWindow");
  DWORD_PTR answer = 0;
  return SendMessageTimeoutW(search.found, show, 0, 0, SMTO_ABORTIFHUNG, 5000, &answer) != 0 && answer == TRUE;
}

void Keep(const std::string& link) {
  if (!link.empty()) g_waiting = link;
}

void Start(flutter::BinaryMessenger* messenger) {
  g_channel = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "destinova/links", &flutter::StandardMethodCodec::GetInstance());
  g_channel->SetMethodCallHandler(
      [](const flutter::MethodCall<flutter::EncodableValue>& call,
         std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        if (call.method_name() != "take") {
          result->NotImplemented();
          return;
        }
        g_listening = true;
        const std::string link = g_waiting;
        g_waiting.clear();
        result->Success(link.empty() ? flutter::EncodableValue() : flutter::EncodableValue(link));
      });
}

void Stop() {
  g_channel = nullptr;
  g_listening = false;
}

bool Received(HWND window, LPARAM lparam) {
  const auto* data = reinterpret_cast<const COPYDATASTRUCT*>(lparam);
  if (!data || data->dwData != kLinkData || !data->lpData || data->cbData == 0 || data->cbData > kMaxLink) {
    return false;
  }
  const std::string link(static_cast<const char*>(data->lpData), data->cbData);
  if (!IsLink(link)) return false;
  Give(link);
  // Hidden in the tray, or minimised: it comes back (unless it's closing).
  tray::ShowWindowFromTray(window);
  return true;
}

}  // namespace links
