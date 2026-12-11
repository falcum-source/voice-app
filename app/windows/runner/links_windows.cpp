#include "links_windows.h"

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <sddl.h>
#include <string.h>

#include <functional>
#include <memory>

#include "tray.h"

namespace links {

namespace {

// Marks a WM_COPYDATA as one of these links ("DSLK"), or as "come forward" from a second copy ("DSSH").
constexpr ULONG_PTR kLinkData = 0x44534C4B;
constexpr ULONG_PTR kShowData = 0x44534853;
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

// This Windows user, as text ("S-1-5-21-..."); "" if it can't be read.
std::wstring UserSid() {
  HANDLE token = nullptr;
  if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &token)) return {};
  alignas(TOKEN_USER) BYTE buffer[sizeof(TOKEN_USER) + SECURITY_MAX_SID_SIZE] = {};
  DWORD size = 0;
  std::wstring sid;
  wchar_t* text = nullptr;
  if (GetTokenInformation(token, TokenUser, buffer, sizeof(buffer), &size) &&
      ConvertSidToStringSidW(reinterpret_cast<TOKEN_USER*>(buffer)->User.Sid, &text)) {
    sid = text;
    LocalFree(text);
  }
  CloseHandle(token);
  return sid;
}

// The claim on being the one open copy. Made so that a copy started the normal way and one run as administrator
// (Settings, admin.h) can both open it: what a copy run as administrator makes is otherwise closed to normal ones,
// which would then open a second window. Open to this user, at the normal level.
HANDLE Claim(const std::wstring& name) {
  const std::wstring user = UserSid();
  PSECURITY_DESCRIPTOR descriptor = nullptr;
  if (!user.empty() &&
      ConvertStringSecurityDescriptorToSecurityDescriptorW(
          (L"D:(A;;GA;;;" + user + L")(A;;GA;;;SY)(A;;GA;;;BA)S:(ML;;NW;;;ME)").c_str(), SDDL_REVISION_1,
          &descriptor, nullptr)) {
    SECURITY_ATTRIBUTES attributes = {sizeof(attributes), descriptor, FALSE};
    HANDLE claim = CreateMutexW(&attributes, TRUE, name.c_str());
    const DWORD error = GetLastError();
    LocalFree(descriptor);
    if (claim) {
      SetLastError(error);
      return claim;
    }
  }
  return CreateMutexW(nullptr, TRUE, name.c_str());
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

bool HandOverToRunningApp(const std::string& link, bool restarting) {
  const std::wstring exe = ExePath();
  std::wstring folded = exe;
  CharLowerBuffW(folded.data(), static_cast<DWORD>(folded.size()));
  // Per signed-in user (Local\) and per install folder. Kept open (never closed) for as long as this copy runs.
  const std::wstring name = L"Local\\Destinova-" + std::to_wstring(std::hash<std::wstring>()(folded));
  HANDLE claim = Claim(name);
  if (!claim) return false;  // can't tell: open as usual
  if (GetLastError() != ERROR_ALREADY_EXISTS) return false;

  // Another copy has it: it's open, starting (window not shown yet) or closing. Up to 10 seconds, hand over to its
  // window once it's shown, or take the claim once it has closed.
  const ULONGLONG until = GetTickCount64() + 10000;
  while (GetTickCount64() < until) {
    if (!restarting) {
      Search search{exe};
      EnumWindows(FindOpenApp, reinterpret_cast<LPARAM>(&search));
      if (search.found) {
        // This copy was started by the user (or the browser), so it may bring a window forward: it lets the open
        // app do so.
        DWORD process_id = 0;
        GetWindowThreadProcessId(search.found, &process_id);
        AllowSetForegroundWindow(process_id);
        COPYDATASTRUCT data = link.empty()
                                  ? COPYDATASTRUCT{kShowData, 0, nullptr}
                                  : COPYDATASTRUCT{kLinkData, static_cast<DWORD>(link.size()),
                                                   const_cast<char*>(link.data())};
        DWORD_PTR answer = 0;
        if (SendMessageTimeoutW(search.found, WM_COPYDATA, 0, reinterpret_cast<LPARAM>(&data), SMTO_ABORTIFHUNG,
                                5000, &answer) != 0 &&
            answer == TRUE) {
          return true;
        }
      }
    }
    const DWORD waited = WaitForSingleObject(claim, 100);
    if (waited == WAIT_OBJECT_0 || waited == WAIT_ABANDONED) return false;  // the other copy closed: this one opens
  }
  // The other copy isn't answering (hung?): open anyway rather than leave the user with nothing.
  return false;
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

bool Received(HWND window, LPARAM lparam, LRESULT* answer) {
  const auto* data = reinterpret_cast<const COPYDATASTRUCT*>(lparam);
  if (!data) return false;
  if (data->dwData == kShowData) {
    // Hidden in the tray (closed with "Close to the system tray" on): opening the app again brings it back.
    if (tray::HiddenInTray(window)) {
      tray::ShowWindowAgain(window);
      *answer = TRUE;
      return true;
    }
    // A window that's hidden is starting or closing: FALSE, so the new copy waits (see HandOverToRunningApp).
    if (!IsWindowVisible(window)) {
      *answer = FALSE;
      return true;
    }
    if (IsIconic(window)) ShowWindow(window, SW_RESTORE);
    SetForegroundWindow(window);
    *answer = TRUE;
    return true;
  }
  if (data->dwData != kLinkData || !data->lpData || data->cbData == 0 || data->cbData > kMaxLink) {
    return false;
  }
  const std::string link(static_cast<const char*>(data->lpData), data->cbData);
  if (!IsLink(link)) return false;
  Give(link);
  if (tray::HiddenInTray(window)) tray::ShowWindowAgain(window);
  // A window that's hidden is starting (it shows itself, and takes the link) or closing: it's left as it is.
  if (IsWindowVisible(window)) {
    if (IsIconic(window)) ShowWindow(window, SW_RESTORE);
    SetForegroundWindow(window);
  }
  *answer = TRUE;
  return true;
}

}  // namespace links
