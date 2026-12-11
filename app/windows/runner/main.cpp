#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include "admin.h"
#include "crash_windows.h"
#include "desktop.h"
#include "flutter_window.h"
#include "links_windows.h"
#include "utils.h"
#include "webrtc_library.h"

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

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  // Opened again while the app is already open (from the Start menu, the desktop, the taskbar, or with an invite or
  // friend link from the website): the open app comes forward (and takes the link), and this copy closes, so there's
  // only ever one window (see links_windows.h). The app restarting itself passes --restart: it waits for the old copy.
  // So does the copy opened as administrator (--as-admin, see below), for the copy that opened it.
  const std::string link = links::LinkArgument(command_line_arguments);
  bool restarting = false;
  bool opened_as_admin = false;
  for (auto it = command_line_arguments.begin(); it != command_line_arguments.end();) {
    if (*it == "--restart" || *it == "--as-admin") {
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

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  // Where you left it last time (and maximised if it was); the first time, centred on the main screen.
  RECT bounds;
  bool maximized = false;
  if (!desktop::SavedPlacement(&bounds, &maximized)) bounds = desktop::DefaultPlacement();
  if (!window.CreateAt(L"Destinova", bounds, maximized)) {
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
