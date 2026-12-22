// Destinova: waits until an exact moment, or until something happens first.
//
// Windows' ordinary waits count in steps of 1 ms at best, and of up to 16 ms while the app's window is covered by a
// full-screen game, which is when screens are shared. This timer (Windows 10 1803 and newer) keeps time regardless.

#ifndef LIB_WEBRTC_WIN_SCREEN_TIMER_H_
#define LIB_WEBRTC_WIN_SCREEN_TIMER_H_

#include <windows.h>

#include "src/win/screen_news.h"

#ifndef CREATE_WAITABLE_TIMER_HIGH_RESOLUTION
#define CREATE_WAITABLE_TIMER_HIGH_RESOLUTION 0x00000002
#endif

class ScreenTimer {
 public:
  ScreenTimer()
      : timer_(CreateWaitableTimerExW(nullptr, nullptr, CREATE_WAITABLE_TIMER_HIGH_RESOLUTION, TIMER_ALL_ACCESS)) {
    if (!timer_) timer_ = CreateWaitableTimerExW(nullptr, nullptr, 0, TIMER_ALL_ACCESS);
  }
  ~ScreenTimer() {
    if (timer_) CloseHandle(timer_);
  }
  ScreenTimer(const ScreenTimer&) = delete;
  ScreenTimer& operator=(const ScreenTimer&) = delete;

  // Until ScreenNow() is [until_us]. True when [event] was set before that (or already was).
  bool Wait(int64_t until_us, HANDLE event) {
    const int64_t left_us = until_us - ScreenNow();
    if (left_us <= 0) return event && WaitForSingleObject(event, 0) == WAIT_OBJECT_0;
    LARGE_INTEGER due;
    due.QuadPart = -left_us * 10;
    if (!timer_ || !SetWaitableTimer(timer_, &due, 0, nullptr, nullptr, FALSE)) {
      const DWORD left_ms = static_cast<DWORD>((left_us + 999) / 1000);
      if (event) return WaitForSingleObject(event, left_ms) == WAIT_OBJECT_0;
      Sleep(left_ms);
      return false;
    }
    if (!event) {
      WaitForSingleObject(timer_, INFINITE);
      return false;
    }
    const HANDLE both[] = {event, timer_};
    return WaitForMultipleObjects(2, both, FALSE, INFINITE) == WAIT_OBJECT_0;
  }

 private:
  HANDLE timer_;
};

#endif  // LIB_WEBRTC_WIN_SCREEN_TIMER_H_
