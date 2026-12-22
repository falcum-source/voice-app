// Destinova: when a shared window or screen's pictures go out, and the time each one carries.
//
// The screen used to be looked at 60 times a second on a clock of its own. A game drawing 60 pictures a second runs on a
// slightly different clock, so now and then one of its pictures was sent twice and the next not at all: a small hitch
// every few seconds, or many in a row while both clocks were nearly in step. Here a picture goes out when it's drawn. Only
// a screen that shows nothing new gets its last picture sent again.
//
// Times are in microseconds, on any steady clock. Used on one thread.

#ifndef LIB_WEBRTC_WIN_SCREEN_PACE_H_
#define LIB_WEBRTC_WIN_SCREEN_PACE_H_

#include <algorithm>
#include <cstdint>

class ScreenPace {
 public:
  // [interval_us]: a frame's time at the chosen frame rate, which is never exceeded for long.
  ScreenPace(int64_t interval_us, int64_t now_us) : interval_us_(interval_us), due_us_(now_us) {}

  // The next frame goes out no earlier than this.
  int64_t due_us() const { return due_us_; }

  // Once it's due: until when to wait for a new picture before the last one is sent once more. While pictures keep coming
  // (from 24 a second at 60 fps), sending one again would only put the next one off. A pointer that moved meanwhile has to
  // be shown, so it leaves just enough time for a picture that's about to come.
  int64_t WaitUntil(bool pointer_moved) const {
    if (!moving_) return due_us_;
    const int64_t next = last_new_us_ + Patience();
    return std::max(due_us_, pointer_moved ? std::min(next, due_us_ + interval_us_ / 2) : next);
  }

  // A frame goes out now. [age_us]: how long ago its picture was drawn, 0 when that isn't known.
  void Sent(int64_t now_us, bool is_new, int64_t age_us) {
    int64_t step = interval_us_;
    if (is_new) {
      moving_ = now_us - last_new_us_ <= Patience();
      last_new_us_ = now_us;
      // It lay waiting for its turn: the next ones a little sooner, until they go out as they're drawn.
      step -= std::clamp<int64_t>(age_us, 0, interval_us_) / 16;
    } else if (now_us - last_new_us_ >= Patience()) {
      moving_ = false;
    }
    Next(now_us, step);
  }

  // Nothing could be captured.
  void Missed(int64_t now_us) { Next(now_us, interval_us_); }

 private:
  // A film (24 a second) still fits.
  int64_t Patience() const { return interval_us_ * 11 / 4; }

  // Pictures never come perfectly evenly: up to half a frame late doesn't put the next one off, so it needn't wait if it's
  // on time. After a longer stall frames aren't bunched together to catch up.
  void Next(int64_t now_us, int64_t step) { due_us_ = std::max(due_us_, now_us - interval_us_ / 2) + step; }

  const int64_t interval_us_;
  int64_t due_us_;
  int64_t last_new_us_ = INT64_MIN / 2;
  bool moving_ = false;
};

// The time a frame carries, on WebRTC's clock: when its picture was drawn, not when there was time to pick it up, so
// viewers see it move as evenly as it did on the screen. WebRTC's clock counts whole milliseconds at best (and up to 16 at
// once), so its distance to the precise clock is worked out over many frames.
class ScreenTimes {
 public:
  explicit ScreenTimes(int64_t interval_us) : gap_us_(interval_us * 3 / 8) {}

  // [drawn_us]: when the picture was drawn on the precise clock, 0 if that isn't known. [now_us] and [webrtc_us]: now, on
  // the precise clock and on WebRTC's.
  int64_t Of(int64_t drawn_us, int64_t now_us, int64_t webrtc_us) {
    // WebRTC's clock is never ahead of the true time, only behind by up to its step: the furthest ahead it's been is right.
    // The two drift apart very slowly.
    const int64_t distance = webrtc_us - now_us;
    if (last_us_ == INT64_MIN || distance > distance_us_ || distance < distance_us_ - 100000) {
      distance_us_ = distance;
    } else if (distance_us_ > distance) {
      --distance_us_;
    }
    int64_t at = now_us;
    if (drawn_us > 0 && drawn_us > now_us - 200000 && drawn_us < now_us + 50000) {
      // Windows can give the moment the picture will be on the monitor, a little ahead.
      ahead_us_ = std::max(ahead_us_, drawn_us - now_us);
      at = drawn_us - ahead_us_;
    }
    int64_t time = at + distance_us_;
    if (last_us_ != INT64_MIN) time = std::max(time, last_us_ + gap_us_);
    last_us_ = time;
    return time;
  }

 private:
  const int64_t gap_us_;
  int64_t distance_us_ = 0;
  int64_t ahead_us_ = 0;
  int64_t last_us_ = INT64_MIN;
};

#endif  // LIB_WEBRTC_WIN_SCREEN_PACE_H_
