#include "voice_clean_windows.h"

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <memory>
#include <variant>

// The voice engine (flutter_webrtc) shares itself with the app so its audio processing can be reached.
#include "flutter_webrtc.h"
#include "flutter_webrtc/flutter_web_r_t_c_plugin.h"
#include "rtc_audio_processing.h"
#include "voice_clean.h"

namespace voice_clean {
namespace {

// Runs on the voice engine's audio thread, on each 10 ms of microphone sound.
class Processing : public libwebrtc::RTCAudioProcessing::CustomProcessing {
 public:
  Processing() : clean_(voice_clean_create()) {}

  void Set(int strength, double volume) { voice_clean_set(clean_, strength, static_cast<float>(volume)); }

  void Initialize(int sample_rate_hz, int num_channels) override { voice_clean_reset(clean_, sample_rate_hz); }

  void Process(int num_bands, int num_frames, int buffer_size, float* buffer) override {
    // The whole band is in `buffer`, num_frames long (10 ms); the voice engine works out the rate the same way.
    const int frames = num_frames < buffer_size ? num_frames : buffer_size;
    voice_clean_process(clean_, buffer, frames, num_frames * 100);
  }

  void Reset(int new_rate) override { voice_clean_reset(clean_, new_rate); }

  // Kept for as long as the app runs (the voice engine may still be using it), so nothing to free here.
  void Release() override {}

 private:
  VoiceClean* clean_;
};

// Never freed: the voice engine holds a plain pointer to it until the app closes.
Processing* processing = nullptr;
bool attached = false;
std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel;

int IntArg(const flutter::EncodableMap& args, const char* key, int fallback) {
  const auto found = args.find(flutter::EncodableValue(key));
  if (found == args.end()) return fallback;
  if (const auto* v = std::get_if<int32_t>(&found->second)) return *v;
  if (const auto* v = std::get_if<int64_t>(&found->second)) return static_cast<int>(*v);
  return fallback;
}

double DoubleArg(const flutter::EncodableMap& args, const char* key, double fallback) {
  const auto found = args.find(flutter::EncodableValue(key));
  if (found == args.end()) return fallback;
  if (const auto* v = std::get_if<double>(&found->second)) return *v;
  if (const auto* v = std::get_if<int32_t>(&found->second)) return *v;
  return fallback;
}

// Sets the clean-up, plugging it into the voice engine the first time. Called once you're in voice, when the voice
// engine has started (starting it here first would skip the settings LiveKit starts it with).
bool Apply(int strength, double volume) {
  if (!processing) processing = new Processing();
  processing->Set(strength, volume);
  if (attached) return true;
  auto* webrtc = FlutterWebRTCPluginSharedInstance();
  if (!webrtc) return false;
  auto audio = webrtc->audio_processing();
  if (!audio.get()) return false;
  audio->SetCapturePostProcessing(processing);
  attached = true;
  return true;
}

}  // namespace

void Register(flutter::BinaryMessenger* messenger) {
  channel = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "destinova/voice_clean", &flutter::StandardMethodCodec::GetInstance());
  channel->SetMethodCallHandler(
      [](const flutter::MethodCall<flutter::EncodableValue>& call,
         std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
        if (call.method_name() != "set" || !args) {
          result->NotImplemented();
          return;
        }
        result->Success(flutter::EncodableValue(Apply(IntArg(*args, "strength", 2), DoubleArg(*args, "volume", 1))));
      });
}

void Unregister() { channel = nullptr; }

}  // namespace voice_clean
