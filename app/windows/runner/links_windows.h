#ifndef RUNNER_LINKS_WINDOWS_H_
#define RUNNER_LINKS_WINDOWS_H_

#include <flutter/binary_messenger.h>
#include <windows.h>

#include <string>
#include <vector>

// Invite and friend links opened from a browser: the website sends them to destinova://invite/CODE or
// destinova://add/CODE (destinova-test:// for the test app), which the installer registers (installer.iss). They go
// to the app (lib/incoming_links.dart) on the "destinova/links" channel. When the app is already open, the new copy
// Windows starts hands the link to it and closes, so there's still one window. The same goes for opening the app
// again from the Start menu, the desktop or the taskbar: the open window comes forward.
namespace links {

// The destinova:// (or destinova-test://) link among the app's command-line arguments, or "".
std::string LinkArgument(const std::vector<std::string>& arguments);

// One copy of the app at a time (per destinova.exe, so the test app and the normal app each have their own). When
// this app is already open, it's brought forward and given |link| (if any), and true is returned: this copy closes.
// False when this is the only copy, which then holds the claim until it exits. |restarting|: the app restarting
// itself (the WebRTC library choice): waits for the old copy to close instead of handing over to it.
bool HandOverToRunningApp(const std::string& link, bool restarting);

// The link the app was started with, kept until the app asks for it.
void Keep(const std::string& link);

// The "destinova/links" channel: "take" answers the link waiting (or null); after it, new links are sent as "link".
void Start(flutter::BinaryMessenger* messenger);
void Stop();

// A link or a "show" from HandOverToRunningApp (WM_COPYDATA): the link given to the app, and |window| brought
// forward. True when it was one, with |answer| to return from the message.
bool Received(HWND window, LPARAM lparam, LRESULT* answer);

}  // namespace links

#endif  // RUNNER_LINKS_WINDOWS_H_
