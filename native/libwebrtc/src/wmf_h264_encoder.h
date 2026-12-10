// Destinova: H.264 encoding on the graphics card (NVIDIA NVENC, AMD, Intel) through Windows Media Foundation, for
// shared screens. Based on wmf_h265_encoder.{h,cc} from webrtc-sdk/libwebrtc (BSD-3-Clause).
// Only hardware encoders are used. Anything that fails falls back to the CPU encoder (OpenH264): see
// wmf_h264_factory.cc.

#ifndef LIB_WEBRTC_WIN_WMF_H264_ENCODER_H_
#define LIB_WEBRTC_WIN_WMF_H264_ENCODER_H_

#include <d3d11.h>
#include <mfapi.h>
#include <mferror.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <wrl/client.h>

#include <map>
#include <optional>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

#include "api/video/color_space.h"
#include "api/video/video_frame.h"
#include "api/video_codecs/video_codec.h"
#include "api/video_codecs/video_encoder.h"
#include "common_video/h264/h264_bitstream_parser.h"

namespace webrtc {

class WmfH264Encoder : public VideoEncoder {
 public:
  WmfH264Encoder();
  ~WmfH264Encoder() override;

  // Whether this computer has a hardware H.264 encoder (and which, for the log).
  static bool IsSupported(std::string* name = nullptr);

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
  HRESULT CreateEncoder();
  HRESULT ConfigureOutputType();
  HRESULT ConfigureInputType();
  void ConfigureCodecApi();
  HRESULT ProcessInput(const VideoFrame& frame);
  HRESULT ProcessOutput();
  HRESULT PumpEvent(bool wait);
  HRESULT EncodeAsync(const VideoFrame& frame);
  void Deliver(const uint8_t* data, size_t size, LONGLONG sample_time);
  void KeepBitrate(size_t bytes, int qp, int64_t time_us);
  // Gives the encoder a new bitrate (and its buffer); at most every few seconds unless [urgent] (see SetRates).
  // False when it was too soon.
  bool TellEncoderBitrate(uint32_t bps, bool urgent);
  void CountKeyFrame();

  struct FrameTiming {
    int64_t timestamp_us = 0;
    int64_t ntp_time_ms = 0;
    uint32_t rtp_timestamp = 0;
    std::optional<ColorSpace> color_space;
  };

  EncodedImageCallback* callback_ = nullptr;
  VideoCodec codec_settings_;
  int32_t width_ = 0;
  int32_t height_ = 0;
  uint32_t target_bitrate_bps_ = 0;
  uint32_t frame_rate_ = 30;
  // What the encoder is told to send, kept near what WebRTC asks for by what it really sends (see KeepBitrate).
  uint32_t encoder_bitrate_bps_ = 0;
  int64_t window_start_us_ = -1;
  size_t window_bytes_ = 0;
  int window_qp_sum_ = 0;
  int window_qp_count_ = 0;
  // When the encoder last got a new bitrate (steady clock, us; -1: not yet). NVIDIA's encoder seems to start over
  // with a key frame on each change, so changes are kept rare.
  int64_t last_bitrate_change_us_ = -1;
  // Why key frames came, for the first 30 seconds (shown once in the encoder's name, so performance reports say it).
  bool key_frame_asked_ = false;
  int64_t first_frame_us_ = -1;
  int keys_asked_ = 0;
  int keys_after_bitrate_ = 0;
  int keys_other_ = 0;
  int bitrate_changes_ = 0;
  bool key_note_done_ = false;
  mutable std::mutex name_mutex_;
  std::string name_note_;
  bool initialized_ = false;
  bool mf_started_ = false;
  bool com_initialized_ = false;
  std::string name_;

  Microsoft::WRL::ComPtr<IMFTransform> encoder_;
  Microsoft::WRL::ComPtr<IMFMediaEventGenerator> event_generator_;
  Microsoft::WRL::ComPtr<IMFMediaType> input_type_;
  Microsoft::WRL::ComPtr<IMFMediaType> output_type_;

  bool is_async_ = false;
  int pending_input_requests_ = 0;
  std::map<LONGLONG, FrameTiming> frame_timing_;
  FrameTiming last_timing_;

  DWORD input_stream_id_ = 0;
  DWORD output_stream_id_ = 0;

  // The last SPS and PPS seen, put in front of a key frame that comes without them (every key frame needs them).
  std::vector<uint8_t> sps_;
  std::vector<uint8_t> pps_;
  std::vector<uint8_t> out_;
  H264BitstreamParser bitstream_parser_;
};

}  // namespace webrtc

#endif  // LIB_WEBRTC_WIN_WMF_H264_ENCODER_H_
