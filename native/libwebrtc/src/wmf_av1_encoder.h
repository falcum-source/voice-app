// Destinova: AV1 encoding on the graphics card through Windows Media Foundation, for shared screens: NVIDIA RTX 40
// and newer, AMD RX 7000 and newer, Intel Arc and newer built-in graphics. Sharper than H.264 and H.265 at the same
// bitrate. wmf_h264_encoder.{h,cc} for AV1 (based on wmf_h265_encoder.{h,cc} from webrtc-sdk/libwebrtc,
// BSD-3-Clause). Only hardware encoders are used; one layer, no smaller copies. Anything that fails falls back to
// WebRTC's own AV1 encoder on the processor (far too heavy for a game; the app sees it by its name and shares in
// another codec instead): see wmf_av1_factory.cc.

#ifndef LIB_WEBRTC_WIN_WMF_AV1_ENCODER_H_
#define LIB_WEBRTC_WIN_WMF_AV1_ENCODER_H_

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
#include "src/win/wmf_rate_cap.h"

namespace webrtc {

class WmfAv1Encoder : public VideoEncoder {
 public:
  WmfAv1Encoder();
  ~WmfAv1Encoder() override;

  // Whether this computer has a hardware AV1 encoder (and which, for the log).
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
  HRESULT StartEncoder(bool settings_first);
  HRESULT ConfigureOutputType();
  HRESULT ConfigureInputType();
  void ConfigureCodecApi();
  uint32_t CapLimit(uint32_t wanted_bps) const;
  void AskEncoderFor(int percent);
  HRESULT ProcessInput(const VideoFrame& frame);
  HRESULT ProcessOutput();
  HRESULT PumpEvent(bool wait);
  HRESULT EncodeAsync(const VideoFrame& frame);
  void Deliver(const uint8_t* data, size_t size, LONGLONG sample_time, bool clean_point, int qp);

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

  // The last sequence header seen (the whole OBU), put in front of a key frame that comes without one.
  std::vector<uint8_t> sequence_header_;
  std::vector<uint8_t> out_;

  // The hard limit on what goes out (wmf_rate_cap.h): the percent of the bitrate the encoder is asked for now, a key
  // frame that was asked for while frames were left out, and what the limit did so far, for the encoder's name.
  WmfRateCap cap_;

  // Whether the real-time settings went in before the formats too (see StartEncoder), how many frames came out
  // since the start, and a word for the encoder's name when the encoder only started the old way.
  bool settings_first_ = false;
  int delivered_ = 0;
  std::string start_note_;

  // What came out in the last half minute, for the encoder's name (to find what makes a stream skip): frames that
  // start anew without being key frames, frames that only show an earlier one again, the longest wait between two
  // frames and the biggest frame that wasn't a key frame.
  int seen_intra_ = 0;
  int seen_repeats_ = 0;
  int64_t seen_longest_ms_ = 0;
  size_t seen_biggest_ = 0;
  int seen_frames_ = 0;
  int64_t seen_last_ms_ = 0;
  int64_t seen_since_ms_ = 0;
  std::string seen_note_;
  // More of the same, to find a skip viewers see about once a second: frames made but not shown, frames with the
  // time of the one before or a frame's time late, waits of over 25 ms between two frames coming out, frames much
  // bigger or smaller than the ones around them (and how many frames lie between two of them), the quantizer, how
  // the captured frames came in, and the sizes of the first frames of the half minute in a row.
  int seen_hidden_ = 0;
  int seen_same_time_ = 0;
  int seen_time_late_ = 0;
  int seen_waits_ = 0;
  int seen_big_ = 0;
  int seen_tiny_ = 0;
  int seen_big_gap_sum_ = 0;
  int seen_big_gaps_ = 0;
  int seen_last_big_ = -1;
  int seen_tiny_gap_sum_ = 0;
  int seen_tiny_gaps_ = 0;
  int seen_last_tiny_ = -1;
  double seen_usual_size_ = 0;
  uint32_t seen_last_rtp_ = 0;
  bool seen_any_rtp_ = false;
  int seen_qp_low_ = -1;
  int seen_qp_high_ = -1;
  int64_t seen_qp_sum_ = 0;
  int seen_qp_count_ = 0;
  int in_frames_ = 0;
  int in_late_ = 0;
  int64_t in_longest_ms_ = 0;
  int64_t in_last_us_ = 0;
  std::string seen_row_;
  int seen_row_count_ = 0;
  // What the encoder says it runs with and which settings it takes, read once after it's set up.
  std::string takes_note_;
  void ReadWhatEncoderTakes();
  void ForgetSeen();
  int asked_percent_ = 100;
  bool key_frame_owed_ = false;
  std::string cap_note_;
  int cap_noted_ = 0;
  int64_t cap_noted_ms_ = 0;
  bool warned_format_ = false;
};

}  // namespace webrtc

#endif  // LIB_WEBRTC_WIN_WMF_AV1_ENCODER_H_
