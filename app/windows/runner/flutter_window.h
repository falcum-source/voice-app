#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <memory>

#include <windows.h>
#include <shellapi.h>

#include "glass.h"
#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

  // Brings the window in front once it first shows. For a copy not opened by a click (by the installer after an
  // update, by Windows at sign-in, or a restart), which Windows doesn't let come to the front on its own: left behind another window, the
  // Windows acrylic glass shows as Windows' plain grey until the window is clicked.
  void ComeForwardOnFirstShow() { come_forward_ = true; }

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // Run as administrator, Windows keeps Explorer's drag and drop (the OLE kind desktop_drop uses) from reaching the
  // window. The older WM_DROPFILES still can once allowed: dropped files then go to the app this way ("filesDropped"
  // on the desktop channel, see lib/desktop.dart).
  void AcceptDropsAsAdministrator();
  static LRESULT CALLBACK ViewDropped(HWND window, UINT message, WPARAM wparam, LPARAM lparam, UINT_PTR id,
                                      DWORD_PTR self);
  void FilesDropped(HDROP drop);

  // Puts the see-through glass the app last asked for back on the window (Windows sometimes drops it).
  void ReapplyGlass(bool reset = false);
  // Tells the app whether the window is fully covered by other windows ("windowCovered"), when that changes.
  void SetCovered(bool covered);
  // Lets Flutter look for a touchpad's gestures, or not while nothing of the window can be seen. Fingers on the
  // touchpad over the view (ViewTouched) start it whatever was thought.
  void SetTouchpadTimer(bool on);
  static LRESULT CALLBACK ViewTouched(HWND window, UINT message, WPARAM wparam, LPARAM lparam, UINT_PTR id,
                                      DWORD_PTR self);
  bool touchpad_timer_ = true;  // Flutter starts it with its view

  // True full screen while watching a stream or camera big (lib/ui/screen_share.dart): the window covers the whole
  // monitor, taskbar included, without its frame; off puts the window back where and how it was. The glass is put
  // back after each change.
  void SetFullScreen(bool on);

  // Full screen is on (see SetFullScreen), with the window's style and placement from before it.
  bool full_screen_ = false;
  LONG_PTR style_before_full_screen_ = 0;
  WINDOWPLACEMENT placement_before_full_screen_ = {sizeof(WINDOWPLACEMENT)};

  // Never persist the temporary launcher's bounds, including on installer exit.
  bool launching_ = true;

  // See ComeForwardOnFirstShow.
  bool come_forward_ = false;

  // The see-through glass the app last asked for (see SetGlass in flutter_window.cpp).
  glass::Style glass_ = glass::Style::Off;
  std::string glass_status_;
  double custom_blur_ = .5;  // the "Custom blur" style's strength, 0 to 1 (glass_pane.h)
  bool applying_glass_ = false;
  bool glass_posted_ = false;
  bool glass_reset_ = false;
  WPARAM size_state_ = SIZE_RESTORED;
  HPOWERNOTIFY saver_notification_ = nullptr;
  HPOWERNOTIFY energy_notification_ = nullptr;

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
