// The portable UxPlay process calls this subset of the DNS-SD ABI via dnssd.dll.
// Use Windows 10's own mDNS publisher, so no Bonjour service needs installing.
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <winsock2.h>
#include <windows.h>
#include <windns.h>
#include <algorithm>
#include <cstdio>
#include <cstring>
#include <map>
#include <string>
#include <vector>

#include "airplay_controls.h"
#define API extern "C" __declspec(dllexport)
namespace {
struct Text {
  std::map<std::string, std::string> values;
  std::vector<unsigned char> bytes;
};
// UxPlay requests ASCII-only names and TXT values.
std::wstring Wide(const std::string& s) { return {s.begin(), s.end()}; }

struct Registration {
  DNS_SERVICE_REGISTER_REQUEST request{};
  HANDLE done = CreateEventW(nullptr, FALSE, FALSE, nullptr);
  DWORD result = ERROR_GEN_FAILURE;
  ~Registration() {
    if (request.pServiceInstance) DnsServiceFreeInstance(request.pServiceInstance);
    if (done) CloseHandle(done);
  }
  static void WINAPI Complete(DWORD result, void* context, PDNS_SERVICE_INSTANCE) {
    auto* self = static_cast<Registration*>(context);
    self->result = result;
    SetEvent(self->done);
  }
  bool Publish(bool start) {
    DWORD code = start ? DnsServiceRegister(&request, nullptr)
                       : DnsServiceDeRegister(&request, nullptr);
    if (code != DNS_REQUEST_PENDING) return code == ERROR_SUCCESS;
    // Never let an outstanding Windows callback outlive its context.
    if (WaitForSingleObject(done, 15000) != WAIT_OBJECT_0) ExitProcess(3);
    return result == ERROR_SUCCESS;
  }
};

// The D3D11 sink creates its own resizable top-level window on the first frame.
// Handle only that window, once per connection, without polling or copying frames.
void CALLBACK OnVideoShown(HWINEVENTHOOK, DWORD, HWND hwnd, LONG object, LONG child, DWORD, DWORD) {
  if (!hwnd || object != OBJID_WINDOW || child != 0 ||
      GetAncestor(hwnd, GA_ROOT) != hwnd) return;
  wchar_t name[64]{};
  if (!GetClassNameW(hwnd, name, 64) || lstrcmpW(name, L"GSTD3D11") != 0) return;
  if (GetPropW(hwnd, L"DestinovaMirror")) return;
  if (IsIconic(hwnd) || IsZoomed(hwnd)) {
    SetPropW(hwnd, L"DestinovaMirror", reinterpret_cast<HANDLE>(1));
    air_controls::Attach(hwnd);
    return;
  }
  RECT bounds{};
  MONITORINFO monitor{};
  monitor.cbSize = sizeof(monitor);
  if (!GetWindowRect(hwnd, &bounds) ||
      !GetMonitorInfoW(MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST), &monitor)) return;
  SetPropW(hwnd, L"DestinovaMirror", reinterpret_cast<HANDLE>(1));
  SetWindowTextW(hwnd, L"Destinova - AirPlay");
  const auto& area = monitor.rcWork;
  const int width = area.right - area.left, height = area.bottom - area.top;
  int w = bounds.right - bounds.left, h = bounds.bottom - bounds.top;
  if (w <= 0 || h <= 0) { w = 960; h = 540; }
  const double scale = std::min({1.0, 0.85 * width / w, 0.85 * height / h});
  w = static_cast<int>(w * scale);
  h = static_cast<int>(h * scale);
  SetWindowPos(hwnd, HWND_TOP, area.left + (width - w) / 2, area.top + (height - h) / 2,
               w, h, SWP_SHOWWINDOW | SWP_ASYNCWINDOWPOS);
  SetForegroundWindow(hwnd);
  air_controls::Attach(hwnd);
}

DWORD WINAPI WatchVideoWindows(void*) {
  const auto hook = SetWinEventHook(EVENT_OBJECT_SHOW, EVENT_OBJECT_SHOW, nullptr,
                                   OnVideoShown, GetCurrentProcessId(), 0, WINEVENT_OUTOFCONTEXT);
  if (!hook) return 1; // GStreamer still opens its normal video window.
  MSG message{};
  while (GetMessageW(&message, nullptr, 0, 0) > 0) {
    TranslateMessage(&message);
    DispatchMessageW(&message);
  }
  UnhookWinEvent(hook);
  return 0;
}

// Destinova owns the only write end. Closing its window or exiting unexpectedly
// closes the pipe too. This thread belongs only to the optional receiver.
DWORD WINAPI WatchParent(void*) {
  char byte;
  DWORD read;
  ReadFile(GetStdHandle(STD_INPUT_HANDLE), &byte, 1, &read, nullptr);
  air_controls::Clips().Reset(true);
  ExitProcess(0);
}
}  // namespace

API void WINAPI TXTRecordCreate(Text** ref, unsigned short, void*) { *ref = new Text; }
API void WINAPI TXTRecordDeallocate(Text** ref) { delete *ref; *ref = nullptr; }
API int WINAPI TXTRecordSetValue(Text** ref, const char* key, unsigned char n, const void* value) {
  if (!key || !value || strlen(key) + 1 + n > 255) return -65540;
  auto& t = **ref;
  t.values[key] = std::string(static_cast<const char*>(value), n);
  t.bytes.clear();
  for (const auto& pair : t.values) {
    auto field = pair.first + "=" + pair.second;
    t.bytes.push_back(static_cast<unsigned char>(field.size()));
    t.bytes.insert(t.bytes.end(), field.begin(), field.end());
  }
  return 0;
}
API unsigned short WINAPI TXTRecordGetLength(Text** ref) {
  return static_cast<unsigned short>((*ref)->bytes.size());
}
API const void* WINAPI TXTRecordGetBytesPtr(Text** ref) { return (*ref)->bytes.data(); }

API int WINAPI DNSServiceRegister(Registration** out, DWORD, DWORD, const char* name,
    const char* type, const char*, const char*, unsigned short port, unsigned short size,
    const unsigned char* bytes, void*, void*) {
  *out = nullptr;
  std::vector<std::wstring> keys, values;
  for (size_t i = 0; i < size;) {
    unsigned n = bytes[i++];
    if (i + n > size) return -65540;
    std::string field(reinterpret_cast<const char*>(bytes + i), n);
    i += n;
    auto eq = field.find('=');
    if (eq == std::string::npos) return -65540;
    keys.push_back(Wide(field.substr(0, eq)));
    values.push_back(Wide(field.substr(eq + 1)));
  }
  std::vector<PCWSTR> k, v;
  for (auto& key : keys) k.push_back(key.c_str());
  for (auto& value : values) v.push_back(value.c_str());
  wchar_t host[256]{};
  DWORD length = 256;
  if (!GetComputerNameExW(ComputerNameDnsHostname, host, &length)) return -65537;
  auto service = Wide(name) + L"." + Wide(type) + L".local";
  auto hostname = std::wstring(host) + L".local";
  auto* r = new Registration;
  r->request.Version = DNS_QUERY_REQUEST_VERSION1;
  r->request.pServiceInstance = DnsServiceConstructInstance(service.c_str(), hostname.c_str(),
      nullptr, nullptr, ntohs(port), 0, 0, static_cast<DWORD>(k.size()), k.data(), v.data());
  r->request.pRegisterCompletionCallback = Registration::Complete;
  r->request.pQueryContext = r;
  if (!r->done || !r->request.pServiceInstance || !r->Publish(true)) {
    delete r;
    return -65537;
  }
  *out = r;
  if (strcmp(type, "_airplay._tcp") == 0) {
    // UxPlay can unload and reload discovery on reconnect. Keep the watchdog code mapped.
    HMODULE module;
    if (!GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_PIN | GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS,
        reinterpret_cast<LPCWSTR>(&WatchParent), &module)) ExitProcess(4);
    static HANDLE watcher = CreateThread(nullptr, 0, WatchParent, nullptr, 0, nullptr);
    if (!watcher) ExitProcess(4);
    air_controls::Install();
    static HANDLE windows = CreateThread(nullptr, 0, WatchVideoWindows, nullptr, 0, nullptr);
    (void)windows;
    fprintf(stderr, "DESTINOVA_AIRPLAY_READY\n");
    fflush(stderr);
  }
  return 0;
}
API void WINAPI DNSServiceRefDeallocate(Registration* r) {
  if (r) r->Publish(false);
  delete r;
}
