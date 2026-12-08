// Destinova: H.264 encoding on the graphics card (NVIDIA NVENC, AMD, Intel) through Windows Media Foundation, for
// shared screens. Based on wmf_h265_encoder.{h,cc} from webrtc-sdk/libwebrtc (BSD-3-Clause).
// Only hardware encoders are used. Anything that fails falls back to the CPU encoder (OpenH264): see
// wmf_h264_factory.cc.
// Frames on the graphics card (d3d11_video.h) are encoded there, scaled to this encoder's size there; others are
// uploaded. Without the shared device (or an encoder on its card), frames come from main memory as before.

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
#include <string>
#include <vector>

#include "api/video/color_space.h"
#include "api/video/video_frame.h"
#include "api/video_codecs/video_codec.h"
#include "api/video_codecs/video_encoder.h"
#include "common_video/h264/h264_bitstream_parser.h"
#include "src/win/d3d11_video.h"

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
  // Makes and starts the encoder, reading frames on `video`'s device (null: from main memory).
  HRESULT SetUp(D3D11Video* video);
  // Shuts the encoder down (Media Foundation stays started).
  void ResetEncoder();
  HRESULT CreateEncoder(D3D11Video* video);
  HRESULT ConfigureOutputType();
  HRESULT ConfigureInputType();
  void ConfigureCodecApi();
  HRESULT ProcessInput(const VideoFrame& frame);
  // The frame as NV12 on video_'s device at this encoder's size.
  scoped_refptr<D3D11NV12Buffer> OnCard(scoped_refptr<VideoFrameBuffer> buffer);
  HRESULT ProcessOutput();
  HRESULT PumpEvent(bool wait);
  HRESULT EncodeAsync(const VideoFrame& frame);
  void Deliver(const uint8_t* data, size_t size, LONGLONG sample_time);

  struct FrameTiming {
    int64_t timestamp_us = 0;
    int64_t ntp_time_ms = 0;
    uint32_t rtp_timestamp = 0;
    std::optional<ColorSpace> color_space;
    // A frame on the graphics card, kept until it's encoded (its texture is reused after).
    scoped_refptr<VideoFrameBuffer> held;
  };

  EncodedImageCallback* callback_ = nullptr;
  VideoCodec codec_settings_;
  int32_t width_ = 0;
  int32_t height_ = 0;
  uint32_t target_bitrate_bps_ = 0;
  uint32_t frame_rate_ = 30;
  bool initialized_ = false;
  bool mf_started_ = false;
  bool com_initialized_ = false;
  std::string name_;

  Microsoft::WRL::ComPtr<IMFTransform> encoder_;
  Microsoft::WRL::ComPtr<IMFMediaEventGenerator> event_generator_;
  Microsoft::WRL::ComPtr<IMFMediaType> input_type_;
  Microsoft::WRL::ComPtr<IMFMediaType> output_type_;

  bool is_async_ = false;
  // Frames are read on the graphics card (video_'s device).
  D3D11Video* video_ = nullptr;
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
