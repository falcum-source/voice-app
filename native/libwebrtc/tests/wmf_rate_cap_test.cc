#include "../src/wmf_av1_recovery.h"
#include "../src/wmf_rate_cap.h"

#include <cassert>

namespace {

constexpr uint32_t kMax = 12000000;
constexpr uint32_t kLow = 3000000;

void TestStartupKeys() {
  webrtc::WmfRateCap cap;
  cap.SetLimit(kMax, kMax);
  int skipped = 0;
  // Two 480 KB keys a little over a second apart in an 11 Mbps 1080p60
  // stream. Both count in full, but don't halve the rate after the second.
  for (int i = 0; i < 300; ++i) {
    if (!cap.Allow(1000 + i * 1000 / 60)) {
      ++skipped;
      continue;
    }
    const uint32_t rate = cap.EncoderRate(kMax);
    assert(rate >= kMax * 85 / 100);
    const bool key = i == 0 || i == 65;
    cap.Sent(key ? 480000 : rate / 8 / 60 * 11 / 12, key);
  }
  assert(skipped > 0 && skipped <= 4);
  assert(cap.EncoderRate(kMax) == kMax);
  assert(cap.HasHeadroom());

  // A falling allocation still owes every bit. Skipping the same
  // backlog over and over must not keep lowering the encoder rate.
  cap.Sent(740000, false);
  cap.SetLimit(kLow, kLow);
  assert(!cap.Allow(6000));
  assert(!cap.HasHeadroom());
  const auto held = cap.EncoderRate(kLow);
  for (int ms = 6016; ms < 7000; ms += 16) {
    assert(!cap.Allow(ms));
    assert(cap.EncoderRate(kLow) == held);
  }
  assert(cap.Allow(8100));
  assert(cap.EncoderRate(kLow) == kLow);
}

void TestRateRetry() {
  webrtc::WmfEncoderRate rate(kLow);
  assert(!rate.Due(1000, kLow));
  assert(rate.Due(1000, kMax));
  rate.Record(1000, kMax, false);
  assert(rate.applied() == kLow);
  assert(!rate.Due(1249, kMax));
  assert(rate.Due(1250, kMax));
  rate.Record(1250, kMax, true);
  assert(rate.applied() == kMax);
  assert(!rate.Due(1300, kMax));
  assert(rate.Due(1300, kLow));
}

void TestAv1Recovery() {
  webrtc::WmfAv1Recovery stream;
  assert(!stream.Request(0, kMax, kMax, true));
  stream.KeyFrame(1000, kLow, kMax);
  // Startup can recover quickly. Give the first key time to drain.
  for (int i = 1; i < 120; ++i) {
    assert(!stream.Request(1000 + i * 1000 / 60, kMax, kMax, true));
  }
  assert(stream.Request(3000, kMax, kMax, true));
  // No repeated requests if ignored, no refresh for a very brief dip.
  for (int t = 3100; t <= 15000; t += 100) {
    assert(!stream.Request(t, t >= 5000 && t < 5500 ? kLow : kMax, kMax, true));
  }
  // A sustained drop arms recovery. Wait for continuous headroom,
  // including when capture had been paused or the buffer fills again.
  for (int t = 15100; t <= 16500; t += 100) {
    assert(!stream.Request(t, t < 16000 ? kLow : kMax, kMax, t < 16200));
  }
  assert(!stream.Request(16600, kMax, kMax, true));
  for (int t = 18000; t < 18500; t += 100) {
    assert(!stream.Request(t, kMax, kMax, true));
  }
  assert(stream.Request(18500, kMax, kMax, true));
  // Limit repeated low/high cycles. A normal key cancels pending recovery.
  stream.KeyFrame(19000, kLow, kMax);
  for (int t = 19100; t < 28500; t += 100) {
    assert(!stream.Request(t, kMax, kMax, true));
  }
  stream.KeyFrame(28500, kMax, kMax);
  for (int t = 28600; t < 90000; t += 100) {
    assert(!stream.Request(t, kMax, kMax, true));
  }
}

}  // namespace

int main() {
  TestStartupKeys();
  TestRateRetry();
  TestAv1Recovery();
  webrtc::WmfRateCap cap;
  constexpr uint32_t rate = 16000000;
  cap.SetLimit(rate, rate);

  // One 800 KB key frame followed by a steady 16 Mbps stream at 60 fps.
  assert(cap.Allow(1000));
  cap.Sent(800000, true);
  for (int i = 1; i <= 120; ++i) {
    assert(cap.Allow(1000 + i * 1000 / 60));
    assert(cap.EncoderRate(rate) == rate);
    cap.Sent(33333, false);
  }
  assert(cap.Count() == 0);

  // The key frame still counts in full for admission.
  cap.Sent(800000, true);
  assert(!cap.Allow(3017));
  assert(cap.Allow(4000));

  // Sustained excess triggers feedback. WebRTC has already halved its allocation.
  for (int i = 0; i < 5; ++i) {
    cap.Sent(200000, false);
    assert(cap.Allow(4020 + i * 20));
  }
  assert(cap.EncoderRate(rate) == rate / 2);
  assert(cap.EncoderRate(rate / 2) == rate / 2);
  assert(cap.EncoderRate(rate / 4) == rate / 4);
  cap.SetLimit(rate, 12000000);
  assert(cap.EncoderRate(rate / 2) == 6000000);
  assert(cap.Allow(5000));
  assert(cap.EncoderRate(rate) == rate);

  // A driver ignoring the requested bitrate still gets throttled.
  cap.Reset();
  cap.SetLimit(rate, rate);
  uint32_t sent = 0;
  for (int i = 0; i < 240; ++i) {
    if (cap.Allow(1000 + i * 1000 / 60)) {
      cap.Sent(195000, false);
      ++sent;
    }
  }
  assert(sent * 195000 * 8 <= rate * 4 + rate / 2 + 195000 * 8);
  assert(cap.EncoderRate(rate) == rate * 15 / 100);
}
