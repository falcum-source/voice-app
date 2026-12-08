// The flutter_webrtc headers go first, before anything brings in windows.h (as in flutter_webrtc's own plugin).
#include "flutter_webrtc/flutter_web_r_t_c_plugin.h"
#include "flutter_webrtc.h"

#include "mic_chain_windows.h"

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <memory>
#include <mutex>

#include "../../native/mic_chain.h"

namespace {

// Runs on the voice engine's audio thread, after its own clean-up and before the sound is sent. Only this file touches
// the microphone this way; it doesn't touch the window (see CLAUDE.md, the see-through window).
class MicChainProcessor : public libwebrtc::RTCAudioProcessing::CustomProcessing {
 public:
  MicChainProcessor() : settings_(mic_chain_defaults()) {}

  void SetSettings(const MicChainSettings& settings) {
    std::lock_guard<std::mutex> lock(mutex_);
    settings_ = settings;
    if (ready_) mic_chain_set(&chain_, &settings_);
  }

  void Initialize(int sample_rate_hz, int num_channels) override { Forget(); }
  void Reset(int new_rate) override { Forget(); }
  void Release() override { Forget(); }

  void Process(int num_bands, int num_frames, int buffer_size, float* buffer) override {
    if (!buffer || num_frames <= 0 || num_frames > 960 || num_frames > buffer_size) return;
    const float rate = num_frames * 100.0f;  // blocks are 10 ms
    std::lock_guard<std::mutex> lock(mutex_);
    if (!ready_ || chain_.rate != rate) {
      mic_chain_init(&chain_, rate, 32768, &settings_);
      ready_ = true;
    }
    mic_chain_process(&chain_, buffer, num_frames);
  }

 private:
  void Forget() {
    std::lock_guard<std::mutex> lock(mutex_);
    ready_ = false;
  }

  std::mutex mutex_;
  MicChainSettings settings_;
  MicChain chain_{};
  bool ready_ = false;
};

MicChainProcessor* g_processor = nullptr;
void* g_attached_to = nullptr;
std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> g_channel;

float Number(const flutter::EncodableMap& map, const char* key, float fallback) {
  auto it = map.find(flutter::EncodableValue(key));
  if (it == map.end()) return fallback;
  if (auto* d = std::get_if<double>(&it->second)) return static_cast<float>(*d);
  if (auto* i = std::get_if<int32_t>(&it->second)) return static_cast<float>(*i);
  if (auto* l = std::get_if<int64_t>(&it->second)) return static_cast<float>(*l);
  return fallback;
}

int Flag(const flutter::EncodableMap& map, const char* key, int fallback) {
  auto it = map.find(flutter::EncodableValue(key));
  if (it == map.end()) return fallback;
  if (auto* b = std::get_if<bool>(&it->second)) return *b ? 1 : 0;
  return fallback;
}

// Joins the voice engine's microphone processing (again if the engine changed); false if there's no engine.
bool Attach() {
  flutter_webrtc_plugin::FlutterWebRTC* webrtc = FlutterWebRTCPluginSharedInstance();
  if (!webrtc) return false;
  flutter_webrtc_plugin::FlutterWebRTCBase* base = webrtc;
  auto processing = base->audio_processing();
  if (!processing.get()) return false;
  if (processing.get() != g_attached_to) {
    processing->SetCapturePostProcessing(g_processor);
    g_attached_to = processing.get();
  }
  return true;
}

}  // namespace

void StartMicChain(flutter::BinaryMessenger* messenger) {
  if (!g_processor) g_processor = new MicChainProcessor();  // kept for the app's life: the engine holds on to it
  g_channel = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "destinova/mic", &flutter::StandardMethodCodec::GetInstance());
  g_channel->SetMethodCallHandler([](const auto& call, auto result) {
    if (call.method_name() != "chain") {
      result->NotImplemented();
      return;
    }
    MicChainSettings s = mic_chain_defaults();
    if (const auto* map = std::get_if<flutter::EncodableMap>(call.arguments())) {
      s.boost = Number(*map, "boost", s.boost);
      s.eq = Flag(*map, "eq", s.eq);
      s.eq_low_db = Number(*map, "eqLow", s.eq_low_db);
      s.eq_mid_db = Number(*map, "eqMid", s.eq_mid_db);
      s.eq_high_db = Number(*map, "eqHigh", s.eq_high_db);
      s.level = Flag(*map, "level", s.level);
      s.level_target_db = Number(*map, "levelTarget", s.level_target_db);
      s.level_max_db = Number(*map, "levelMax", s.level_max_db);
      s.gate_db = Number(*map, "gate", s.gate_db);
      s.comp = Flag(*map, "comp", s.comp);
      s.comp_threshold_db = Number(*map, "compThreshold", s.comp_threshold_db);
      s.comp_ratio = Number(*map, "compRatio", s.comp_ratio);
    }
    g_processor->SetSettings(s);
    result->Success(flutter::EncodableValue(Attach()));
  });
}
