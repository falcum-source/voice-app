#ifndef RUNNER_ADMIN_H_
#define RUNNER_ADMIN_H_

#include <windows.h>

#include <string>

// "Run as administrator" (Settings, Windows app): Windows doesn't show a normal app the keys pressed in a game that
// runs as administrator, so push to talk and the shortcuts only work there when the app runs as administrator too.
// With the setting on, a copy started the normal way (Start menu, taskbar, when Windows starts, after an update)
// opens itself again as administrator (Windows asks for permission: its "User Account Control" prompt) and closes.
// The setting is kept in the registry (HKCU\Software\Destinova\Administrator), for each installed copy of the app, so
// it's known before Flutter starts.
namespace admin {

// Whether this copy runs as administrator.
bool Elevated();

// Whether this Windows account can run it as administrator itself (an administrator's account with User Account
// Control on). With a standard account Windows would run the app as another user, with none of this user's settings.
bool CanElevate();

// Whether |window|'s app runs as administrator while this copy doesn't. Windows then doesn't let this app capture that
// window (sharing it shows nothing), only the whole screen. An app Windows won't even tell us about (a game's
// anti-cheat can close it off) counts too. Only reads.
bool WindowNeedsAdmin(HWND window);

// The setting.
bool Wanted();
bool SetWanted(bool on);

// Opens this app again as administrator, with |link| (a destinova:// link, or "") and --as-admin, which tells that
// copy not to ask again. False when it didn't start (the user said no to Windows' prompt): this copy then carries on
// as it is.
bool StartElevated(const std::string& link);

// Run as administrator, the window doesn't get messages from normal apps unless it says so: the link or "come
// forward" from a second copy of the app (links_windows.h), and Explorer's "the taskbar was made again" (the tray
// icon, the badge).
void LetNormalAppsReach(HWND window);

}  // namespace admin

#endif  // RUNNER_ADMIN_H_
