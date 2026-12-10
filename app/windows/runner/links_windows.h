#ifndef RUNNER_LINKS_WINDOWS_H_
#define RUNNER_LINKS_WINDOWS_H_

#include <flutter/binary_messenger.h>
#include <windows.h>

#include <string>
#include <vector>

// Invite and friend links opened from a browser: the website sends them to destinova://invite/CODE or
// destinova://add/CODE (destinova-test:// for the test app), which the installer registers (installer.iss). They go
// to the app (lib/incoming_links.dart) on the "destinova/links" channel. When the app is already open, the new copy
// Windows starts hands the link to it and closes, so there's still one window.
namespace links {

// The destinova:// (or destinova-test://) link among the app's command-line arguments, or "".
std::string LinkArgument(const std::vector<std::string>& arguments);

// Hands |link| to this app (the same destinova.exe) when it's already open, and brings it forward. False when it
// isn't open (or didn't take it).
bool PassToRunningApp(const std::string& link);

// Brings this app (the same destinova.exe) forward when it's already open, maybe hidden in the tray. False when it
// isn't open (or is closing): then this copy opens as usual.
bool ShowRunningApp();

// The link the app was started with, kept until the app asks for it.
void Keep(const std::string& link);

// The "destinova/links" channel: "take" answers the link waiting (or null); after it, new links are sent as "link".
void Start(flutter::BinaryMessenger* messenger);
void Stop();

// A link from PassToRunningApp (WM_COPYDATA): given to the app, and |window| brought forward. True when it was one.
bool Received(HWND window, LPARAM lparam);

}  // namespace links

#endif  // RUNNER_LINKS_WINDOWS_H_
