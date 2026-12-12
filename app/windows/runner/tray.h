#ifndef RUNNER_TRAY_H_
#define RUNNER_TRAY_H_

#include <windows.h>

#include <functional>
#include <string>

// The app's icon in the notification area (the system tray), for "Close to the system tray" (Settings → App
// settings): with it on, the close button hides the window there instead of quitting. Clicking the icon brings the
// window back; its menu has Open, Check for updates (when [on_check_update] is given) and Quit. Only
// Shell_NotifyIcon and ShowWindow: nothing here touches the see-through glass (FlutterWindow::ReapplyGlass puts it back when the window is shown again).
namespace tray {

// Puts the icon in the tray ([tooltip] when hovered), or takes it away. [on_quit] hears Quit in its menu,
// [on_check_update] Check for updates (left out of the menu when empty).
void Set(HWND window, bool on, const std::wstring& tooltip, std::function<void()> on_quit,
         std::function<void()> on_check_update);

// Hides the window into the tray (the icon is put there if it isn't yet).
void HideWindow(HWND window);

// Brings the window back from the tray (or from minimised) to the front.
void ShowWindowAgain(HWND window);

// Whether the window is hidden in the tray now (not starting or closing): opening the app again brings it back.
bool HiddenInTray(HWND window);

// The window was shown (by anything): it's no longer in the tray.
void WindowShown();

// The icon's clicks and menu, and Explorer restarting (the icon is put back). True when [message] was one of them.
bool Handle(HWND window, UINT message, WPARAM wparam, LPARAM lparam);

// The icon to show (the app's, in the appearance's colours; desktop::SetAppIcon): the tray owns it from now on, and
// shows it at once if the icon is there. Null: the app's own icon again.
void SetIcon(HICON new_icon);

// Takes the icon away (the window is closing).
void Remove();

}  // namespace tray

#endif  // RUNNER_TRAY_H_
