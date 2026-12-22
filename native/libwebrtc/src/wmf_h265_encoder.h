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
// - What goes out has a hard limit, as in H.264 and AV1 (wmf_rate_cap.h).

#ifndef LIB_WEBRTC_WIN_WMF_H265_ENCODER_H_
#define LIB_WEBRTC_WIN_WMF_H265_ENCODER_H_

#include <d3d11.h>
#include <mfapi.h>
#include <mferror.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <wrl/client.h>

#include <memory>
#include <mutex>
#include <string>
#include <vector>

#include "src/win/wmf_encoder_feed.h"
#include "src/win/wmf_rate_cap.h"
#include "src/win/wmf_video_io.h"
#include "api/video/encoded_image.h"
#include "api/video/video_frame.h"
#include "api/video_codecs/video_codec.h"
#include "api/video_codecs/video_encoder.h"
#include "common_video/h265/h265_bitstream_parser.h"
#include "modules/video_coding/include/video_codec_interface.h"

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

  // An encoded frame on its way to WebRTC.
  struct Encoded {
    EncodedImage image;
    CodecSpecificInfo info;
    bool ready = false;
  };

  HRESULT Collect();
  HRESULT ProcessOutput(Encoded* encoded);
  bool StartAgain(HRESULT hr);
  void UpdateEncoderRate();

  // Frames go in on WebRTC's encoder thread and come out on Windows' (feed_). This guards what both use: the encoder once
  // it runs, the parameter sets, the bitrate limit and the names. Not held while WebRTC gets a frame or while feed_ stops.
  mutable std::mutex lock_;

  EncodedImageCallback* callback_ = nullptr;
  VideoCodec codec_settings_;
  int32_t width_ = 0;
  int32_t height_ = 0;
  uint32_t target_bitrate_bps_ = 0;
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

  DWORD input_stream_id_ = 0;
  DWORD output_stream_id_ = 0;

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
  // Destinova: the hard limit on what goes out (wmf_rate_cap.h), the bitrate the encoder is asked for now, the key frames
  // asked for, what the limit and a busy encoder did so far (for the encoder's name), and whether it is worth starting
  // again when it stops working.
  WmfRateCap cap_;
  WmfEncoderRate rate_;
  WmfKeyFrames key_frames_;
  std::string cap_note_;
  int cap_noted_ = 0;
  int64_t cap_noted_ms_ = 0;
  Settings settings_{Capabilities(false), 1, 0};
  bool delivered_ = false;
  int started_again_ = 0;
  int64_t started_again_ms_ = -1;
  std::string gop_note_;
  std::string mft_name_;
  std::string trouble_;
  bool dead_ = false;

  WmfEncoderFeed feed_{lock_};  // last: stopped before anything it uses goes
};

}  // namespace webrtc

#endif  // LIB_WEBRTC_WIN_WMF_H265_ENCODER_H_
