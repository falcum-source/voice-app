// Destinova: which frames go to a graphics card's encoder, and when.
//
// These encoders say when they can take a frame. The one captured while an encoder is still busy used to be thrown away,
// so a short hiccup (a game keeping the graphics card busy) was a frame viewers never got. Now up to two frames wait and go
// in the moment the encoder asks for one: late by a few milliseconds, which viewers' buffering evens out, instead of
// missing. When the encoder can't keep up at all, the oldest waiting frame makes room, so the picture never lags behind.
//
// Plain C++ without Windows or WebRTC, so it can be tested anywhere (tests/wmf_frame_queue_test.cc).

#ifndef LIB_WEBRTC_WIN_WMF_FRAME_QUEUE_H_
#define LIB_WEBRTC_WIN_WMF_FRAME_QUEUE_H_

#include <algorithm>
#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <deque>
#include <string>
#include <utility>

namespace webrtc {

// What the encoder did with a frame.
enum class WmfTaken { kYes, kBusy, kFailed };

template <typename Frame>
class WmfFrameQueue {
 public:
  static constexpr size_t kMostWaiting = 2;

  // The encoder can take one more frame.
  void Request() {
    ++requests_;
    started_ = true;
  }

  // A new frame. [key]: it has to be a key frame. Hand() gives it to the encoder.
  void Offer(int64_t now_ms, Frame frame, bool key) {
    if (waiting_.size() >= kMostWaiting) {
      // The oldest makes room. A key frame asked for with it comes with the next one instead.
      const bool owed = waiting_.front().key;
      waiting_.pop_front();
      if (owed && !waiting_.empty()) {
        waiting_.front().key = true;
      } else if (owed) {
        key = true;
      }
      ++left_out_;
    }
    waiting_.push_back({std::move(frame), key});
    if (requests_ <= 0) {
      if (started_) ++waited_;  // the very first frame comes before the encoder has asked for any
      Blocked(now_ms);
    }
  }

  // Gives the encoder what waits, as far as it asked for frames. [submit] gets the frame and whether it has to be a key
  // frame. A frame the encoder turns down for now stays first in line.
  template <typename Submit>
  WmfTaken Hand(int64_t now_ms, Submit submit) {
    while (requests_ > 0 && !waiting_.empty()) {
      --requests_;
      const WmfTaken taken = submit(waiting_.front().frame, waiting_.front().key);
      if (taken == WmfTaken::kBusy) Blocked(now_ms);
      if (taken != WmfTaken::kYes) return taken;
      waiting_.pop_front();
      blocked_since_ms_ = -1;
      blocked_frames_ = 0;
    }
    return WmfTaken::kYes;
  }

  // Whether the encoder stopped asking for frames altogether: nothing taken for two seconds while frames kept coming (not
  // just while nothing was captured, or while the computer slept).
  bool Stuck(int64_t now_ms) const {
    return blocked_since_ms_ >= 0 && now_ms - blocked_since_ms_ >= 2000 && blocked_frames_ >= 10;
  }

  // For the encoder's name (the performance report shows it); empty when every frame went in straight away.
  std::string Note() const {
    if (waited_ == 0 && left_out_ == 0) return std::string();
    char text[96];
    std::snprintf(text, sizeof(text), "; busy: %d frames waited, %d left out", waited_, left_out_);
    return text;
  }

  // Changes when Note() would say something new.
  int Count() const { return waited_ + left_out_; }

  size_t waiting() const { return waiting_.size(); }

 private:
  struct Waiting {
    Frame frame;
    bool key;
  };

  void Blocked(int64_t now_ms) {
    if (blocked_since_ms_ < 0) blocked_since_ms_ = now_ms;
    ++blocked_frames_;
  }

  std::deque<Waiting> waiting_;
  int requests_ = 0;
  bool started_ = false;
  int64_t blocked_since_ms_ = -1;
  int blocked_frames_ = 0;
  int waited_ = 0;
  int left_out_ = 0;
};

// Key frames that were asked for (someone starts watching, or lost too much). They are many times the size of the frames
// around them, so one viewer who keeps asking (a decoder that can't cope, a poor connection) made the stream blocky and
// uneven for everyone: a performance report showed two a second for minutes. The first few are made at once; after that,
// one every two seconds, which is all that such a viewer can use anyway.
class WmfKeyFrames {
 public:
  void Ask() { owed_ = true; }

  // Whether the frame that goes in now has to be a key frame. Counts as made.
  bool Due(int64_t now_ms) {
    if (last_ms_ >= 0 && now_ms > last_ms_) {
      allowance_ = std::min(kAtOnce, allowance_ + static_cast<double>(now_ms - last_ms_) / kEveryMs);
    }
    last_ms_ = now_ms;
    if (!owed_ || allowance_ < 1.0) return false;
    allowance_ -= 1.0;
    owed_ = false;
    return true;
  }

  // A key frame went out, asked for or not: whoever was waiting for one has it.
  void Sent() { owed_ = false; }

 private:
  static constexpr double kAtOnce = 4.0;
  static constexpr double kEveryMs = 2000.0;

  double allowance_ = kAtOnce;
  int64_t last_ms_ = -1;
  bool owed_ = false;
};

}  // namespace webrtc

#endif  // LIB_WEBRTC_WIN_WMF_FRAME_QUEUE_H_
