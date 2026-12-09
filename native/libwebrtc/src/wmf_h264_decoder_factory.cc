// Destinova: see wmf_h264_decoder_factory.h.

#include "src/win/wmf_h264_decoder_factory.h"

#include <optional>
#include <string>
#include <vector>

#include "absl/strings/match.h"
#include "api/environment/environment.h"
#include "api/video_codecs/sdp_video_format.h"
#include "api/video_codecs/video_decoder_software_fallback_wrapper.h"
#include "media/base/media_constants.h"
#include "src/win/wmf_h264_decoder.h"

namespace webrtc {
namespace {

class WmfH264VideoDecoderFactory : public VideoDecoderFactory {
 public:
  explicit WmfH264VideoDecoderFactory(
      std::unique_ptr<VideoDecoderFactory> builtin)
      : builtin_(std::move(builtin)) {}

  std::vector<SdpVideoFormat> GetSupportedFormats() const override {
    return builtin_->GetSupportedFormats();
  }

  CodecSupport QueryCodecSupport(
      const SdpVideoFormat& format,
      bool reference_scaling,
      std::optional<Resolution> resolution) const override {
    return builtin_->QueryCodecSupport(format, reference_scaling, resolution);
  }

  std::unique_ptr<VideoDecoder> Create(const Environment& env,
                                       const SdpVideoFormat& format) override {
    std::unique_ptr<VideoDecoder> software = builtin_->Create(env, format);
    VideoCodecType codec = kVideoCodecGeneric;
    if (absl::EqualsIgnoreCase(format.name, kH264CodecName)) {
      codec = kVideoCodecH264;
    } else if (absl::EqualsIgnoreCase(format.name, kH265CodecName)) {
      codec = kVideoCodecH265;
    }
    if (!software || codec == kVideoCodecGeneric ||
        !WmfH264Decoder::IsSupported(codec)) {
      return software;
    }
    // The graphics card first; the processor (FFmpeg for H.264, Windows' own decoder for H.265) if it can't start
    // this video or fails on it.
    return CreateVideoDecoderSoftwareFallbackWrapper(
        env, std::move(software), std::make_unique<WmfH264Decoder>(codec));
  }

 private:
  std::unique_ptr<VideoDecoderFactory> builtin_;
};

}  // namespace

std::unique_ptr<VideoDecoderFactory> CreateWmfH264DecoderFactory(
    std::unique_ptr<VideoDecoderFactory> builtin) {
  return std::make_unique<WmfH264VideoDecoderFactory>(std::move(builtin));
}

}  // namespace webrtc
