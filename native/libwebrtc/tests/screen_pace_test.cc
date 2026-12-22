// Pictures drawn by a game, a video or nothing at all, sent as the capturer sends them. No Windows needed.

#include "../src/screen_pace.h"

#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <random>
#include <vector>

#define CHECK(condition)                                                 \
  do {                                                                   \
    if (!(condition)) {                                                  \
      std::printf("FAILED line %d: %s\n", __LINE__, #condition);         \
      std::exit(1);                                                      \
    }                                                                    \
  } while (0)

namespace {

constexpr int64_t kSecond = 1000000;
constexpr int64_t kFrame = kSecond / 60;

struct Frame {
  int64_t sent_us;
  int64_t time_us;
  int picture;
  bool is_new;
};

struct Result {
  double sent = 0;      // a second
  double pictures = 0;  // different ones a second
  double again = 0;     // sent once more, a second
  double skipped = 0;   // never sent, a second
  double uneven_ms = 0; // how far the time between two pictures is off, as viewers see it (the worst one in a hundred)
  double late_ms = 0;   // from drawn to sent, on average
  int64_t closest_us = INT64_MAX;
};

std::vector<int64_t> Pictures(double fps, double jitter_ms, double seconds, unsigned seed) {
  std::mt19937 random(seed);
  std::normal_distribution<double> jitter(0, jitter_ms * 1000);
  std::vector<int64_t> drawn;
  for (int i = 0; i < fps * seconds; ++i) {
    const double at = 5000 + i * kSecond / fps + std::max(-3 * jitter_ms * 1000, std::min(3 * jitter_ms * 1000, jitter(random)));
    drawn.push_back(std::max<int64_t>(static_cast<int64_t>(at), drawn.empty() ? 0 : drawn.back() + 500));
  }
  return drawn;
}

Result Judge(const std::vector<int64_t>& drawn, const std::vector<Frame>& frames, double seconds) {
  Result result;
  std::vector<double> off;
  const Frame* before = nullptr;
  for (size_t i = 0; i < frames.size(); ++i) {
    const Frame& frame = frames[i];
    if (i > 0) result.closest_us = std::min(result.closest_us, frame.sent_us - frames[i - 1].sent_us);
    if (!frame.is_new) {
      ++result.again;
      continue;
    }
    ++result.pictures;
    result.late_ms += (frame.sent_us - drawn[frame.picture]) / 1000.0;
    if (before) {
      result.skipped += frame.picture - before->picture - 1;
      off.push_back(std::fabs(((frame.time_us - before->time_us) - (drawn[frame.picture] - drawn[before->picture])) / 1000.0));
    }
    before = &frame;
  }
  result.late_ms /= std::max(1.0, result.pictures);
  result.sent = frames.size() / seconds;
  result.pictures /= seconds;
  result.again /= seconds;
  result.skipped /= seconds;
  if (!off.empty()) {
    std::sort(off.begin(), off.end());
    result.uneven_ms = off[off.size() * 99 / 100];
  }
  return result;
}

// WebRTC's clock: whole milliseconds, and some other start.
int64_t WebRtcClock(int64_t us) { return (us + 123456789) / 1000 * 1000; }

// As rtc_desktop_capturer_impl.cc does it. [pointer]: whether the mouse pointer moves all the time.
Result New(const std::vector<int64_t>& drawn, double seconds, bool pointer = false, std::vector<Frame>* out = nullptr) {
  ScreenPace pace(kFrame, 0);
  ScreenTimes times(kFrame);
  std::mt19937 random(7);
  std::uniform_int_distribution<int64_t> wake(20, 400);  // a thread wakes up a little later than asked
  std::vector<Frame> frames;
  int64_t now = 0;
  int last = -1;
  size_t next = 0;  // the first picture not looked at yet
  while (true) {
    now = std::max(now, pace.due_us()) + wake(random);
    if (now >= seconds * kSecond) break;
    const int64_t until = pace.WaitUntil(pointer);
    if ((next >= drawn.size() || drawn[next] > now) && until > now) {
      now = next < drawn.size() ? std::min(until, drawn[next]) + wake(random) : until;
    }
    while (next < drawn.size() && drawn[next] <= now) ++next;  // the newest one
    const int newest = static_cast<int>(next) - 1;
    if (newest < 0) {
      pace.Missed(now);
      continue;
    }
    const bool is_new = newest != last;
    last = newest;
    pace.Sent(now, is_new, is_new ? now - drawn[newest] : 0);
    const int64_t time = times.Of(is_new ? drawn[newest] : 0, now, WebRtcClock(now));
    frames.push_back({now, time, newest, is_new});
    now += 4000;  // copied, converted
  }
  if (out) *out = frames;
  return Judge(drawn, frames, seconds);
}

// As it was: 60 looks a second on WebRTC's clock, two pictures kept by Windows, the older one taken first.
Result Old(const std::vector<int64_t>& drawn, double seconds) {
  std::mt19937 random(7);
  std::uniform_int_distribution<int64_t> wake(100, 1400);
  std::vector<Frame> frames;
  std::vector<int> pool;
  size_t next = 0;
  int last = -1;
  int64_t now = 0;
  int64_t due = 0;
  while (now < seconds * kSecond) {
    const int64_t clock = WebRtcClock(now) - WebRtcClock(0);
    if (due == 0 || clock - due > kFrame / 2) due = clock;
    due += kFrame;
    while (next < drawn.size() && drawn[next] <= now) {
      if (pool.size() < 2) pool.push_back(static_cast<int>(next));
      ++next;
    }
    bool is_new = false;
    if (!pool.empty()) {
      last = pool.front();
      pool.erase(pool.begin());
      is_new = true;
    }
    if (last >= 0) frames.push_back({now, WebRtcClock(now + 2500), last, is_new});
    now = std::max(now + 4000, due) + wake(random);
  }
  return Judge(drawn, frames, seconds);
}

void Print(const char* what, const Result& result) {
  std::printf("  %-4s %5.1f sent a second, %5.2f again, %5.2f skipped, %5.2f ms uneven, %5.1f ms late\n", what, result.sent, result.again,
              result.skipped, result.uneven_ms, result.late_ms);
}

void TestGames() {
  constexpr double kSeconds = 60;
  struct {
    double fps;
    double jitter_ms;
  } const games[] = {{24, 0.5}, {30, 1}, {40, 2}, {50, 1}, {57, 2}, {59.94, 0.2}, {60, 1}, {60, 3}, {60.05, 1}, {75, 0.5}, {120, 1}, {144, 0.5}, {165, 1}, {240, 0.5}};
  for (const auto& game : games) {
    const auto drawn = Pictures(game.fps, game.jitter_ms, kSeconds, 3);
    const Result now = New(drawn, kSeconds);
    const Result before = Old(drawn, kSeconds);
    std::printf("%.2f pictures a second, %.1f ms jitter\n", game.fps, game.jitter_ms);
    Print("old", before);
    Print("new", now);
    CHECK(now.pictures >= std::min(game.fps, 60.0) * 0.985);
    CHECK(now.uneven_ms < 0.6);
    if (game.fps <= 60) {
      CHECK(now.again < 0.3);
      CHECK(now.skipped < 0.5);
      CHECK(now.late_ms < 1);
    }
    CHECK(now.sent < 62);
    CHECK(now.closest_us > kFrame / 3);
  }
}

// Nothing new on the screen: the last picture keeps going out at the full rate, so it still gets sharper.
void TestStillScreen() {
  const std::vector<int64_t> drawn = {5000};
  const Result result = New(drawn, 10);
  CHECK(result.sent > 59 && result.sent < 61);
}

// A pointer moving over a 30 fps video: the pointer stays smooth.
void TestPointerOverVideo() {
  const auto drawn = Pictures(30, 0.5, 20, 5);
  const Result with = New(drawn, 20, true);
  CHECK(with.sent > 55);
  CHECK(with.pictures > 29.5);
  CHECK(New(drawn, 20).again < 0.3);
  // Over a 60 fps game it costs the game nothing.
  const Result game = New(Pictures(60, 1, 20, 5), 20, true);
  CHECK(game.pictures > 59);
  CHECK(game.again < 0.5);
}

// A game that stops for a moment (loading): its last picture is repeated, then it goes on, without a burst.
void TestHitch() {
  auto drawn = Pictures(60, 0.5, 10, 9);
  drawn.erase(drawn.begin() + 300, drawn.begin() + 330);
  std::vector<Frame> frames;
  const Result result = New(drawn, 10, false, &frames);
  CHECK(result.again > 2 && result.again < 4);
  CHECK(result.closest_us > kFrame / 3);
  CHECK(result.skipped < 0.5);
}

void TestTimes() {
  // Windows says when the picture will be on the monitor: 6 ms ahead.
  ScreenTimes times(kFrame);
  int64_t before = 0;
  for (int i = 0; i < 600; ++i) {
    const int64_t drawn = 1000000 + i * kFrame;
    const int64_t now = drawn - 6000 + (i % 3) * 700;
    const int64_t time = times.Of(drawn, now, WebRtcClock(now));
    CHECK(time <= WebRtcClock(now) + 1000);
    if (i > 10) CHECK(std::llabs(time - before - kFrame) < 30);
    before = time;
  }
  // A clock that jumps 16 ms at a time, as Windows' does while the app is covered.
  ScreenTimes coarse(kFrame);
  before = 0;
  int off = 0;
  for (int i = 0; i < 600; ++i) {
    const int64_t drawn = 1000000 + i * kFrame;
    const int64_t now = drawn + 2000 + (i % 5) * 300;
    const int64_t time = coarse.Of(drawn, now, now / 15625 * 15625);
    if (i > 60 && std::llabs(time - before - kFrame) > 1000) ++off;
    CHECK(time > before);
    before = time;
  }
  CHECK(off < 6);
  // No time given, or one that makes no sense: the time it's sent.
  ScreenTimes none(kFrame);
  CHECK(none.Of(0, 5000000, 9000000) == 9000000);
  CHECK(none.Of(1000, 5020000, 9020000) == 9020000);
}

}  // namespace

int main() {
  TestGames();
  TestStillScreen();
  TestPointerOverVideo();
  TestHitch();
  TestTimes();
  std::printf("ok\n");
}
