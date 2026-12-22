// g++ -std=c++17 -Wall -Wextra -Werror wmf_frame_queue_test.cc -o t && ./t
#include "../src/wmf_frame_queue.h"

#include <cstdio>
#include <cstdlib>
#include <memory>
#include <vector>

using webrtc::WmfFrameQueue;
using webrtc::WmfKeyFrames;
using webrtc::WmfTaken;

#define CHECK(what)                                              \
  do {                                                           \
    if (!(what)) {                                               \
      std::printf("line %d: %s\n", __LINE__, #what);             \
      std::exit(1);                                              \
    }                                                            \
  } while (0)

namespace {

using Queue = WmfFrameQueue<std::unique_ptr<int>>;  // frames can only be moved

struct Encoder {
  std::vector<int> got;
  std::vector<bool> keys;
  WmfTaken answer = WmfTaken::kYes;
  WmfTaken operator()(std::unique_ptr<int>& frame, bool key) {
    if (answer == WmfTaken::kYes) {
      got.push_back(*frame);
      keys.push_back(key);
    }
    return answer;
  }
};

void Straight() {
  Queue queue;
  Encoder encoder;
  auto submit = [&](std::unique_ptr<int>& f, bool k) { return encoder(f, k); };
  for (int i = 0; i < 100; ++i) {
    queue.Request();
    queue.Offer(i * 16, std::make_unique<int>(i), i == 0);
    CHECK(queue.Hand(i * 16, submit) == WmfTaken::kYes);
    CHECK(static_cast<int>(encoder.got.size()) == i + 1);
  }
  CHECK(encoder.keys[0] && !encoder.keys[1]);
  CHECK(queue.Note().empty());
}

void HiccupLosesNothing() {
  Queue queue;
  Encoder encoder;
  auto submit = [&](std::unique_ptr<int>& f, bool k) { return encoder(f, k); };
  // The first frame comes before the encoder asks for one: that isn't being busy.
  queue.Offer(-16, std::make_unique<int>(0), true);
  queue.Hand(-16, submit);
  queue.Request();
  queue.Hand(-10, submit);
  CHECK(encoder.got.size() == 1 && queue.Note().empty());
  encoder = {};
  // Busy for two frames, then it asks again: both go in, in order.
  queue.Offer(0, std::make_unique<int>(1), true);
  queue.Hand(0, submit);
  queue.Offer(16, std::make_unique<int>(2), false);
  queue.Hand(16, submit);
  CHECK(encoder.got.empty() && queue.waiting() == 2);
  queue.Request();
  queue.Hand(20, submit);
  queue.Request();
  queue.Hand(25, submit);
  CHECK((encoder.got == std::vector<int>{1, 2}));
  CHECK(encoder.keys[0] && !encoder.keys[1]);
  CHECK(queue.Note() == "; busy: 2 frames waited, 0 left out");
}

void NewestWins() {
  Queue queue;
  Encoder encoder;
  auto submit = [&](std::unique_ptr<int>& f, bool k) { return encoder(f, k); };
  queue.Request();
  queue.Offer(0, std::make_unique<int>(0), false);
  queue.Hand(0, submit);
  encoder = {};
  for (int i = 1; i <= 5; ++i) queue.Offer(i * 16, std::make_unique<int>(i), i == 1);
  CHECK(queue.waiting() == Queue::kMostWaiting);
  for (int i = 0; i < 3; ++i) queue.Request();
  queue.Hand(90, submit);
  CHECK((encoder.got == std::vector<int>{4, 5}));
  CHECK(encoder.keys[0] && !encoder.keys[1]);  // the key frame asked for with frame 1
  CHECK(queue.Note() == "; busy: 5 frames waited, 3 left out");
  // One request is left over: the next frame goes in at once.
  queue.Offer(100, std::make_unique<int>(6), false);
  queue.Hand(100, submit);
  CHECK(encoder.got.back() == 6);
}

void TurnedDown() {
  Queue queue;
  Encoder encoder;
  auto submit = [&](std::unique_ptr<int>& f, bool k) { return encoder(f, k); };
  encoder.answer = WmfTaken::kBusy;
  queue.Request();
  queue.Offer(0, std::make_unique<int>(1), true);
  CHECK(queue.Hand(0, submit) == WmfTaken::kBusy);
  CHECK(queue.waiting() == 1);
  encoder.answer = WmfTaken::kYes;
  CHECK(queue.Hand(5, submit) == WmfTaken::kYes && encoder.got.empty());  // nothing asked for
  queue.Request();
  CHECK(queue.Hand(9, submit) == WmfTaken::kYes);
  CHECK((encoder.got == std::vector<int>{1}) && encoder.keys[0]);
  encoder.answer = WmfTaken::kFailed;
  queue.Request();
  queue.Offer(16, std::make_unique<int>(2), false);
  CHECK(queue.Hand(16, submit) == WmfTaken::kFailed);
}

void Stuck() {
  Queue queue;
  Encoder encoder;
  auto submit = [&](std::unique_ptr<int>& f, bool k) { return encoder(f, k); };
  int64_t now = 0;
  for (; now < 1990; now += 16) {
    queue.Offer(now, std::make_unique<int>(0), false);
    CHECK(!queue.Stuck(now));
  }
  CHECK(queue.Stuck(2000));
  queue.Request();
  queue.Hand(2001, submit);
  CHECK(!queue.Stuck(9000));
  // A long pause isn't a stuck encoder.
  Queue paused;
  paused.Offer(0, std::make_unique<int>(0), false);
  paused.Offer(60000, std::make_unique<int>(1), false);
  CHECK(!paused.Stuck(60000));
}

void KeyFramesOnRequest() {
  WmfKeyFrames keys;
  CHECK(!keys.Due(0));
  keys.Ask();
  CHECK(keys.Due(16));
  CHECK(!keys.Due(32));
  // One that goes out by itself answers whoever was waiting.
  keys.Ask();
  keys.Sent();
  CHECK(!keys.Due(48));
}

void KeyFrameFlood() {
  // A viewer that asks for one every half second, for a minute.
  WmfKeyFrames keys;
  int made = 0;
  int64_t last = 0, longest = 0;
  for (int64_t now = 0; now < 60000; now += 16) {
    if (now % 512 == 0) keys.Ask();
    if (keys.Due(now)) {
      ++made;
      longest = std::max(longest, now - last);
      last = now;
    }
  }
  CHECK(made >= 30 && made <= 35);  // 118 were asked for
  CHECK(longest <= 2032);           // nobody waits longer than this
  // Quiet for a while: the next few are at once again.
  for (int i = 0; i < 4; ++i) {
    keys.Ask();
    CHECK(keys.Due(80000 + i));
  }
}

}  // namespace

int main() {
  Straight();
  HiccupLosesNothing();
  NewestWins();
  TurnedDown();
  Stuck();
  KeyFramesOnRequest();
  KeyFrameFlood();
  std::printf("wmf_frame_queue: ok\n");
}
