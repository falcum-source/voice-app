// Destinova: a captured frame made ready for a graphics card's encoder, the same for H.264, H.265 and AV1.

#ifndef LIB_WEBRTC_WIN_WMF_INPUT_H_
#define LIB_WEBRTC_WIN_WMF_INPUT_H_

#include <cstddef>
#include <cstdint>
#include <iterator>
#include <map>
#include <optional>

#include "api/scoped_refptr.h"
#include "api/video/color_space.h"
#include "api/video/i420_buffer.h"
#include "api/video/video_frame.h"
#include "src/win/wmf_video_io.h"
#include "third_party/libyuv/include/libyuv/convert_from.h"

namespace webrtc {

// What an encoded frame needs to know of the frame it was made from.
struct WmfFrameTiming {
  int64_t timestamp_us = 0;
  int64_t ntp_time_ms = 0;
  uint32_t rtp_timestamp = 0;
  uint32_t encoder_bps = 0;
  std::optional<ColorSpace> color_space;
};

struct WmfInput {
  Microsoft::WRL::ComPtr<IMFSample> sample;
  LONGLONG sample_time = 0;
  WmfFrameTiming timing;
};

// Makes the encoder's input (NV12). One thread at a time.
class WmfInputMaker {
 public:
  HRESULT Make(const VideoFrame& frame, int width, int height, uint32_t frame_rate, WmfInput* out) {
    scoped_refptr<I420BufferInterface> i420 = frame.video_frame_buffer()->ToI420();
    if (!i420) return E_FAIL;
    // WebRTC can deliver a different size for a moment during a live switch.
    if (i420->width() != width || i420->height() != height) {
      if (!scaled_ || scaled_->width() != width || scaled_->height() != height) {
        scaled_ = I420Buffer::Create(width, height);
      }
      scaled_->ScaleFrom(*i420);
      i420 = scaled_;
    }

    const DWORD size = width * height * 3 / 2;
    Microsoft::WRL::ComPtr<IMFMediaBuffer> buffer;
    HRESULT hr = buffers_.Take(size, &buffer);
    if (FAILED(hr)) return hr;
    BYTE* dst = nullptr;
    hr = buffer->Lock(&dst, nullptr, nullptr);
    if (FAILED(hr)) return hr;
    // Straight into the encoder's buffer: one copy, no extra frame in between.
    const int converted = libyuv::I420ToNV12(
        i420->DataY(), i420->StrideY(), i420->DataU(), i420->StrideU(), i420->DataV(),
        i420->StrideV(), dst, width, dst + width * height, width, width, height);
    hr = buffer->Unlock();
    if (FAILED(hr)) return hr;
    if (converted != 0) return E_FAIL;
    hr = buffer->SetCurrentLength(size);
    if (FAILED(hr)) return hr;

    hr = MFCreateSample(&out->sample);
    if (FAILED(hr)) return hr;
    hr = out->sample->AddBuffer(buffer.Get());
    if (FAILED(hr)) return hr;
    out->sample_time = frame.timestamp_us() * 10;
    out->sample->SetSampleTime(out->sample_time);
    out->sample->SetSampleDuration(static_cast<LONGLONG>(10000000.0 / frame_rate));
    out->timing.timestamp_us = frame.timestamp_us();
    out->timing.ntp_time_ms = frame.ntp_time_ms();
    out->timing.rtp_timestamp = frame.rtp_timestamp();
    out->timing.color_space = frame.color_space();
    return S_OK;
  }

  void Reset() {
    scaled_ = nullptr;
    buffers_.Reset();
  }

 private:
  scoped_refptr<I420Buffer> scaled_;  // only used until it is in the encoder's buffer
  WmfInputBuffers buffers_;
};

// The frames inside the encoder, to match what comes out to the frame it was made from.
class WmfFrameTimings {
 public:
  void Add(LONGLONG sample_time, const WmfFrameTiming& timing) {
    inside_[sample_time] = timing;
    last_ = timing;
    while (inside_.size() > kMost) inside_.erase(inside_.begin());
  }

  // Anything older than the frame that came out was dropped by the encoder.
  WmfFrameTiming Take(LONGLONG sample_time) {
    auto it = inside_.find(sample_time);
    if (it == inside_.end()) return last_;
    const WmfFrameTiming timing = it->second;
    inside_.erase(inside_.begin(), std::next(it));
    return timing;
  }

  void Reset() {
    inside_.clear();
    last_ = WmfFrameTiming();
  }

 private:
  static constexpr size_t kMost = 64;

  std::map<LONGLONG, WmfFrameTiming> inside_;
  WmfFrameTiming last_;
};

}  // namespace webrtc

#endif  // LIB_WEBRTC_WIN_WMF_INPUT_H_
