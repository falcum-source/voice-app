// Destinova keeps a long AV1 key frame interval to avoid periodic upload spikes.
// Refresh a low quality reference once the connection can afford a better one.
#ifndef LIB_WEBRTC_WIN_WMF_AV1_RECOVERY_H_
#define LIB_WEBRTC_WIN_WMF_AV1_RECOVERY_H_

#include <cstdint>

namespace webrtc {

class WmfAv1Recovery {
 public:
  void KeyFrame(int64_t now_ms, uint32_t rate, uint32_t maximum) {
    last_key_ms_ = now_ms;
    low_ms_ = ready_ms_ = -1;
    pending_ = maximum && rate <= maximum * 0.55;
  }

  bool Request(int64_t now_ms, uint32_t rate, uint32_t maximum, bool headroom) {
    if (last_key_ms_ < 0 || !maximum) return false;
    // Pausing capture or skipping frames isn't evidence of a stable rate.
    if (now_ms - last_sample_ms_ > 500) low_ms_ = ready_ms_ = -1;
    last_sample_ms_ = now_ms;
    if (rate <= maximum * 0.55) {
      if (low_ms_ < 0) low_ms_ = now_ms;
      if (now_ms - low_ms_ >= 600) pending_ = true;
    } else {
      low_ms_ = -1;
    }
    if (!pending_ || !headroom || rate < maximum * 0.75) {
      ready_ms_ = -1;
      return false;
    }
    if (ready_ms_ < 0) ready_ms_ = now_ms;
    if (now_ms - ready_ms_ < 500 || now_ms - last_key_ms_ < 2000 ||
        (last_request_ms_ >= 0 && now_ms - last_request_ms_ < 10000)) {
      return false;
    }
    // Don't keep asking if the transform ignores the request.
    last_request_ms_ = now_ms;
    pending_ = false;
    return true;
  }

 private:
  bool pending_ = false;
  int64_t last_key_ms_ = -1;
  int64_t last_sample_ms_ = -1;
  int64_t last_request_ms_ = -1;
  int64_t low_ms_ = -1;
  int64_t ready_ms_ = -1;
};

}  // namespace webrtc

#endif  // LIB_WEBRTC_WIN_WMF_AV1_RECOVERY_H_
