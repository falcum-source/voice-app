#ifndef RUNNER_TRAY_H_
#define RUNNER_TRAY_H_

#include <windows.h>

#include <functional>
#include <string>

// The app's icon in the system tray (the notification area by the clock). Clicking it opens the window; its menu
// (right-click) has Open and Quit. When "Keep running in the tray" is on (lib/ui/window_frame.dart), closing the
// window only hides it, so you stay in voice. Plain Shell_NotifyIcon: it doesn't touch the window's see-through glass.
namespace tray {

// Puts the icon in the tray for [window]. [on_quit] hears Quit chosen in its menu.
void Add(HWND window, std::function<void()> on_quit);

// Takes the icon away (when the window closes).
void Remove();

// The tray's messages to [window] (clicks on the icon, the taskbar made again after Explorer restarts). True when the
// message was one of them.
bool Handle(HWND window, UINT message, WPARAM wparam, LPARAM lparam);

// Shows the window, hidden in the tray or minimised, and brings it to the front.
void ShowWindowFromTray(HWND window);

// The app is quitting for real (the window is hidden while voice hangs up, then closes): it isn't brought back, and
// the icon leaves the tray.
void SetQuitting(bool quitting);
bool Quitting();

// The window has been shown (WM_SHOWWINDOW): from then on, hidden means hidden in the tray, not still starting.
void WindowShown();

// Whether [window] is hidden in the tray (shown before, hidden since, and not quitting).
bool InTray(HWND window);

// A Windows notification from the tray icon (the first time closing the window keeps the app running there).
void Notice(const std::wstring& title, const std::wstring& text);

}  // namespace tray

#endif  // RUNNER_TRAY_H_
