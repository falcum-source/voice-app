#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <memory>

#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // Puts the see-through glass the app last asked for back on the window (Windows sometimes drops it).
  void ReapplyGlass();

  // True full screen while watching a stream or camera big (lib/ui/screen_share.dart): the window covers the whole
  // monitor, taskbar included, without its frame; off puts the window back where and how it was. The glass is put
  // back after each change.
  void SetFullScreen(bool on);

  // The in-game chat (lib/ui/game_overlay.dart): the window becomes a small phone-style chat box over the game in
  // front, above it and taking the keyboard ([width] x [height] at 100% scaling); off puts the window back where and
  // how it was (hidden in the tray, minimized, behind) and gives the game the keyboard back. Only the window's size,
  // place and topmost change: never its style or the glass. False when it isn't on.
  bool SetGameChat(bool on, int width, int height);

  // Shows the in-game chat once the box has been drawn at its size (SetGameChat keeps it invisible till then), in
  // front with the keyboard.
  void RevealGameChat();

  bool game_chat_ = false;
  WINDOWPLACEMENT placement_before_game_chat_ = {sizeof(WINDOWPLACEMENT)};
  bool visible_before_game_chat_ = true;
  HWND game_window_ = nullptr;
  // Where it was last dragged to, from its monitor's top left (none yet: on the right, in the middle).
  bool game_chat_moved_ = false;
  POINT game_chat_offset_ = {0, 0};
  RECT game_chat_opened_ = {0, 0, 0, 0};  // where it opened this time

  // Full screen is on (see SetFullScreen), with the window's style and placement from before it.
  bool full_screen_ = false;
  LONG_PTR style_before_full_screen_ = 0;
  WINDOWPLACEMENT placement_before_full_screen_ = {sizeof(WINDOWPLACEMENT)};

  // The see-through glass the app last asked for (see SetGlass in flutter_window.cpp).
  struct Glass {
    bool set = false;
    int accent = 0;
    DWORD tint = 0;
    int backdrop = 1;
    bool extend = false;
  } glass_;

  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // "destinova/glass": the app turns the see-through window on and off (see lib/ui/glass_window_io.dart).
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> glass_channel_;

  // "destinova/desktop": the taskbar badge and flashing, push to talk and the microphone's level (see desktop.h and
  // lib/desktop.dart).
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> desktop_channel_;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
