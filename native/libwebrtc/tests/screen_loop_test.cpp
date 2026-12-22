// The capture loop with Windows' own events and timers, and a pretend window or monitor that draws at some rate.
// Prints what it measured; the limits are wide, as the computers this runs on in the cloud are busy ones.

#include <windows.h>

#include <atomic>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <deque>
#include <mutex>
#include <thread>
#include <vector>

#include "src/win/screen_loop.h"

#define CHECK(condition)                                         \
  do {                                                           \
    if (!(condition)) {                                          \
      std::printf("FAILED line %d: %s\n", __LINE__, #condition); \
      std::fflush(stdout);                                       \
      std::exit(1);                                              \
    }                                                            \
  } while (0)

namespace {

constexpr int64_t kFrame = 1000000 / 60;

struct Picture {
  int number = -1;
  int64_t drawn_us = 0;
};

// Draws [fps] pictures a second until it's gone. Like Windows it keeps only a few, and drops new ones while it's full.
class Screen {
 public:
  Screen(double fps, bool window) : window_(window), arrival_(std::make_shared<ScreenArrival>()) {
    if (fps > 0) thread_ = std::thread([this, fps] { Draw(fps); });
    ScreenNews& news = CurrentScreenNews();
    if (window) {
      news.arrival = arrival_;
      news.take = [this] { Take(); };
    }
  }
  ~Screen() {
    stop_ = true;
    if (thread_.joinable()) thread_.join();
    CurrentScreenNews() = ScreenNews();
  }

  void Take() {
    std::lock_guard<std::mutex> hold(lock_);
    if (!waiting_.empty()) newest_ = waiting_.back();
    waiting_.clear();
  }

  // As DxgiOutputDuplicator::WaitForFrame().
  bool Wait(int timeout_ms) {
    const int64_t until_us = ScreenNow() + timeout_ms * 1000;
    ScreenTimer timer;
    for (;;) {
      Take();
      if (newest_.number > shown_) return true;
      if (!timer.Wait(until_us, arrival_->event())) return false;
    }
  }

  // As the capturers do it: gives the newest picture and says whether it's new.
  Picture Capture() {
    Take();
    const bool is_new = newest_.number > shown_;
    shown_ = newest_.number;
    CurrentScreenNews().Tell(is_new, newest_.drawn_us);
    if (!window_) CurrentScreenNews().monitor = 0;
    return newest_;
  }

  int drawn() const { return drawn_; }

 private:
  void Draw(double fps) {
    SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_TIME_CRITICAL);
    ScreenTimer timer;
    const int64_t start_us = ScreenNow();
    for (int i = 0; !stop_; ++i) {
      timer.Wait(start_us + static_cast<int64_t>(i * 1000000.0 / fps), nullptr);
      {
        std::lock_guard<std::mutex> hold(lock_);
        if (waiting_.size() < 3) waiting_.push_back({i, ScreenNow()});
        ++drawn_;
      }
      arrival_->Set();
    }
  }

  const bool window_;
  std::shared_ptr<ScreenArrival> arrival_;
  std::mutex lock_;
  std::deque<Picture> waiting_;
  Picture newest_;
  int shown_ = -1;
  std::atomic<int> drawn_{0};
  std::atomic<bool> stop_{false};
  std::thread thread_;
};

struct Result {
  double sent = 0;
  double pictures = 0;
  double again = 0;
  double uneven_ms = 0;  // the time frames carry against when they were drawn, on average
};

Result Run(const char* what, double fps, bool window, bool pointer_moves = false, double seconds = 1.5) {
  Screen screen(fps, window);
  ScreenLoop loop(kFrame, [] { return ScreenNow() / 1000 * 1000 + 5000000; });
  Result result;
  Picture before;
  int64_t before_time = 0;
  double off_ms = 0;
  const int64_t start_us = ScreenNow();
  while (ScreenNow() - start_us < seconds * 1000000) {
    loop.Next([&] { return pointer_moves; }, [&](int, int timeout_ms) { return screen.Wait(timeout_ms); },
              [&] {
                const Picture picture = screen.Capture();
                if (picture.number < 0 || !loop.Wanted()) return;
                const bool is_new = CurrentScreenNews().is_new;
                Sleep(2);  // converted
                const int64_t time_us = loop.Sent();
                ++result.sent;
                if (!is_new) {
                  ++result.again;
                  return;
                }
                ++result.pictures;
                if (before.number >= 0) {
                  const int64_t drawn_apart_us = picture.drawn_us - before.drawn_us;
                  off_ms += std::fabs(static_cast<double>(time_us - before_time - drawn_apart_us)) / 1000;
                }
                before = picture;
                before_time = time_us;
              });
  }
  result.uneven_ms = off_ms / std::max(1.0, result.pictures);
  result.sent /= seconds;
  result.pictures /= seconds;
  result.again /= seconds;
  std::printf("%-28s drew %5.1f: %5.1f sent a second, %5.1f of them new, %4.1f again, times %.2f ms off\n", what,
              screen.drawn() / seconds, result.sent, result.pictures, result.again, result.uneven_ms);
  std::fflush(stdout);
  return result;
}

void TestTimer() {
  ScreenTimer timer;
  double late_ms = 0;
  for (int i = 0; i < 50; ++i) {
    const int64_t until_us = ScreenNow() + 5300;
    CHECK(!timer.Wait(until_us, nullptr));
    CHECK(ScreenNow() >= until_us - 100);
    late_ms += (ScreenNow() - until_us) / 1000.0;
  }
  std::printf("timer: %.2f ms late on average\n", late_ms / 50);
  CHECK(late_ms / 50 < 3);

  ScreenArrival arrival;
  arrival.Set();
  CHECK(timer.Wait(ScreenNow() - 1, arrival.event()));   // already there
  CHECK(!timer.Wait(ScreenNow() - 1, arrival.event()));  // told once
  std::thread later([&] {
    Sleep(20);
    arrival.Set();
  });
  const int64_t start_us = ScreenNow();
  CHECK(timer.Wait(start_us + 2000000, arrival.event()));
  CHECK(ScreenNow() - start_us < 1000000);
  later.join();
}

}  // namespace

int main() {
  TestTimer();
  for (const bool window : {true, false}) {
    const char* kind = window ? "window" : "monitor";
    char what[64];
    std::snprintf(what, sizeof(what), "%s, 60 fps game", kind);
    Result result = Run(what, 60, window);
    CHECK(result.pictures > 50 && result.again < 4);
    CHECK(result.uneven_ms < 1);
    std::snprintf(what, sizeof(what), "%s, 45 fps game", kind);
    result = Run(what, 45, window);
    CHECK(result.pictures > 38 && result.again < 4);
    std::snprintf(what, sizeof(what), "%s, 144 fps game", kind);
    result = Run(what, 144, window);
    CHECK(result.pictures > 50 && result.sent < 66 && result.again < 4);
    CHECK(result.uneven_ms < 1);
  }
  // Nothing moves but the pointer, or nothing at all: at the full rate, the picture gets sharper.
  Result result = Run("window, 30 fps and pointer", 30, true, true);
  CHECK(result.sent > 45 && result.pictures > 25);
  result = Run("window, still", 0.1, true);
  CHECK(result.sent > 50 && result.sent < 66);
  std::printf("ok\n");
}
