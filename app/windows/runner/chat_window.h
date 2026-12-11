#ifndef RUNNER_CHAT_WINDOW_H_
#define RUNNER_CHAT_WINDOW_H_

#include <windows.h>

#include <cstdint>
#include <functional>

// The in-game chat (lib/ui/game_overlay.dart): a small window of its own over the game in front, holding a second
// Flutter view of the app's own engine (the same app, its state and connection; only another view of it). The main
// window isn't touched: Alt+Tab, the taskbar and the tray keep showing the whole app. The box's window is not in
// Alt+Tab or on the taskbar, stays above the game, and is left out of screenshots and screen sharing.
namespace chat_window {

// Makes the window ([width] x [height] at 100% scaling, on the right of the screen of the window in front, or where
// it was last dragged to) with a new view in it, invisible until Reveal. Returns the view's id, or -1 if it couldn't
// (the engine can't make views). Already open: the open one's id.
int64_t Open(int64_t engine_id, int width, int height);

// Shows it once the view has drawn the box, in front with the keyboard.
void Reveal();

// Gives the game the keyboard back if the box has it, before the box's view stops being drawn (Flutter then moves its
// focus to the main window's view, which would bring the main window forward over the game).
void HandBack();

// Closes it (its view is removed from the engine) and gives the game the keyboard back.
void Close();

// Called when the box asks to close by itself (Alt+F4 in it): the app closes it with Close, once its view is no
// longer drawn.
void SetOnCloseAsked(std::function<void()> asked);

// Starts moving the window with the mouse (from the box's top bar).
void Drag();

}  // namespace chat_window

#endif  // RUNNER_CHAT_WINDOW_H_
