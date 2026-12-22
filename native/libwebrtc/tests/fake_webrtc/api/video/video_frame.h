#pragma once
#include <cstdint>
#include <optional>
#include "api/video/color_space.h"
#include "api/video/i420_buffer.h"
namespace webrtc {
class VideoFrame {
 public:
  struct Buffer {
    scoped_refptr<I420Buffer> i420;
    scoped_refptr<I420BufferInterface> ToI420() const { return i420; }
  };
  VideoFrame(scoped_refptr<I420Buffer> i420, int64_t timestamp_us) : buffer_{i420}, timestamp_us_(timestamp_us) {}
  const Buffer* video_frame_buffer() const { return &buffer_; }
  int64_t timestamp_us() const { return timestamp_us_; }
  int64_t ntp_time_ms() const { return timestamp_us_ / 1000; }
  uint32_t rtp_timestamp() const { return static_cast<uint32_t>(timestamp_us_ * 9 / 100); }
  std::optional<ColorSpace> color_space() const { return std::nullopt; }

 private:
  Buffer buffer_;
  int64_t timestamp_us_;
};
}  // namespace webrtc
