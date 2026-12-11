#ifndef RUNNER_CRASH_WINDOWS_H_
#define RUNNER_CRASH_WINDOWS_H_

#include <flutter/binary_messenger.h>
#include <windows.h>

// Why the Windows app last closed unexpectedly, as Android has it (lib/crash_reports.dart): a crash writes what
// happened (the exception, the module and place it happened in, the thread and its call stack, and whether a stream
// was full screen) to a file in %LOCALAPPDATA%\Destinova\crashes\. At the next start the app asks for the new ones
// on the "destinova/crashes" channel ("since"), sends them to the server and shows them with "Copy report".
// Crashes that skip the app's own handler (a "fail fast" from a library) are taken from Windows' own crash records
// (Windows Error Reporting), with less in them. A freeze (the window not drawn, or not answering, for 8 seconds)
// is written the same way, with every thread's call stack, and so are Windows' records of the app not responding.
namespace crash {

// First thing in wWinMain, after PickWebRtcLibrary (the report names the library that ran).
void Install();

// The "destinova/crashes" channel.
void Start(flutter::BinaryMessenger* messenger);
void Stop();

// The message loop has ended (main.cpp): the app is closing. No more freeze checks (nothing answers the window from
// here on, and shutting down can take a few seconds), and a crash from here on is marked as while closing: sent to
// the server, but not shown as "closed unexpectedly" at the next start.
void Exiting();

// Watches for |window| freezing (crash_windows.cpp, "Freezes"); call once it's made.
void Watch(HWND window);

// What the app was doing, for the report: a stream or camera watched full screen.
void SetFullScreen(bool on);

}  // namespace crash

#endif  // RUNNER_CRASH_WINDOWS_H_
