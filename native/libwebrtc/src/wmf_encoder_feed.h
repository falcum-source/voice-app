// Destinova: gives frames to a graphics card's encoder and has each encoded one collected the moment it's ready, the same
// for H.264, H.265 and AV1. See wmf_event_pump.h for why, and wmf_frame_queue.h for what happens while it's busy.
//
// Frames go in on WebRTC's encoder thread and come out on Windows'. The owner's lock guards what both use: the encoder
// itself once it runs, what is in here, and whatever the owner touches while collecting.

#ifndef LIB_WEBRTC_WIN_WMF_ENCODER_FEED_H_
#define LIB_WEBRTC_WIN_WMF_ENCODER_FEED_H_

#include <codecapi.h>
#include <mftransform.h>
#include <wmcodecdsp.h>

#include <functional>
#include <mutex>
#include <string>
#include <utility>

#include "rtc_base/time_utils.h"
#include "src/win/wmf_event_pump.h"
#include "src/win/wmf_frame_queue.h"
#include "src/win/wmf_input.h"

namespace webrtc {

class WmfEncoderFeed {
 public:
  // Takes one encoded frame out of the encoder and hands it on. Called without the lock. MF_E_TRANSFORM_NEED_MORE_INPUT:
  // there was none.
  using Collect = std::function<HRESULT()>;

  explicit WmfEncoderFeed(std::mutex& lock) : lock_(lock) {}
  ~WmfEncoderFeed() { Stop(); }

  // [events] is null for an encoder that works while it's called (the ones that aren't on a graphics card).
  HRESULT Start(IMFTransform* encoder, IMFMediaEventGenerator* events, DWORD input_stream, Collect collect) {
    Stop();
    encoder_ = encoder;
    async_ = events != nullptr;
    input_stream_ = input_stream;
    collect_ = std::move(collect);
    if (!async_) return S_OK;
    // The graphics card does the work: what's left on this thread is a few milliseconds a frame, which a game that keeps
    // every processor core busy would put off. (An encoder on the processor would take that from the game.)
    const int priority = GetThreadPriority(GetCurrentThread());
    if (priority != THREAD_PRIORITY_ERROR_RETURN && priority < THREAD_PRIORITY_HIGHEST &&
        SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_HIGHEST)) {
      raised_thread_ = GetCurrentThreadId();
      priority_before_ = priority;
    }
    return events_.Start(events, [this](MediaEventType type, HRESULT status) {
      const HRESULT hr = OnEvent(type, status);
      if (FAILED(hr)) {
        std::lock_guard<std::mutex> hold(lock_);
        failure_ = hr;
      }
      return hr;
    });
  }

  // Nothing is collected after this. Not with the lock held.
  void Stop() {
    events_.Stop();
    if (raised_thread_ == GetCurrentThreadId()) SetThreadPriority(GetCurrentThread(), priority_before_);
    raised_thread_ = 0;
    std::lock_guard<std::mutex> hold(lock_);
    encoder_.Reset();
    collect_ = nullptr;
    failure_ = S_OK;
    queue_ = {};
    timings_.Reset();
    input_maker_.Reset();
  }

  // One frame, on WebRTC's encoder thread and without the lock. S_FALSE: the encoder didn't take it. A failure means the
  // encoder has to be started again.
  HRESULT Encode(const VideoFrame& frame, int width, int height, uint32_t frame_rate, uint32_t encoder_bps,
                 bool key_frame) {
    {
      std::lock_guard<std::mutex> hold(lock_);
      if (FAILED(failure_)) return failure_;
    }
    WmfInput input;
    HRESULT hr = input_maker_.Make(frame, width, height, frame_rate, &input);
    if (FAILED(hr)) return hr;
    input.timing.encoder_bps = encoder_bps;
    if (!async_) return EncodeNow(input, key_frame);
    const int64_t now_ms = webrtc::TimeMillis();
    std::lock_guard<std::mutex> hold(lock_);
    if (FAILED(failure_)) return failure_;
    queue_.Offer(now_ms, std::move(input), key_frame);
    hr = HandOver(now_ms);
    return SUCCEEDED(hr) && queue_.Stuck(now_ms) ? E_FAIL : hr;
  }

  // With the lock held: what the encoded frame with this time was made from, and how busy the encoder was so far.
  WmfFrameTiming TimingOf(LONGLONG sample_time) { return timings_.Take(sample_time); }
  std::string Note() const { return queue_.Note(); }
  int Count() const { return queue_.Count(); }

 private:
  // With the lock held.
  HRESULT Submit(const WmfInput& input, bool key_frame) {
    if (key_frame) {
      Microsoft::WRL::ComPtr<ICodecAPI> api;
      if (SUCCEEDED(encoder_.As(&api))) {
        VARIANT value;
        VariantInit(&value);
        value.vt = VT_UI4;
        value.ulVal = 1;
        api->SetValue(&CODECAPI_AVEncVideoForceKeyFrame, &value);
      }
    }
    const HRESULT hr = encoder_->ProcessInput(input_stream_, input.sample.Get(), 0);
    if (SUCCEEDED(hr)) timings_.Add(input.sample_time, input.timing);
    return hr;
  }

  // Gives the encoder the frames that wait, as far as it asked for them. With the lock held.
  HRESULT HandOver(int64_t now_ms) {
    HRESULT hr = S_OK;
    queue_.Hand(now_ms, [&](const WmfInput& input, bool key_frame) {
      hr = Submit(input, key_frame);
      if (hr == MF_E_NOTACCEPTING) {
        hr = S_OK;
        return WmfTaken::kBusy;
      }
      return SUCCEEDED(hr) ? WmfTaken::kYes : WmfTaken::kFailed;
    });
    return hr;
  }

  HRESULT EncodeNow(const WmfInput& input, bool key_frame) {
    for (int attempt = 0; attempt < 2; ++attempt) {
      HRESULT hr;
      {
        std::lock_guard<std::mutex> hold(lock_);
        hr = Submit(input, key_frame);
      }
      if (FAILED(hr) && hr != MF_E_NOTACCEPTING) return hr;
      while (SUCCEEDED(collect_())) {
      }
      if (SUCCEEDED(hr)) return S_OK;
    }
    return S_FALSE;
  }

  // On Windows' thread, one at a time and in order.
  HRESULT OnEvent(MediaEventType type, HRESULT status) {
    switch (type) {
      case METransformNeedInput: {
        std::lock_guard<std::mutex> hold(lock_);
        queue_.Request();
        return HandOver(webrtc::TimeMillis());
      }
      case METransformHaveOutput: {
        const HRESULT hr = collect_();
        return hr == MF_E_TRANSFORM_NEED_MORE_INPUT ? S_OK : hr;
      }
      case MEError:
        return FAILED(status) ? status : E_FAIL;
      default:
        return S_OK;
    }
  }

  std::mutex& lock_;
  Microsoft::WRL::ComPtr<IMFTransform> encoder_;
  bool async_ = false;
  DWORD raised_thread_ = 0;  // WebRTC's encoder thread, while it goes before others
  int priority_before_ = THREAD_PRIORITY_NORMAL;
  DWORD input_stream_ = 0;
  Collect collect_;
  HRESULT failure_ = S_OK;  // what went wrong on Windows' thread, for the next frame that comes in
  WmfInputMaker input_maker_;
  WmfFrameQueue<WmfInput> queue_;
  WmfFrameTimings timings_;
  WmfEventPump events_;  // last: stopped before anything it uses goes
};

}  // namespace webrtc

#endif  // LIB_WEBRTC_WIN_WMF_ENCODER_FEED_H_
