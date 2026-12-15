#include "admin.h"

#include <shellapi.h>

namespace admin {
namespace {

constexpr wchar_t kKey[] = L"Software\\Destinova\\Administrator";

std::wstring ExePath() {
  wchar_t path[MAX_PATH * 4] = {};
  const DWORD length = GetModuleFileNameW(nullptr, path, ARRAYSIZE(path));
  return std::wstring(path, length);
}

// The live and test apps are installed in their own folders: each has its own setting.
std::wstring Name() {
  std::wstring name = ExePath();
  CharLowerBuffW(name.data(), static_cast<DWORD>(name.size()));
  return name;
}

bool TokenValue(TOKEN_INFORMATION_CLASS what, DWORD* value) {
  HANDLE token = nullptr;
  if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &token)) return false;
  DWORD size = 0;
  const bool got = GetTokenInformation(token, what, value, sizeof(*value), &size) != 0;
  CloseHandle(token);
  return got;
}

}  // namespace

bool Elevated() {
  DWORD elevated = 0;  // TOKEN_ELEVATION
  return TokenValue(TokenElevation, &elevated) && elevated != 0;
}

bool CanElevate() {
  DWORD type = 0;  // TOKEN_ELEVATION_TYPE
  return TokenValue(TokenElevationType, &type) &&
         (type == static_cast<DWORD>(TokenElevationTypeLimited) || type == static_cast<DWORD>(TokenElevationTypeFull));
}

bool WindowNeedsAdmin(HWND window) {
  if (Elevated()) return false;
  DWORD process_id = 0;
  if (!window || !GetWindowThreadProcessId(window, &process_id) || process_id == 0 ||
      process_id == GetCurrentProcessId()) {
    return false;
  }
  HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, process_id);
  if (!process) return GetLastError() == ERROR_ACCESS_DENIED;
  HANDLE token = nullptr;
  bool needs = false;
  if (OpenProcessToken(process, TOKEN_QUERY, &token)) {
    DWORD elevated = 0;  // TOKEN_ELEVATION
    DWORD size = 0;
    needs = GetTokenInformation(token, TokenElevation, &elevated, sizeof(elevated), &size) && elevated != 0;
    CloseHandle(token);
  } else {
    needs = GetLastError() == ERROR_ACCESS_DENIED;
  }
  CloseHandle(process);
  return needs;
}

bool Wanted() {
  DWORD on = 0;
  DWORD size = sizeof(on);
  return RegGetValueW(HKEY_CURRENT_USER, kKey, Name().c_str(), RRF_RT_REG_DWORD, nullptr, &on, &size) ==
             ERROR_SUCCESS &&
         on != 0;
}

bool SetWanted(bool on) {
  if (on) {
    const DWORD one = 1;
    return RegSetKeyValueW(HKEY_CURRENT_USER, kKey, Name().c_str(), REG_DWORD, &one, sizeof(one)) == ERROR_SUCCESS;
  }
  const LSTATUS removed = RegDeleteKeyValueW(HKEY_CURRENT_USER, kKey, Name().c_str());
  return removed == ERROR_SUCCESS || removed == ERROR_FILE_NOT_FOUND;
}

bool StartElevated(const std::string& link) {
  const std::wstring exe = ExePath();
  if (exe.empty()) return false;
  std::wstring parameters = L"--as-admin";
  // The link goes along in quotes; one that could end them early is left out (the app just opens).
  if (!link.empty() && link.find('"') == std::string::npos && link.back() != '\\') {
    const int length = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, link.data(), static_cast<int>(link.size()),
                                           nullptr, 0);
    if (length > 0) {
      std::wstring wide(length, L'\0');
      MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, link.data(), static_cast<int>(link.size()), wide.data(),
                          length);
      parameters += L" \"" + wide + L"\"";
    }
  }
  wchar_t folder[MAX_PATH * 4] = {};
  const DWORD folder_length = GetCurrentDirectoryW(ARRAYSIZE(folder), folder);

  SHELLEXECUTEINFOW start = {};
  start.cbSize = sizeof(start);
  // No message box of Windows' own when it doesn't start (the user said no): the app opens as it is instead.
  start.fMask = SEE_MASK_NOASYNC | SEE_MASK_FLAG_NO_UI;
  start.lpVerb = L"runas";
  start.lpFile = exe.c_str();
  start.lpParameters = parameters.c_str();
  start.lpDirectory = folder_length > 0 && folder_length < ARRAYSIZE(folder) ? folder : nullptr;
  start.nShow = SW_SHOWNORMAL;
  return ShellExecuteExW(&start) != 0;
}

void LetNormalAppsReach(HWND window) {
  if (!Elevated()) return;
  ChangeWindowMessageFilterEx(window, WM_COPYDATA, MSGFLT_ALLOW, nullptr);
  ChangeWindowMessageFilterEx(window, RegisterWindowMessageW(L"TaskbarCreated"), MSGFLT_ALLOW, nullptr);
  ChangeWindowMessageFilterEx(window, RegisterWindowMessageW(L"TaskbarButtonCreated"), MSGFLT_ALLOW, nullptr);
}

}  // namespace admin
