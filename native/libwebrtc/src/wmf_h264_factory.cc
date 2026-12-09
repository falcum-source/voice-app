// Destinova: see wmf_h264_factory.h.

#include "src/win/wmf_h264_factory.h"

#include <string>

#include "absl/strings/match.h"
#include "api/environment/environment.h"
#include "api/video_codecs/sdp_video_format.h"
#include "media/base/media_constants.h"
#include "media/engine/simulcast_encoder_adapter.h"
#include "rtc_base/logging.h"
#include "src/win/wmf_h264_encoder.h"

namespace webrtc {
namespace {

bool IsH264Mode1(const SdpVideoFormat& format) {
  if (!absl::EqualsIgnoreCase(format.name, kH264CodecName)) return false;
  auto it = format.parameters.find(kH264FmtpPacketizationMode);
  return it != format.parameters.end() && it->second == "1";
}

bool IsH265(const SdpVideoFormat& format) {
  return absl::EqualsIgnoreCase(format.name, kH265CodecName);
}

// Makes only the hardware encoder; SimulcastEncoderAdapter pairs each with a fallback from `builtin`.
class HardwareH264Factory : public VideoEncoderFactory {
 public:
  HardwareH264Factory(std::vector<SdpVideoFormat> formats,
                      VideoCodecType codec)
      : formats_(std::move(formats)), codec_(codec) {}

  std::unique_ptr<VideoEncoder> Create(const Environment& env,
                                       const SdpVideoFormat& format) override {
    return std::make_unique<WmfH264Encoder>(codec_);
  }

  std::vector<SdpVideoFormat> GetSupportedFormats() const override {
    return formats_;
  }

 private:
  std::vector<SdpVideoFormat> formats_;
  VideoCodecType codec_;
};

class WmfH264VideoEncoderFactory : public VideoEncoderFactory {
 public:
  explicit WmfH264VideoEncoderFactory(
      std::unique_ptr<VideoEncoderFactory> builtin)
      : builtin_(std::move(builtin)) {
    std::string name;
    supported_ = WmfH264Encoder::IsSupported(kVideoCodecH264, &name);
    if (supported_) {
      RTC_LOG(LS_INFO) << "Hardware H.264 encoder: " << name;
      std::vector<SdpVideoFormat> h264;
      for (const SdpVideoFormat& f : builtin_->GetSupportedFormats()) {
        if (IsH264Mode1(f)) h264.push_back(f);
      }
      hardware_ = std::make_unique<HardwareH264Factory>(std::move(h264),
                                                        kVideoCodecH264);
    } else {
      RTC_LOG(LS_INFO) << "No hardware H.264 encoder; H.264 uses OpenH264.";
    }
    // H.265 (only offered by `builtin` where Windows has an H.265 encoder): the same settings as H.264, falling back
    // to `builtin`'s H.265 encoder (Windows' own settings).
    std::string h265_name;
    h265_supported_ = WmfH264Encoder::IsSupported(kVideoCodecH265, &h265_name);
    if (h265_supported_) {
      RTC_LOG(LS_INFO) << "Hardware H.265 encoder: " << h265_name;
      std::vector<SdpVideoFormat> h265;
      for (const SdpVideoFormat& f : builtin_->GetSupportedFormats()) {
        if (IsH265(f)) h265.push_back(f);
      }
      hardware_h265_ = std::make_unique<HardwareH264Factory>(std::move(h265),
                                                             kVideoCodecH265);
    }
  }

  std::unique_ptr<VideoEncoder> Create(const Environment& env,
                                       const SdpVideoFormat& format) override {
    if (supported_ && IsH264Mode1(format)) {
      // One hardware encoder per simulcast layer, each falling back to the builtin (CPU) encoder on its own.
      return std::make_unique<SimulcastEncoderAdapter>(env, hardware_.get(),
                                                       builtin_.get(), format);
    }
    if (h265_supported_ && IsH265(format)) {
      return std::make_unique<SimulcastEncoderAdapter>(
          env, hardware_h265_.get(), builtin_.get(), format);
    }
    return builtin_->Create(env, format);
  }

  std::vector<SdpVideoFormat> GetSupportedFormats() const override {
    return builtin_->GetSupportedFormats();
  }

  CodecSupport QueryCodecSupport(
      const SdpVideoFormat& format,
      std::optional<std::string> scalability_mode) const override {
    if (((supported_ && IsH264Mode1(format)) ||
         (h265_supported_ && IsH265(format))) &&
        !scalability_mode) {
      return {.is_supported = true, .is_power_efficient = true};
    }
    return builtin_->QueryCodecSupport(format, scalability_mode);
  }

 private:
  std::unique_ptr<VideoEncoderFactory> builtin_;
  std::unique_ptr<HardwareH264Factory> hardware_;
  std::unique_ptr<HardwareH264Factory> hardware_h265_;
  bool supported_ = false;
  bool h265_supported_ = false;
};

}  // namespace

std::unique_ptr<VideoEncoderFactory> CreateWmfH264EncoderFactory(
    std::unique_ptr<VideoEncoderFactory> builtin) {
  return std::make_unique<WmfH264VideoEncoderFactory>(std::move(builtin));
}

}  // namespace webrtc
