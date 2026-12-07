#ifndef RUNNER_DESKTOP_H_
#define RUNNER_DESKTOP_H_

#include <windows.h>

#include <functional>
#include <string>

// What the Windows app does outside its own window: the unread number on its taskbar button, flashing the button,
// the push-to-talk key (heard even while a game has the keyboard) and the microphone's level in Windows.
namespace desktop {

// Shows [count] in a red dot on the window's taskbar button (none when 0). Gives what went wrong, or "" if it worked.
std::string SetBadge(HWND window, int count);

// Puts the badge back once the taskbar button exists (Windows' "TaskbarButtonCreated" message).
void TaskbarButtonCreated(HWND window);

// Flashes the taskbar button until the window is opened (if it isn't in front already).
void Flash(HWND window);

// Whether the window is the one in front, taking the keyboard.
bool IsFocused(HWND window);

// The push-to-talk key: a virtual-key code (VK_*; 4, 5 and 6 are the middle and side mouse buttons), or 0 for none.
// [on_change] hears it go down (true) and up (false), from anywhere in Windows.
void SetPushToTalkKey(int key, std::function<void(bool)> on_change);

// Waits for the next key or mouse button (not the left or right button) pressed anywhere and gives its code and
// name. Escape cancels it (code 0).
void CaptureKey(std::function<void(int, const std::wstring&)> on_key);

// The name of a virtual-key code, as Windows writes it ("F", "Caps Lock", "Mouse 4").
std::wstring KeyName(int key);

// The level of the microphone whose name is [name] (as Windows lists it; the default one when not found), 0 to 1;
// -1 if it can't be read.
double MicLevel(const std::wstring& name);
bool SetMicLevel(const std::wstring& name, double level);

// Takes the hooks away (when the window closes).
void Stop();

}  // namespace desktop

#endif  // RUNNER_DESKTOP_H_
