#ifndef RUNNER_GLASS_PANE_H_
#define RUNNER_GLASS_PANE_H_

#include <windows.h>

// The "Custom blur" glass (Settings -> Appearance). Windows' own glass styles have a fixed blur, so this one is a
// window of its own right under the main window, with nothing in it but what's behind it, blurred by Windows'
// compositor as strongly as asked. The main window only gets the "No blur" accent (glass.h) and shows the pane
// through itself: nothing here changes the main window. Windows 11 only.
namespace glass_pane {

// Shows the pane under [main], blurred by [amount] (0 none, 1 the most), or changes its blur. False when Windows
// can't do it: the main window is then see-through without blur.
bool Show(HWND main, double amount);

// Keeps the pane under the main window, at its size, and hidden with it. Call when the main window moved, was
// resized, shown, hidden, or came in front of or behind another window. Does nothing without a pane.
void Follow();

void Close();

}  // namespace glass_pane

#endif  // RUNNER_GLASS_PANE_H_
