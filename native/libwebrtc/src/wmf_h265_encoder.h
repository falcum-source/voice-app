// Copyright 2024 libwebrtc project authors. All rights reserved.
// SPDX-License-Identifier: BSD-3-Clause

// Destinova: H.265 encoding on the graphics card for shared screens. webrtc-sdk/libwebrtc's own encoder with our changes
// in place; apply.py puts it over the library's. What is different, and why:
// - The real-time settings go in before the media types too, as some encoders only take them then. Without them the
//   graphics card's encoder held frames back (B-frames, no low-latency mode).
// - A key frame every two seconds, in case the driver ignores a request for one (H.264 and AV1 use a longer spacing).
// - Every key frame carries the stream's parameter sets (VPS, SPS, PPS). NVIDIA's encoder puts them only before the first
//   one, so whoever started watching later saw black. The voice server also only starts a stream at such a key frame.
// - The level fits the picture's size and frame rate (H.265 table A.8). The library always asked for 4.0: 1080p at 30.
// - The encoder is shut down when released (IMFShutdown). Left out, it keeps its place on the graphics card (NVIDIA cards
//   give out only a few), and after a few viewers came and went no new one could start.
// - Starting it never fails for WebRTC, which answers a failed start by sending VP8, a codec the voice server doesn't
//   pass on for a stream announced as H.265 (viewers saw black). Every hardware encoder Windows lists is tried, NVIDIA's
//   first, then the first once more after a moment. If none starts, the encoder stays quiet and its name says why
//   ("H265 encoder not running (...)"): the app reads that and shares in H.264 instead.

#ifndef LIB_WEBRTC_WIN_WMF_H265_ENCODER_H_
#define LIB_WEBRTC_WIN_WMF_H265_ENCODER_H_

#include <d3d11.h>
#include <mfapi.h>
#include <mferror.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <wrl/client.h>

#include <map>
#include <memory>
#include <string>
#include <vector>

#include "src/win/wmf_video_io.h"
#include "api/video/i420_buffer.h"
#include "api/video/video_frame.h"
#include "api/video_codecs/video_codec.h"
#include "api/video_codecs/video_encoder.h"
#include "common_video/h265/h265_bitstream_parser.h"
#include "rtc_base/synchronization/mutex.h"

namespace webrtc {

class WmfH265Encoder : public VideoEncoder {
 public:
  explicit WmfH265Encoder(const VideoCodec& codec);
  ~WmfH265Encoder() override;

  static std::unique_ptr<WmfH265Encoder> Create(const VideoCodec& codec);
  static bool IsSupported();

  int InitEncode(const VideoCodec* codec_settings,
                 const Settings& settings) override;
  int Encode(const VideoFrame& input_image,
             const std::vector<VideoFrameType>* frame_types) override;
  int RegisterEncodeCompleteCallback(EncodedImageCallback* callback) override;
  void SetRates(const RateControlParameters& parameters) override;
  EncoderInfo GetEncoderInfo() const override;
  int Release() override;

 private:
  HRESULT InitMediaFoundation();
  HRESULT CreateHEVCEncoder();
  HRESULT ConfigureInputType();
  HRESULT ConfigureOutputType();
  HRESULT ConfigureRateControl();
  HRESULT ProcessInput(const VideoFrame& frame);
  HRESULT ProcessOutput();
  // Async (hardware) MFT helpers. Hardware HEVC encoders are asynchronous
  // MFTs: they must be unlocked and driven through their event queue instead
  // of the plain ProcessInput()/ProcessOutput() polling loop.
  HRESULT PumpEvent(bool wait);
  HRESULT EncodeAsync(const VideoFrame& frame);
  int32_t NextNaluPosition(uint8_t* buffer, size_t buffer_size,
                           uint8_t* sc_length);

  // Timing metadata for a frame handed to the MFT, keyed by the sample time
  // so that output samples can be matched back to their input frame.
  struct FrameTiming {
    int64_t timestamp_us = 0;
    int64_t ntp_time_ms = 0;
    uint32_t rtp_timestamp = 0;
  };

  EncodedImageCallback* callback_ = nullptr;
  VideoCodec codec_settings_;
  int32_t width_ = 0;
  int32_t height_ = 0;
  uint32_t target_bitrate_bps_ = 0;
  uint32_t max_bitrate_bps_ = 0;
  uint32_t frame_rate_ = 30;
  bool initialized_ = false;
  bool mf_started_ = false;
  bool com_initialized_ = false;

  Microsoft::WRL::ComPtr<IMFTransform> encoder_;
  Microsoft::WRL::ComPtr<IMFMediaEventGenerator> event_generator_;
  Microsoft::WRL::ComPtr<IMFMediaType> input_type_;
  Microsoft::WRL::ComPtr<IMFMediaType> output_type_;

  // True when the activated MFT is an asynchronous (hardware) transform.
  bool is_async_ = false;
  // Number of METransformNeedInput events received but not yet consumed.
  int pending_input_requests_ = 0;
  std::map<LONGLONG, FrameTiming> frame_timing_;
  FrameTiming last_timing_;

  DWORD input_stream_id_ = 0;
  DWORD output_stream_id_ = 0;

  scoped_refptr<I420Buffer> scaled_;
  WmfOutputBuffer output_buffer_;
  H265BitstreamParser bitstream_parser_;
  // Destinova: the last parameter sets (without start codes), for key frames that come without them.
  std::vector<uint8_t> vps_, sps_, pps_, with_params_;
  // Destinova: where the last key frame got them (0 none yet, 1 its own, 2 an earlier key frame,
  // 3 the output type, 4 nowhere); shown in the encoder name.
  int params_state_ = 0;
  // Destinova: starting the encoder. InitEncodeOnce tries the encoder numbered mft_index_
  // of mft_count_; trouble_ collects what failed; dead_ when none could be started.
  int InitEncodeOnce(const VideoCodec* codec_settings,
                     const Settings& settings);
  void Trouble(const char* step, HRESULT hr);
  UINT32 mft_index_ = 0;
  UINT32 mft_count_ = 0;
  int64_t blocked_since_ms_ = -1;
  bool key_frame_owed_ = false;
  std::string gop_note_;
  std::string mft_name_;
  std::string trouble_;
  bool dead_ = false;
};

}  // namespace webrtc

#endif  // LIB_WEBRTC_WIN_WMF_H265_ENCODER_H_
