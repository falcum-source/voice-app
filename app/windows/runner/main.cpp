#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <charconv>
#include <string>

#include "admin.h"
#include "crash_windows.h"
#include "desktop.h"
#include "flutter_window.h"
#include "links_windows.h"
#include "utils.h"
#include "webrtc_library.h"
#ifdef DESTINOVA_DFN
#include "../../native/app_core.h"
// The WebRTC plugin is a separate DLL. Expose the two block operations
// from the already linked Rust library without adding a DLL dependency.
extern "C" void stereo_add(int32_t*, const int16_t*, size_t);
extern "C" void stereo_finish(int16_t*, const int32_t*, size_t);
extern "C" __declspec(dllexport) void destinova_stereo_add_v1(int32_t* dst, const int16_t* src, size_t n) {
  stereo_add(dst, src, n);
}
extern "C" __declspec(dllexport) void destinova_stereo_finish_v1(int16_t* dst, const int32_t* src, size_t n) {
  stereo_finish(dst, src, n);
}
#endif

namespace {

// Silent setup launches us before its own windows close. Let it finish before taking focus:
// losing activation during startup leaves the Windows acrylic backdrop solid grey.
void WaitForInstaller(const std::string& pid) {
  DWORD id = 0;
  const auto end = pid.data() + pid.size();
  const auto parsed = std::from_chars(pid.data(), end, id);
  if (parsed.ec != std::errc{} || parsed.ptr != end || !id || id == GetCurrentProcessId()) return;
  HANDLE installer = OpenProcess(SYNCHRONIZE, FALSE, id);
  if (!installer) return;  // Already exited, or inaccessible.
  WaitForSingleObject(installer, 5000);  // Still open the app if setup stalls.
  CloseHandle(installer);
}

// Which Windows session this start is in, for the update check at start (main.dart): "--session=<sign-in id>:<boot
// time>". The sign-in id is new each time someone signs in to Windows (also after a shutdown with Fast startup, which
// doesn't restart the clock); the boot time (seconds since 1970, give or take a few) tells a restart apart.
std::string SessionArgument() {
  std::string logon;
  HANDLE token = nullptr;
  if (::OpenProcessToken(::GetCurrentProcess(), TOKEN_QUERY, &token)) {
    TOKEN_STATISTICS statistics = {};
    DWORD size = 0;
    if (::GetTokenInformation(token, TokenStatistics, &statistics, sizeof(statistics), &size)) {
      logon = std::to_string(statistics.AuthenticationId.HighPart) + "-" +
              std::to_string(statistics.AuthenticationId.LowPart);
    }
    ::CloseHandle(token);
  }
  FILETIME now;
  ::GetSystemTimeAsFileTime(&now);
  const unsigned long long since_1601 =
      ((static_cast<unsigned long long>(now.dwHighDateTime) << 32) | now.dwLowDateTime) / 10000000ULL;
  const long long boot = static_cast<long long>(since_1601) - 11644473600LL -
                         static_cast<long long>(::GetTickCount64() / 1000);
  return "--session=" + logon + ":" + std::to_string(boot);
}

// When Windows started this copy of the app, in milliseconds since 1970, for how long it took to open (start_time.dart):
// "--started=<ms>".
std::string StartedArgument() {
  FILETIME created, exited, kernel, user;
  if (!::GetProcessTimes(::GetCurrentProcess(), &created, &exited, &kernel, &user)) return "";
  const unsigned long long since_1601 =
      ((static_cast<unsigned long long>(created.dwHighDateTime) << 32) | created.dwLowDateTime) / 10000ULL;
  return "--started=" + std::to_string(static_cast<long long>(since_1601) - 11644473600000LL);
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Before anything loads the voice plugins: which WebRTC library they get (test apps can carry two).
  PickWebRtcLibrary();
  // A crash from here on is written down, to send at the next start (crash_windows.h).
  crash::Install();

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");
  // Use Flutter's GPU-backed Skia renderer on Windows. The default Impeller
  // compositor keeps 4x multisampled color and depth surfaces for the whole
  // window and bypasses the Skia cache budget in GraphicsCache.
  project.set_impeller_switch(flutter::ImpellerSwitch::Disabled);

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  // Opened again while the app is already open (from the Start menu, the desktop, the taskbar, or with an invite or
  // friend link from the website): the open app comes forward (and takes the link), and this copy closes, so there's
  // only ever one window (see links_windows.h). The app restarting itself passes --restart: it waits for the old copy.
  // So does the copy opened as administrator (--as-admin, see below), for the copy that opened it.
  const std::string link = links::LinkArgument(command_line_arguments);
  bool restarting = false;
  bool opened_as_admin = false;
  // The installer reopening the app after an update (installer.iss), or Windows opening it at sign-in
  // (lib/start_with_windows_io.dart).
  bool automatic_start = false;
  for (auto it = command_line_arguments.begin(); it != command_line_arguments.end();) {
    const bool has_installer = it->rfind("--updated=", 0) == 0;
    if (has_installer || *it == "--updated" || *it == "--startup") {
      if (has_installer) WaitForInstaller(it->substr(sizeof("--updated=") - 1));
      automatic_start = true;
      it = command_line_arguments.erase(it);
    } else if (*it == "--restart" || *it == "--as-admin") {
      restarting = true;
      if (*it == "--as-admin") opened_as_admin = true;
      it = command_line_arguments.erase(it);
    } else {
      ++it;
    }
  }
  if (links::HandOverToRunningApp(link, restarting)) {
    SetWebRtcLibraryStarting(false);
    ::CoUninitialize();
    return EXIT_SUCCESS;
  }
  // "Run as administrator" is on in Settings and this copy isn't: it opens itself again as administrator (Windows
  // asks for permission) and closes. Only once this copy is the one that stays (after the hand-over above, so opening
  // the app again or a link never asks). If the user says no, the app opens as it is.
  if (!opened_as_admin && admin::Wanted() && !admin::Elevated() && admin::CanElevate()) {
    SetWebRtcLibraryStarting(false);  // the copy opened as administrator picks the library itself
    if (admin::StartElevated(link)) {
      ::CoUninitialize();
      return EXIT_SUCCESS;
    }
    SetWebRtcLibraryStarting(true);
  }
  links::Keep(link);
  command_line_arguments.push_back(SessionArgument());
  const std::string started = StartedArgument();
  if (!started.empty()) command_line_arguments.push_back(started);

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  // Opened by the installer, by Windows at sign-in or by the app itself, not by a click: Windows wouldn't put it in front by itself.
  if (automatic_start || restarting) window.ComeForwardOnFirstShow();
  // Keep the first frame compact, even if the main window was maximised.
  if (!window.CreateAt(L"Destinova", desktop::DefaultPlacement(356, 372), false)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }
  // Quitting (window_manager's destroy only ends this loop; the window and the engine are taken down from here).
  crash::Exiting();

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
