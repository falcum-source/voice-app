// The flutter_webrtc headers go first, before anything brings in windows.h (as in flutter_webrtc's own plugin).
#include "flutter_webrtc/flutter_web_r_t_c_plugin.h"
#include "flutter_webrtc.h"

#include "mic_chain_windows.h"
#include "voice_plugins.h"

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <windows.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <fstream>
#include <iterator>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

#include "../../native/mic_chain.h"
#ifdef DESTINOVA_DFN
#include "../../native/mic_chain_rs.h"
#endif
#include "../../native/mic_cleanup.h"
#include "../../native/mic_denoise.h"

namespace {

// The sound chain: the Rust copy (native/dfn/src/mic_chain.rs, the same sound sample for sample, less work per
// sample) when the Rust library is linked, which the build workflow makes sure of; else the C one (native/mic_chain.h).
#ifdef DESTINOVA_DFN
class SoundChain {
 public:
  ~SoundChain() { mic_chain_rs_free(rs_); }
  float rate() const { return rs_ ? mic_chain_rs_rate(rs_) : 0; }
  void Init(float rate, const MicChainSettings& s) {
    mic_chain_rs_free(rs_);
    rs_ = mic_chain_rs_new(rate, 32768, &s);
  }
  void Set(const MicChainSettings& s) { mic_chain_rs_set(rs_, &s); }
  void Process(float* samples, int n) { mic_chain_rs_process(rs_, samples, n); }

 private:
  MicChainRs* rs_ = nullptr;
};
#else
class SoundChain {
 public:
  float rate() const { return c_.rate; }
  void Init(float rate, const MicChainSettings& s) { mic_chain_init(&c_, rate, 32768, &s); }
  void Set(const MicChainSettings& s) { mic_chain_set(&c_, &s); }
  void Process(float* samples, int n) { mic_chain_process(&c_, samples, n); }

 private:
  MicChain c_{};
};
#endif

// Runs on the voice engine's audio thread, after its own clean-up and before the sound is sent: the app's own noise
// suppression (native/mic_cleanup.h, as the iPhone app's: the "set" call), then the sound chain (native/mic_chain.h).
// Only this file touches the microphone this way; it doesn't touch the window (see CLAUDE.md, the see-through window).
class MicChainProcessor : public libwebrtc::RTCAudioProcessing::CustomProcessing {
 public:
  MicChainProcessor() : settings_(mic_chain_defaults()) {
    mic_denoise_init(&denoise_);
    mic_denoise_set(&denoise_, 1);  // once: the 2025 RNNoise model does worse run twice
  }

  // The noise suppression's strength and noise removal (lib/audio_mode.dart, setAppMicCleanup).
  void SetCleanup(int strength, int engine, const std::string& model_dir) {
    cleanup_.Set(strength, engine, model_dir);
  }

  void SetSettings(const MicChainSettings& settings) {
    std::lock_guard<std::mutex> lock(mutex_);
    settings_ = settings;
    if (ready_) chain_.Set(settings_);
  }

  void Initialize(int sample_rate_hz, int num_channels) override { Forget(true); }
  void Reset(int new_rate) override { Forget(true); }
  void Release() override { Forget(false); }

  // A microphone is being opened or switched: hold its sound back while the engine learns (see SettleLocked).
  void Settle() {
    std::lock_guard<std::mutex> lock(mutex_);
    opened_until_ = Clock::now() + std::chrono::seconds(10);
    SettleLocked();
  }

  void Process(int num_bands, int num_frames, int buffer_size, float* buffer) override {
    if (!buffer || num_frames <= 0 || num_frames > 960 || num_frames > buffer_size) return;
    const float rate = num_frames * 100.0f;  // blocks are 10 ms
    std::lock_guard<std::mutex> lock(mutex_);
    // A microphone just opened (Dart's settle, up to 10 s before) whose sound only starts now, after a break: on a
    // rejoin the engine doesn't always start over (Initialize), and the recording began after Dart's settle had run
    // out, so the hiss went out. The time starts again from its first sound. (Not after a mute: only once per open.)
    const Clock::time_point now = Clock::now();
    if (now < opened_until_ && (last_sound_ == Clock::time_point{} || now - last_sound_ > kBreak)) {
      opened_until_ = {};
      SettleLocked();
    }
    last_sound_ = now;
    if (!ready_ || chain_.rate() != rate) {
      chain_.Init(rate, settings_);
      ready_ = true;
    }
    // The app's own noise suppression, when it's on, also keeps out the hiss while the engine learns (its noise
    // removal needs no learning, and its gate starts closed), so the settling below is only for when it's off.
    if (!cleanup_.Process(buffer, num_frames)) Settle(buffer, num_frames);
    const Clock::time_point cleaned = Clock::now();
    chain_.Process(buffer, num_frames);
    Listen(buffer, num_frames, now);
    // For the performance report: how long the clean-up and the chain took (this runs 100 times a second).
    const Clock::time_point done = Clock::now();
    const int64_t cleanup_ns = std::chrono::duration_cast<std::chrono::nanoseconds>(cleaned - now).count();
    blocks_.fetch_add(1, std::memory_order_relaxed);
    cleanup_ns_.fetch_add(cleanup_ns, std::memory_order_relaxed);
    chain_ns_.fetch_add(std::chrono::duration_cast<std::chrono::nanoseconds>(done - cleaned).count(),
                        std::memory_order_relaxed);
    if (cleanup_ns > worst_ns_.load(std::memory_order_relaxed)) worst_ns_.store(cleanup_ns, std::memory_order_relaxed);
  }

  // Whether you're talking, for your own green ring (Dart's micLoudAgo): how long ago (ms) the sound going out was
  // last loud enough to count as talking, -1 if not since the microphone opened; null (Dart) once no sound has come
  // for a while (a muted or closed microphone). Read straight from the sound, so the ring lights within a block or
  // two instead of waiting for the voice engine's stats (read a few times a second, an average over that time).
  struct Loudness {
    int64_t loud_ago_ms, heard_ago_ms;
  };
  Loudness TakeLoudness() {
    const int64_t now = NowMs();
    const int64_t loud = loud_ms_.load(std::memory_order_relaxed);
    const int64_t heard = heard_ms_.load(std::memory_order_relaxed);
    return {loud == 0 ? -1 : now - loud, heard == 0 ? -1 : now - heard};
  }

  // Since the last call: 10 ms blocks processed, the time the clean-up and the chain took in all, the clean-up's
  // longest block (all in milliseconds), and what cleans the sound (MicCleanup::Running).
  struct Timing {
    int64_t blocks;
    double cleanup_ms, chain_ms, worst_ms;
    int running;
  };
  Timing TakeTiming() {
    Timing t;
    t.blocks = blocks_.exchange(0);
    t.cleanup_ms = cleanup_ns_.exchange(0) / 1e6;
    t.chain_ms = chain_ns_.exchange(0) / 1e6;
    t.worst_ms = worst_ns_.exchange(0) / 1e6;
    t.running = cleanup_.Running();
    return t;
  }

 private:
  void Forget(bool settle) {
    std::lock_guard<std::mutex> lock(mutex_);
    ready_ = false;
    if (settle) SettleLocked();
  }

  // The engine starts its clean-up over (Initialize/Reset above) when the speakers start or change: when someone
  // joins your call, when you join one, or when you pick other speakers/headphones; and a newly opened microphone
  // (Settle, from Dart) starts it over too. Its noise suppression and echo cancelling then know nothing about your
  // room and let a loud hiss through for about two seconds while they learn. With the app's own noise suppression off,
  // RNNoise (native/mic_denoise.h, the website's and the apps' noise suppression) needs no learning, so for those
  // first 2 seconds it cleans the sound instead, with a gate that only opens for what it hears as voice (so the hiss
  // and the join chime stay out), and over the next 0.5 s the engine's own clean-up takes over again. The track stays on throughout: turning it off
  // stops the engine's learning, and the hiss came once it was back on. By the clock, so a muted microphone (whose
  // sound isn't processed) doesn't keep it for later.
  static constexpr double kDenoiseSeconds = 2.0;
  static constexpr double kHandOverSeconds = 0.5;
  // The gate (as in the iPhone app's MicCleanup.m): opens after 30 ms in a row that RNNoise hears as voice and that
  // have most of their sound in the voice's range (hiss is spread over every pitch), closes 250 ms after the voice.
  static constexpr float kVoiceChance = 0.6f;
  static constexpr float kKeepChance = 0.3f;
  static constexpr float kVoiceShare = 0.4f;
  static constexpr int kNeedBlocks = 3;
  static constexpr int kGateHoldBlocks = 25;

  void SettleLocked() {
    cleanup_.Reset();  // starts fresh too, its gate closed
    const bool was_settling = settle_until_ > Clock::now();
    settle_until_ = Clock::now() + std::chrono::duration_cast<Clock::duration>(
                                       std::chrono::duration<double>(kDenoiseSeconds + kHandOverSeconds));
    if (!was_settling) {
      gate_ = 0;
      gate_hold_ = 0;
      voice_blocks_ = 0;
    }
  }

  void Settle(float* buffer, int num_frames) {
    const double left = std::chrono::duration<double>(settle_until_ - Clock::now()).count();
    if (left <= 0) return;
    std::copy(buffer, buffer + num_frames, raw_);
    if (!mic_denoise_process(&denoise_, buffer, num_frames)) return;
    // How much of the cleaned-up sound is in the voice's range (roughly 300 to 3400 Hz).
    const float rate = num_frames * 100.0f;
    const float k_low = 1.0f - std::exp(-2.0f * 3.14159265f * 300.0f / rate);
    const float k_high = 1.0f - std::exp(-2.0f * 3.14159265f * 3400.0f / rate);
    double all = 0, voice = 0;
    for (int i = 0; i < num_frames; i++) {
      band_high_ += k_high * (buffer[i] - band_high_);  // below 3400 Hz
      band_low_ += k_low * (band_high_ - band_low_);    // and of that, below 300 Hz
      const float v = band_high_ - band_low_;
      all += static_cast<double>(buffer[i]) * buffer[i];
      voice += static_cast<double>(v) * v;
    }
    const bool voice_like = all > 0 && voice / all > kVoiceShare && denoise_.vad >= kVoiceChance;
    voice_blocks_ = voice_like ? voice_blocks_ + 1 : 0;
    if (voice_blocks_ >= kNeedBlocks || (gate_hold_ > 0 && denoise_.vad >= kKeepChance)) {
      gate_hold_ = kGateHoldBlocks;
    } else if (gate_hold_ > 0) {
      gate_hold_--;
    }
    // Opens within a block, closes over about 50 ms.
    const float gate_to = gate_hold_ > 0 ? 1.0f : 0.0f;
    const float gate_step = (gate_to - gate_) / num_frames * (gate_to > gate_ ? 1.0f : 0.2f);
    // How far the engine's own clean-up has taken over (0 to 1 over the last kHandOverSeconds).
    const float from = left >= kHandOverSeconds ? 0.0f : static_cast<float>(1.0 - left / kHandOverSeconds);
    const float step = left >= kHandOverSeconds ? 0.0f : static_cast<float>(0.01 / kHandOverSeconds) / num_frames;
    for (int i = 0; i < num_frames; i++) {
      gate_ += gate_step;
      const float own = std::min(1.0f, from + step * i);
      buffer[i] = buffer[i] * gate_ * (1.0f - own) + raw_[i] * own;
    }
  }

  std::atomic<int64_t> blocks_{0}, cleanup_ns_{0}, chain_ns_{0}, worst_ns_{0};
  std::mutex mutex_;
  MicChainSettings settings_;
  SoundChain chain_;
  bool ready_ = false;
  using Clock = std::chrono::steady_clock;
  Clock::time_point settle_until_{};
  Clock::time_point last_sound_{}, opened_until_{};
  static constexpr std::chrono::milliseconds kBreak{300};
  // The same loudness as Dart's _loudEnough (root mean square, 0 to 1), over two blocks in a row so one click
  // doesn't light the ring.
  static constexpr float kLoudEnough = 0.012f;
  static int64_t NowMs() {
    return std::chrono::duration_cast<std::chrono::milliseconds>(Clock::now().time_since_epoch()).count() + 1;
  }
  void Listen(const float* buffer, int num_frames, Clock::time_point now) {
    double sum = 0;
    for (int i = 0; i < num_frames; i++) sum += static_cast<double>(buffer[i]) * buffer[i];
    const double rms = std::sqrt(sum / num_frames) / 32768.0;
    loud_blocks_ = rms >= kLoudEnough ? loud_blocks_ + 1 : 0;
    const int64_t ms = std::chrono::duration_cast<std::chrono::milliseconds>(now.time_since_epoch()).count() + 1;
    heard_ms_.store(ms, std::memory_order_relaxed);
    if (loud_blocks_ >= 2) loud_ms_.store(ms, std::memory_order_relaxed);
  }

  std::atomic<int64_t> loud_ms_{0}, heard_ms_{0};
  int loud_blocks_ = 0;
  MicDenoise denoise_{};
  MicCleanup cleanup_;
  float raw_[MIC_DENOISE_MAX_BLOCK] = {};
  float gate_ = 0;
  int gate_hold_ = 0;
  int voice_blocks_ = 0;
  float band_low_ = 0, band_high_ = 0;
};

// Reads a file for native/mic_cleanup.h (DeepFilterNet's models): its path is UTF-8, which Windows takes as wide
// characters (a user folder's name may have letters outside the local code page).
bool ReadFileUtf8(const std::string& path, std::vector<unsigned char>* bytes) {
  const int length = MultiByteToWideChar(CP_UTF8, 0, path.c_str(), -1, nullptr, 0);
  if (length <= 0) return false;
  std::wstring wide(static_cast<size_t>(length), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, path.c_str(), -1, &wide[0], length);
  wide.resize(static_cast<size_t>(length) - 1);
  std::ifstream in(wide, std::ios::binary);
  if (!in) return false;
  bytes->assign(std::istreambuf_iterator<char>(in), std::istreambuf_iterator<char>());
  return !bytes->empty();
}

std::string Text(const flutter::EncodableMap& map, const char* key) {
  auto it = map.find(flutter::EncodableValue(key));
  if (it == map.end()) return std::string();
  if (auto* s = std::get_if<std::string>(&it->second)) return *s;
  return std::string();
}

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
  // Not before the voice plugins have started: calling into them would load them (voice_plugins.h).
  if (!voice_plugins::Loaded()) return false;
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
  MicCleanup::SetFileReader(ReadFileUtf8);
  if (!g_processor) g_processor = new MicChainProcessor();  // kept for the app's life: the engine holds on to it
  g_channel = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "destinova/mic", &flutter::StandardMethodCodec::GetInstance());
  g_channel->SetMethodCallHandler([](const auto& call, auto result) {
    if (call.method_name() == "set") {
      // The noise suppression: {"strength": 0 to 3, "engine": 0 to 2, "modelDir": DeepFilterNet's models' folder, once
      // they're fetched} (lib/audio_mode.dart).
      int strength = 0, engine = 0;
      std::string model_dir;
      if (const auto* map = std::get_if<flutter::EncodableMap>(call.arguments())) {
        strength = static_cast<int>(Number(*map, "strength", 0));
        engine = static_cast<int>(Number(*map, "engine", 0));
        model_dir = Text(*map, "modelDir");
      }
      g_processor->SetCleanup(strength, engine, model_dir);
      result->Success(flutter::EncodableValue(Attach()));
      return;
    }
    if (call.method_name() == "timing") {
      const MicChainProcessor::Timing t = g_processor->TakeTiming();
      result->Success(flutter::EncodableValue(flutter::EncodableMap{
          {flutter::EncodableValue("blocks"), flutter::EncodableValue(t.blocks)},
          {flutter::EncodableValue("cleanupMs"), flutter::EncodableValue(t.cleanup_ms)},
          {flutter::EncodableValue("chainMs"), flutter::EncodableValue(t.chain_ms)},
          {flutter::EncodableValue("worstMs"), flutter::EncodableValue(t.worst_ms)},
          {flutter::EncodableValue("running"), flutter::EncodableValue(t.running)},
      }));
      return;
    }
    if (call.method_name() == "loudness") {
      const MicChainProcessor::Loudness l = g_processor->TakeLoudness();
      result->Success(flutter::EncodableValue(flutter::EncodableMap{
          {flutter::EncodableValue("loudAgo"), flutter::EncodableValue(l.loud_ago_ms)},
          {flutter::EncodableValue("heardAgo"), flutter::EncodableValue(l.heard_ago_ms)},
      }));
      return;
    }
    if (call.method_name() == "settle") {
      g_processor->Settle();
      result->Success(flutter::EncodableValue(Attach()));
      return;
    }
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
