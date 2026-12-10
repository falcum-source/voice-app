#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include "desktop.h"
#include "flutter_window.h"
#include "links_windows.h"
#include "utils.h"
#include "webrtc_library.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Before anything loads the voice plugins: which WebRTC library they get (test apps can carry two).
  PickWebRtcLibrary();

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

  // Opened with an invite or friend link (destinova://…, from the website) while the app is already open: the open
  // app takes it and comes forward, and this copy closes (see links_windows.h).
  const std::string link = links::LinkArgument(command_line_arguments);
  if (!link.empty() && links::PassToRunningApp(link)) {
    ::CoUninitialize();
    return EXIT_SUCCESS;
  }
  // Started again while it's open (maybe hidden in the tray): the open app comes forward and this copy closes.
  if (link.empty() && links::ShowRunningApp()) {
    ::CoUninitialize();
    return EXIT_SUCCESS;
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

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
