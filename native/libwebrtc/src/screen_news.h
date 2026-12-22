// Destinova: what WebRTC's own capturers tell ours about the picture they just handed over, and how to wait for the next
// one. WebRTC has no way to say either: it's looked at on a clock and always gives a picture, new or not. The capturers'
// side is in patches/screen_capture.patch, ours in rtc_desktop_capturer_impl.cc.
//
// Both run on the same thread (each shared screen has its own), so this is kept per thread.

#ifndef LIB_WEBRTC_WIN_SCREEN_NEWS_H_
#define LIB_WEBRTC_WIN_SCREEN_NEWS_H_

#include <windows.h>

#include <cstdint>
#include <functional>
#include <memory>

// Set by Windows' thread when a picture is there.
class ScreenArrival {
 public:
  ScreenArrival() : event_(CreateEventW(nullptr, /*manual reset=*/FALSE, FALSE, nullptr)) {}
  ~ScreenArrival() {
    if (event_) CloseHandle(event_);
  }
  ScreenArrival(const ScreenArrival&) = delete;
  ScreenArrival& operator=(const ScreenArrival&) = delete;

  void Set() {
    if (event_) SetEvent(event_);
  }
  HANDLE event() const { return event_; }

 private:
  const HANDLE event_;
};

struct ScreenNews {
  // Before each capture. A capturer that says nothing (the oldest way, without DirectX) always counts as new.
  void Forget() {
    told = false;
    is_new = true;
    drawn_us = 0;
    monitor = -1;
  }

  void Tell(bool picture_is_new, int64_t picture_drawn_us) {
    is_new = told ? is_new || picture_is_new : picture_is_new;
    told = true;
    if (picture_is_new) drawn_us = picture_drawn_us;
  }

  bool told = false;
  bool is_new = true;
  int64_t drawn_us = 0;  // on ScreenNow()'s clock, 0 if unknown

  // For windows (Windows.Graphics.Capture): set when a picture is there, and takes it, so an older one makes room.
  // [owner] is who set them.
  std::shared_ptr<ScreenArrival> arrival;
  std::function<void()> take;
  const void* owner = nullptr;

  // For whole screens (desktop duplication): the monitor the last capture was of, -1 when it wasn't that.
  int monitor = -1;
};

inline ScreenNews& CurrentScreenNews() {
  // WebRTC's build doesn't allow anything that has to be cleaned up when a thread ends. The capturer empties it itself.
#if defined(__clang__)
  [[clang::no_destroy]]
#endif
  static thread_local ScreenNews news;
  return news;
}

// Windows' precise clock, in microseconds.
inline int64_t ScreenTicksToUs(int64_t ticks) {
  static const int64_t frequency = [] {
    LARGE_INTEGER value;
    QueryPerformanceFrequency(&value);
    return static_cast<int64_t>(value.QuadPart);
  }();
  return ticks / frequency * 1000000 + ticks % frequency * 1000000 / frequency;
}

inline int64_t ScreenNow() {
  LARGE_INTEGER value;
  QueryPerformanceCounter(&value);
  return ScreenTicksToUs(value.QuadPart);
}

#endif  // LIB_WEBRTC_WIN_SCREEN_NEWS_H_
