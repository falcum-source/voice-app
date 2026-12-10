#include "crash_windows.h"

// clang-format off
#include <windows.h>
#include <dbghelp.h>
// clang-format on
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <algorithm>
#include <csignal>
#include <cstdarg>
#include <cstdio>
#include <cstdlib>
#include <functional>
#include <memory>
#include <string>
#include <vector>

namespace crash {
namespace {

constexpr int64_t kKeepMs = 14LL * 24 * 3600 * 1000;  // reports older than two weeks are deleted
constexpr size_t kMostSent = 5;                        // the server takes five at a time

std::wstring folder;                // %LOCALAPPDATA%\Destinova\crashes\<this install>\ (with the backslash)
std::wstring exe_path;              // this destinova.exe, to find Windows' records of its crashes
char library[64] = "usual";         // the WebRTC library that ran (webrtc_library.h)
DWORD main_thread = 0;
volatile LONG full_screen = 0;
volatile LONG crashing = 0;
LPTOP_LEVEL_EXCEPTION_FILTER previous = nullptr;
std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel;

int64_t UnixMs(const FILETIME& time) {
  ULARGE_INTEGER t;
  t.LowPart = time.dwLowDateTime;
  t.HighPart = time.dwHighDateTime;
  return static_cast<int64_t>((t.QuadPart - 116444736000000000ULL) / 10000ULL);
}

int64_t NowMs() {
  FILETIME now;
  GetSystemTimeAsFileTime(&now);
  return UnixMs(now);
}

std::string Utf8(const wchar_t* text) {
  if (!text || !*text) return {};
  const int size = WideCharToMultiByte(CP_UTF8, 0, text, -1, nullptr, 0, nullptr, nullptr);
  if (size <= 1) return {};
  std::string out(static_cast<size_t>(size - 1), '\0');
  WideCharToMultiByte(CP_UTF8, 0, text, -1, out.data(), size, nullptr, nullptr);
  return out;
}

// ---------- Writing a report (in the crashing process: a fixed buffer, no more than needed) ----------

char report[24000];
size_t used = 0;

void Add(const char* format, ...) {
  if (used >= sizeof(report) - 1) return;
  va_list args;
  va_start(args, format);
  const int n = vsnprintf(report + used, sizeof(report) - used, format, args);
  va_end(args);
  if (n > 0) used = (std::min)(used + static_cast<size_t>(n), sizeof(report) - 1);
}

// "libwebrtc.dll+0x1a2b3c (SomeFunction+0x12)" for an address in the process.
void AddPlace(HANDLE process, DWORD64 address) {
  HMODULE module = nullptr;
  wchar_t path[MAX_PATH] = {};
  if (GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                         reinterpret_cast<LPCWSTR>(address), &module) &&
      GetModuleFileNameW(module, path, MAX_PATH)) {
    const wchar_t* name = wcsrchr(path, L'\\');
    Add("%s+0x%llx", Utf8(name ? name + 1 : path).c_str(),
        static_cast<unsigned long long>(address - reinterpret_cast<DWORD64>(module)));
  } else {
    Add("0x%llx", static_cast<unsigned long long>(address));
  }
  alignas(SYMBOL_INFO) char storage[sizeof(SYMBOL_INFO) + 256] = {};
  auto* symbol = reinterpret_cast<SYMBOL_INFO*>(storage);
  symbol->SizeOfStruct = sizeof(SYMBOL_INFO);
  symbol->MaxNameLen = 255;
  DWORD64 offset = 0;
  if (SymFromAddr(process, address, &offset, symbol)) {
    Add(" (%s+0x%llx)", symbol->Name, static_cast<unsigned long long>(offset));
  }
}

const char* CodeName(DWORD code) {
  switch (code) {
    case EXCEPTION_ACCESS_VIOLATION: return "ACCESS_VIOLATION";
    case EXCEPTION_STACK_OVERFLOW: return "STACK_OVERFLOW";
    case 0xC0000409: return "FAIL_FAST";
    case 0xC0000374: return "HEAP_CORRUPTION";
    case EXCEPTION_ILLEGAL_INSTRUCTION: return "ILLEGAL_INSTRUCTION";
    case EXCEPTION_INT_DIVIDE_BY_ZERO: return "DIVIDE_BY_ZERO";
    case EXCEPTION_BREAKPOINT: return "BREAKPOINT";
    case EXCEPTION_IN_PAGE_ERROR: return "IN_PAGE_ERROR";
    case 0xE06D7363: return "CPP_EXCEPTION";
    case 0x40000015: return "ABORT";
    default: return "EXCEPTION";
  }
}

void ThreadName(DWORD thread_id, char* out, size_t size) {
  out[0] = 0;
  using GetThreadDescriptionFn = HRESULT(WINAPI*)(HANDLE, PWSTR*);
  static const auto get = reinterpret_cast<GetThreadDescriptionFn>(
      GetProcAddress(GetModuleHandleW(L"kernel32.dll"), "GetThreadDescription"));
  PWSTR name = nullptr;
  if (get && SUCCEEDED(get(GetCurrentThread(), &name)) && name) {
    snprintf(out, size, "%s", Utf8(name).c_str());
    LocalFree(name);
  }
  if (!out[0] && thread_id == main_thread) snprintf(out, size, "main");
}

void Write(EXCEPTION_POINTERS* info) {
  if (folder.empty()) return;
  const HANDLE process = GetCurrentProcess();
  const DWORD thread_id = GetCurrentThreadId();
  const EXCEPTION_RECORD& record = *info->ExceptionRecord;
  const DWORD64 address = reinterpret_cast<DWORD64>(record.ExceptionAddress);
  SymRefreshModuleList(process);  // the plugins and the WebRTC library load after Install

  char thread[128];
  ThreadName(thread_id, thread, sizeof(thread));
  const int64_t at = NowMs();

  used = 0;
  Add("at=%lld\nreason=%s\ndescription=", static_cast<long long>(at), CodeName(record.ExceptionCode));
  // One line: what, where, on which thread.
  if (record.ExceptionCode == EXCEPTION_ACCESS_VIOLATION && record.NumberParameters >= 2) {
    const ULONG_PTR kind = record.ExceptionInformation[0];
    Add("Access violation %s 0x%llx in ", kind == 0 ? "reading" : kind == 1 ? "writing" : "executing",
        static_cast<unsigned long long>(record.ExceptionInformation[1]));
  } else {
    Add("Exception 0x%08lx in ", record.ExceptionCode);
  }
  AddPlace(process, address);
  Add(", thread %s\n", thread[0] ? thread : "unnamed");

  Add("Exception: 0x%08lx (%s)\nAt: ", record.ExceptionCode, CodeName(record.ExceptionCode));
  AddPlace(process, address);
  Add("\nThread: %lu %s\nWatching full screen: %s\nWebRTC library: %s\nStack:\n", thread_id,
      thread[0] ? thread : "(unnamed)", full_screen ? "yes" : "no", library);

  if (record.ExceptionCode != EXCEPTION_STACK_OVERFLOW) {
    CONTEXT context = *info->ContextRecord;
    STACKFRAME64 frame = {};
#if defined(_M_ARM64)
    const DWORD machine = IMAGE_FILE_MACHINE_ARM64;
    frame.AddrPC.Offset = context.Pc;
    frame.AddrFrame.Offset = context.Fp;
    frame.AddrStack.Offset = context.Sp;
#else
    const DWORD machine = IMAGE_FILE_MACHINE_AMD64;
    frame.AddrPC.Offset = context.Rip;
    frame.AddrFrame.Offset = context.Rbp;
    frame.AddrStack.Offset = context.Rsp;
#endif
    frame.AddrPC.Mode = frame.AddrFrame.Mode = frame.AddrStack.Mode = AddrModeFlat;
    for (int i = 0; i < 40; i++) {
      if (!StackWalk64(machine, process, GetCurrentThread(), &frame, &context, nullptr, SymFunctionTableAccess64,
                       SymGetModuleBase64, nullptr) ||
          frame.AddrPC.Offset == 0) {
        break;
      }
      Add("%2d ", i);
      AddPlace(process, frame.AddrPC.Offset);
      Add("\n");
    }
  }

  wchar_t name[64];
  swprintf(name, 64, L"crash-%lld.txt", static_cast<long long>(at));
  const HANDLE file = CreateFileW((folder + name).c_str(), GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS,
                                  FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) return;
  DWORD written = 0;
  WriteFile(file, report, static_cast<DWORD>(used), &written, nullptr);
  CloseHandle(file);
}

LONG WINAPI Filter(EXCEPTION_POINTERS* info) {
  if (InterlockedExchange(&crashing, 1) == 0) Write(info);
  return previous ? previous(info) : EXCEPTION_CONTINUE_SEARCH;
}

// abort() (a failed check in a library): written like a crash, from here.
void OnAbort(int) {
  if (InterlockedExchange(&crashing, 1) != 0) return;
  CONTEXT context = {};
  RtlCaptureContext(&context);
  EXCEPTION_RECORD record = {};
  record.ExceptionCode = 0x40000015;  // STATUS_FATAL_APP_EXIT
#if defined(_M_ARM64)
  record.ExceptionAddress = reinterpret_cast<PVOID>(context.Pc);
#else
  record.ExceptionAddress = reinterpret_cast<PVOID>(context.Rip);
#endif
  EXCEPTION_POINTERS info = {&record, &context};
  Write(&info);
}

// ---------- Reading them at the next start ----------

struct Found {
  int64_t at = 0;
  std::string reason, description, trace;
};

std::string ReadFileText(const std::wstring& path) {
  std::string text;
  const HANDLE file = CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr,
                                  OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) return text;
  LARGE_INTEGER size = {};
  if (GetFileSizeEx(file, &size) && size.QuadPart > 0 && size.QuadPart < 1 << 20) {
    text.resize(static_cast<size_t>(size.QuadPart));
    DWORD read = 0;
    ReadFile(file, text.data(), static_cast<DWORD>(text.size()), &read, nullptr);
    text.resize(read);
  }
  CloseHandle(file);
  return text;
}

// The app's own reports (and old ones deleted).
void OwnReports(int64_t since, std::vector<Found>* out) {
  WIN32_FIND_DATAW data;
  const HANDLE find = FindFirstFileW((folder + L"crash-*.txt").c_str(), &data);
  if (find == INVALID_HANDLE_VALUE) return;
  const int64_t now = NowMs();
  do {
    const std::wstring path = folder + data.cFileName;
    const int64_t at = _wtoi64(data.cFileName + 6);
    if (at < now - kKeepMs) {
      DeleteFileW(path.c_str());
      continue;
    }
    if (at <= since) continue;
    const std::string text = ReadFileText(path);
    Found f;
    f.at = at;
    size_t pos = 0;
    // "at=", "reason=" and "description=" lines, then the rest.
    for (int line = 0; line < 3 && pos < text.size(); line++) {
      const size_t end = (std::min)(text.find('\n', pos), text.size());
      const std::string l = text.substr(pos, end - pos);
      if (l.rfind("reason=", 0) == 0) f.reason = l.substr(7);
      if (l.rfind("description=", 0) == 0) f.description = l.substr(12);
      pos = end + 1;
    }
    if (pos < text.size()) f.trace = text.substr(pos);
    out->push_back(std::move(f));
  } while (FindNextFileW(find, &data));
  FindClose(find);
}

// Windows' own records of this destinova.exe crashing (Windows Error Reporting), for crashes the app's handler
// didn't see. A Report.wer file is UTF-16 "key=value" lines.
void WindowsReports(int64_t since, std::vector<Found>* out) {
  std::vector<std::wstring> roots;
  wchar_t base[MAX_PATH];
  if (GetEnvironmentVariableW(L"LOCALAPPDATA", base, MAX_PATH)) roots.push_back(std::wstring(base) + L"\\Microsoft\\Windows\\WER\\");
  if (GetEnvironmentVariableW(L"ProgramData", base, MAX_PATH)) roots.push_back(std::wstring(base) + L"\\Microsoft\\Windows\\WER\\");
  const size_t slash = exe_path.find_last_of(L'\\');
  const std::wstring exe_name = slash == std::wstring::npos ? exe_path : exe_path.substr(slash + 1);
  const size_t own = out->size();
  for (const auto& root : roots) {
    for (const wchar_t* kind : {L"ReportArchive\\", L"ReportQueue\\"}) {
      const std::wstring dir = root + kind;
      WIN32_FIND_DATAW data;
      const HANDLE find = FindFirstFileW((dir + L"AppCrash_" + exe_name + L"*").c_str(), &data);
      if (find == INVALID_HANDLE_VALUE) continue;
      do {
        if (!(data.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY)) continue;
        if (UnixMs(data.ftLastWriteTime) <= since) continue;
        const std::string raw = ReadFileText(dir + data.cFileName + L"\\Report.wer");
        if (raw.size() < 4) continue;
        std::wstring text(reinterpret_cast<const wchar_t*>(raw.data()), raw.size() / sizeof(wchar_t));
        std::wstring app_path, sig_name[16];
        std::string sig_value[16];
        int64_t at = 0;
        size_t pos = 0;
        while (pos < text.size()) {
          size_t end = text.find(L'\n', pos);
          if (end == std::wstring::npos) end = text.size();
          std::wstring line = text.substr(pos, end - pos);
          pos = end + 1;
          if (!line.empty() && line.back() == L'\r') line.pop_back();
          if (!line.empty() && line.front() == 0xFEFF) line.erase(0, 1);
          const size_t eq = line.find(L'=');
          if (eq == std::wstring::npos) continue;
          const std::wstring key = line.substr(0, eq), value = line.substr(eq + 1);
          if (key == L"AppPath") app_path = value;
          if (key == L"EventTime") {
            const unsigned long long t = _wcstoui64(value.c_str(), nullptr, 10);
            at = UnixMs(FILETIME{static_cast<DWORD>(t), static_cast<DWORD>(t >> 32)});
          }
          int i = -1;
          if (swscanf_s(key.c_str(), L"Sig[%d].", &i) == 1 && i >= 0 && i < 16) {
            if (key.find(L".Name") != std::wstring::npos) sig_name[i] = value;
            if (key.find(L".Value") != std::wstring::npos) sig_value[i] = Utf8(value.c_str());
          }
        }
        if (at <= since || _wcsicmp(app_path.c_str(), exe_path.c_str()) != 0) continue;
        // Already in the app's own report (written moments before Windows' record).
        bool seen = false;
        for (size_t k = 0; k < own; k++) seen = seen || ((*out)[k].at > at - 120000 && (*out)[k].at < at + 120000);
        if (seen) continue;
        Found f;
        f.at = at;
        std::string module, offset, code;
        for (int k = 0; k < 16; k++) {
          if (sig_name[k].empty()) continue;
          f.trace += Utf8(sig_name[k].c_str()) + ": " + sig_value[k] + "\n";
          if (sig_name[k] == L"Fault Module Name") module = sig_value[k];
          if (sig_name[k] == L"Exception Offset") offset = sig_value[k];
          if (sig_name[k] == L"Exception Code") code = sig_value[k];
        }
        f.trace = "From Windows' crash record (no call stack).\n" + f.trace;
        f.reason = "WER " + (code.empty() ? std::string("crash") : "0x" + code);
        f.description = "Exception 0x" + code + " in " + module + "+0x" + offset + " (Windows' record)";
        out->push_back(std::move(f));
      } while (FindNextFileW(find, &data));
      FindClose(find);
    }
  }
}

std::string RegistryText(HKEY root, const wchar_t* key, const wchar_t* value) {
  wchar_t text[256] = {};
  DWORD size = sizeof(text);
  if (RegGetValueW(root, key, value, RRF_RT_REG_SZ, nullptr, text, &size) != ERROR_SUCCESS) return {};
  return Utf8(text);
}

std::string Device() {
  std::string cpu = RegistryText(HKEY_LOCAL_MACHINE, L"HARDWARE\\DESCRIPTION\\System\\CentralProcessor\\0",
                                 L"ProcessorNameString");
  while (!cpu.empty() && cpu.back() == ' ') cpu.pop_back();
  DISPLAY_DEVICEW display = {sizeof(display)};
  std::string gpu;
  for (DWORD i = 0; EnumDisplayDevicesW(nullptr, i, &display, 0); i++) {
    if (display.StateFlags & DISPLAY_DEVICE_PRIMARY_DEVICE) {
      gpu = Utf8(display.DeviceString);
      break;
    }
  }
  return cpu + (gpu.empty() ? "" : ", " + gpu);
}

std::string Os() {
  using RtlGetVersionFn = LONG(WINAPI*)(OSVERSIONINFOW*);
  const auto get = reinterpret_cast<RtlGetVersionFn>(GetProcAddress(GetModuleHandleW(L"ntdll.dll"), "RtlGetVersion"));
  OSVERSIONINFOW version = {sizeof(version)};
  char text[96] = "Windows";
  if (get && get(&version) == 0) {
    snprintf(text, sizeof(text), "Windows %s (build %lu)", version.dwBuildNumber >= 22000 ? "11" : "10",
             version.dwBuildNumber);
  }
  const std::string display = RegistryText(HKEY_LOCAL_MACHINE, L"SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion",
                                           L"DisplayVersion");
  return display.empty() ? text : std::string(text) + " " + display;
}

}  // namespace

void Install() {
  main_thread = GetCurrentThreadId();
  char chosen[64];
  const DWORD length = GetEnvironmentVariableA("DESTINOVA_WEBRTC", chosen, sizeof(chosen));
  if (length > 0 && length < sizeof(chosen)) snprintf(library, sizeof(library), "%s", chosen);
  wchar_t path[MAX_PATH];
  if (GetModuleFileNameW(nullptr, path, MAX_PATH)) exe_path = path;
  wchar_t local[MAX_PATH];
  if (GetEnvironmentVariableW(L"LOCALAPPDATA", local, MAX_PATH)) {
    // One folder per install (the test app and the normal app each have their own).
    wchar_t id[32];
    swprintf(id, 32, L"%016llx", static_cast<unsigned long long>(std::hash<std::wstring>{}(exe_path)));
    std::wstring dir = std::wstring(local) + L"\\Destinova";
    CreateDirectoryW(dir.c_str(), nullptr);
    dir += L"\\crashes";
    CreateDirectoryW(dir.c_str(), nullptr);
    dir += std::wstring(L"\\") + id;
    CreateDirectoryW(dir.c_str(), nullptr);
    folder = dir + L"\\";
  }
  // Symbols: the DLLs' own exported names (no symbol files), loaded only when a crash asks for them.
  SymSetOptions(SYMOPT_UNDNAME | SYMOPT_DEFERRED_LOADS | SYMOPT_NO_PROMPTS | SYMOPT_FAIL_CRITICAL_ERRORS);
  SymInitializeW(GetCurrentProcess(), nullptr, TRUE);
  previous = SetUnhandledExceptionFilter(Filter);
  signal(SIGABRT, OnAbort);
}

void Start(flutter::BinaryMessenger* messenger) {
  // Again, in case a plugin set its own since Install (theirs is still called after ours).
  const LPTOP_LEVEL_EXCEPTION_FILTER current = SetUnhandledExceptionFilter(Filter);
  if (current != Filter) previous = current;
  channel = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "destinova/crashes", &flutter::StandardMethodCodec::GetInstance());
  channel->SetMethodCallHandler(
      [](const flutter::MethodCall<flutter::EncodableValue>& call,
         std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        if (call.method_name() != "since") {
          result->NotImplemented();
          return;
        }
        int64_t since = 0;
        if (const auto* args = std::get_if<flutter::EncodableMap>(call.arguments())) {
          const auto found = args->find(flutter::EncodableValue("since"));
          if (found != args->end()) since = found->second.LongValue();
        }
        std::vector<Found> reports;
        OwnReports(since, &reports);
        WindowsReports(since, &reports);
        std::sort(reports.begin(), reports.end(), [](const Found& a, const Found& b) { return a.at > b.at; });
        if (reports.size() > kMostSent) reports.resize(kMostSent);
        flutter::EncodableList list;
        for (const auto& r : reports) {
          list.push_back(flutter::EncodableValue(flutter::EncodableMap{
              {flutter::EncodableValue("at"), flutter::EncodableValue(r.at)},
              {flutter::EncodableValue("reason"), flutter::EncodableValue(r.reason)},
              {flutter::EncodableValue("description"), flutter::EncodableValue(r.description)},
              {flutter::EncodableValue("trace"), flutter::EncodableValue(r.trace)},
          }));
        }
        result->Success(flutter::EncodableValue(flutter::EncodableMap{
            {flutter::EncodableValue("reports"), flutter::EncodableValue(list)},
            {flutter::EncodableValue("device"), flutter::EncodableValue(Device())},
            {flutter::EncodableValue("os"), flutter::EncodableValue(Os())},
        }));
      });
}

void Stop() { channel = nullptr; }

void SetFullScreen(bool on) { InterlockedExchange(&full_screen, on ? 1 : 0); }

}  // namespace crash
