// Destinova: one frame of a shared window or screen after another: waits until there's a new picture (screen_pace.h says
// for how long), has it captured, and works out the time it carries. Used on the capture thread.
//
// Kept apart from rtc_desktop_capturer_impl.cc so it can be tested on its own.

#ifndef LIB_WEBRTC_WIN_SCREEN_LOOP_H_
#define LIB_WEBRTC_WIN_SCREEN_LOOP_H_

#include <windows.h>
#include <timeapi.h>

#include <algorithm>
#include <cstdint>
#include <cwchar>

#include "src/win/screen_news.h"
#include "src/win/screen_pace.h"
#include "src/win/screen_timer.h"

class ScreenLoop {
 public:
  using Clock = int64_t (*)();

  // [webrtc_clock]: WebRTC's own, in microseconds.
  ScreenLoop(int64_t interval_us, Clock webrtc_clock)
      : pace_(interval_us, ScreenNow()), times_(interval_us), webrtc_clock_(webrtc_clock) {
    timeBeginPeriod(1);
  }
  ~ScreenLoop() {
    timeEndPeriod(1);
    SetEnvironmentVariableW(L"DESTINOVA_SCREEN_CAPTURE_STATUS", nullptr);
  }
  ScreenLoop(const ScreenLoop&) = delete;
  ScreenLoop& operator=(const ScreenLoop&) = delete;

  // One frame. [pointer_moved]: looks where the mouse pointer is, and says whether that's somewhere else than in the last
  // frame that went out. [wait_for_monitor](monitor, ms): waits for that monitor's next picture, false if there's none.
  // [capture]: has the picture captured, which asks Wanted() and, if so, ends in Sent().
  template <class PointerMoved, class WaitForMonitor, class Capture>
  void Next(PointerMoved pointer_moved, WaitForMonitor wait_for_monitor, Capture capture) {
    ScreenNews& news = CurrentScreenNews();
    const auto arrival = [&news] { return news.arrival ? news.arrival->event() : nullptr; };

    // Only the newest picture counts. Windows keeps just a few, and leaves new ones out while the older ones aren't taken.
    bool there = false;
    while (timer_.Wait(pace_.due_us(), arrival())) {
      there = true;
      if (news.take) news.take();
    }

    const int64_t until_us = pace_.WaitUntil(pointer_moved());
    do {
      if (!there) {
        const int64_t left_us = until_us - ScreenNow();
        if (news.arrival) {
          timer_.Wait(until_us, arrival());
        } else if (news.monitor >= 0 && left_us > 0) {
          // Until then even if it says at once that there's none, as when the monitor is gone.
          if (!wait_for_monitor(news.monitor, static_cast<int>((left_us + 999) / 1000))) timer_.Wait(until_us, nullptr);
        }
      }
      there = false;
      news.Forget();
      outcome_ = Outcome::kNothing;
      pointer_moved();
      began_us_ = ScreenNow();
      began_webrtc_us_ = webrtc_clock_();
      only_new_ = began_us_ < until_us;
      capture();
    } while (outcome_ == Outcome::kNotNew);
    if (outcome_ == Outcome::kNothing) pace_.Missed(began_us_);
  }

  // The capturer handed over a picture. False: it's the one from before, and there's still time to wait for a new one.
  bool Wanted() {
    captured_us_ = ScreenNow();
    if (CurrentScreenNews().is_new || !only_new_) return true;
    outcome_ = Outcome::kNotNew;
    return false;
  }

  // It goes out now. Returns the time it carries, on WebRTC's clock.
  int64_t Sent() {
    const ScreenNews& news = CurrentScreenNews();
    const int64_t drawn_us = news.is_new ? news.drawn_us : 0;
    const int64_t age_us = drawn_us > 0 ? std::max<int64_t>(0, began_us_ - drawn_us) : 0;
    const int64_t now_us = ScreenNow();
    if (news.is_new) {
      ++pictures_;
      capture_.Add(captured_us_ - began_us_);
      convert_.Add(now_us - captured_us_);
      late_.Add(age_us);
    } else {
      ++again_;
    }
    Note(now_us);
    outcome_ = Outcome::kSent;
    pace_.Sent(began_us_, news.is_new, age_us);
    return times_.Of(drawn_us, began_us_, began_webrtc_us_);
  }

  // When the frame that goes out now was let through, for a limit on the frame rate.
  int64_t began_us() const { return began_us_; }

 private:
  enum class Outcome { kNothing, kNotNew, kSent };

  struct Took {
    void Add(int64_t us) {
      total_us += us;
      most_us = std::max(most_us, us);
    }
    int64_t total_us = 0;
    int64_t most_us = 0;
  };

  // The app reads this for the performance report (as DESTINOVA_SCREEN_SOUND_STATUS).
  void Note(int64_t now_us) {
    if (noted_us_ == 0) noted_us_ = now_us;
    if (now_us - noted_us_ < 5000000) return;
    const double seconds = (now_us - noted_us_) / 1000000.0;
    const double each = std::max(1, pictures_) * 1000.0;
    wchar_t text[256];
    std::swprintf(text, 256,
                  L"%.1f pictures/s, %.1f sent again/s; capture %.1f ms (most %.1f), convert %.1f ms (most %.1f), "
                  L"%.1f ms after drawn (most %.1f)",
                  pictures_ / seconds, again_ / seconds, capture_.total_us / each, capture_.most_us / 1000.0,
                  convert_.total_us / each, convert_.most_us / 1000.0, late_.total_us / each, late_.most_us / 1000.0);
    SetEnvironmentVariableW(L"DESTINOVA_SCREEN_CAPTURE_STATUS", text);
    noted_us_ = now_us;
    pictures_ = again_ = 0;
    capture_ = convert_ = late_ = {};
  }

  ScreenPace pace_;
  ScreenTimes times_;
  ScreenTimer timer_;
  const Clock webrtc_clock_;

  // This frame, on ScreenNow()'s clock.
  Outcome outcome_ = Outcome::kNothing;
  bool only_new_ = false;
  int64_t began_us_ = 0;
  int64_t began_webrtc_us_ = 0;
  int64_t captured_us_ = 0;

  // For the performance report, since [noted_us_].
  int64_t noted_us_ = 0;
  int pictures_ = 0;
  int again_ = 0;
  Took capture_;
  Took convert_;
  Took late_;
};

#endif  // LIB_WEBRTC_WIN_SCREEN_LOOP_H_
