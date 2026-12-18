// The Windows and Android apps' own microphone clean-up: the same as the iPhone app's in game audio mode
// (ios/Runner/MicCleanup.m, where each step is explained), so all the apps have the same noise suppression settings
// (Settings → Voice & audio: strength and noise removal). On every 10 ms block of the microphone, after the voice
// engine's own clean-up and before the sound chain (mic_chain.h):
//  1. A low cut at 120 Hz: thumps, desk bumps and hum are mostly below the voice.
//  1b. Strong only: the declicker (mic_declick.h) takes out clicks and taps (keys, mouse buttons, a finger on the
//     phone) before RNNoise smears them; the sound is held back 15 ms more for it.
//  2. Lighter uses DeepFilterNet 3, Speed uses RNNoise, Standard uses the low-latency
//     DeepFilterNet model followed by RNNoise. RNNoise also detects speech. While
//     DeepFilterNet loads in the background, Speed can process the first words.
//  3. The gate compares the original and cleaned sound with the detector's
//     speech probability. It uses the denoiser's existing delay, opens on
//     confirmed speech and stays open for 300 ms after the last word.
//  4. Optional automatic volume raises quiet speech without boosting a fan or room noise.
//
// With DESTINOVA_DFN, dfn/src/cleanup.rs processes the blocks. The inline
// implementation below is the fallback when the library is missing.
// C++17, one channel of 16-bit values held as floats (as the voice engine's), 10 ms blocks at any rate up to 96 kHz.
// Set and Reset from any thread; Process on the audio thread only.
#pragma once

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstring>
#include <memory>
#include <mutex>
#include <string>
#include <thread>

#if defined(DESTINOVA_DFN) || defined(DESTINOVA_RUST_CHAIN)
#include "mic_chain_rs.h"
#endif
#include "mic_auto_level.h"
#include "mic_denoise.h"
#ifdef DESTINOVA_DFN
#include "mic_cleanup_rs.h"
#else
// The 32-bit Android build and local builds without the Rust library.
#include "mic_declick.h"
#include "mic_filters.h"
#include "mic_gate.h"
#endif

class MicCleanup {
 public:
  static constexpr int kMaxBlock = 960;  // 10 ms at up to 96 kHz
  MicCleanup() : shared_(std::make_shared<Shared>()) {
#ifndef DESTINOVA_DFN
    mic_denoise_init(&denoise_);
    std::memset(&declick_, 0, sizeof(declick_));
#endif
  }
  MicCleanup(const MicCleanup&) = delete;
  MicCleanup& operator=(const MicCleanup&) = delete;
  ~MicCleanup() {
#ifndef DESTINOVA_DFN
    mic_denoise_free(&denoise_);
#else
    mic_cleanup_free(cleanup_);
    FreeBox(dfn_box_);
    FreeBox(shared_->ready.exchange(nullptr));
#endif
  }

  /// The noise suppression's strength (0 off, 1 light, 2 normal, 3 strong), the noise removal (0 Lighter:
  /// DeepFilterNet 3, 1 Speed: RNNoise, 2 Standard: DeepFilterNet's low-latency model, then RNNoise), and the folder
  /// (UTF-8) with DeepFilterNet's model files (ModelFile), empty while there's none yet.
  void Set(int strength, int engine, const std::string& model_dir) {
    strength = std::max(0, std::min(3, strength));
    engine = std::max(0, std::min(2, engine));
    engine_.store(engine);
    strength_.store(strength);
    if (strength > 0) AskForDfn(engine, SetModelDir(model_dir));
  }

  // The platform takes the same lock here as for Process.
  void SetLevel(const MicAutoLevelSettings& level) { level_settings_ = level; }

  // Called with capture locked, including when no more audio blocks will
  // arrive. A loader already working may finish, but cannot publish its
  // result after this point. Never wait here for model initialization.
  void ReleaseModel() {
#ifdef DESTINOVA_DFN
    Box* ready;
    {
      std::lock_guard<std::mutex> lock(shared_->dir_mutex);
      ++shared_->request;
      shared_->asked.store(0);
      ready = shared_->ready.exchange(nullptr);
    }
    FreeBox(ready);
    FreeBox(dfn_box_);
    dfn_box_ = nullptr;
    dfn_atten_ = -1;
    running_.store(0);
#endif
  }

  /// What cleans the sound right now, for the performance report: 0 nothing (off), 1 RNNoise, 2 DeepFilterNet 3,
  /// 3 DeepFilterNet's low-latency model then RNNoise. RNNoise while DeepFilterNet's model isn't there yet.
  int Running() const { return running_.load(); }

#if defined(DESTINOVA_DFN) && defined(DESTINOVA_TEST_MODEL_LOAD)
  bool ModelReady() const { return shared_->ready.load() != nullptr; }
#endif

  static const char* ModelFile(int model) {
    return model == 1 ? "DeepFilterNet3_ll_onnx.tar.gz" : "DeepFilterNet3_onnx.tar.gz";
  }

  /// The voice engine started over (a new microphone, other speakers): starts fresh, the gate closed.
  void Reset() { reset_.store(true); }

  /// With suppression off, only a new capture device needs protection.
  /// False means the block is unchanged.
  bool Process(float* x, int n, bool wait_for_chime = false) {
    if (x == nullptr || n <= 0 || n > kMaxBlock) return false;
    const bool restarting = reset_.exchange(false);
    const int strength = strength_.load();
    if (strength == 0) {
      was_on_ = false;
#ifdef DESTINOVA_DFN
      const bool guarding = mic_cleanup_startup(&startup_, cleanup_, x, n, restarting, wait_for_chime);
#else
      const bool guarding = mic_startup_begin(&startup_, n, restarting);
      if (guarding) {
        float clean[kMaxBlock];
        std::copy_n(x, n, clean);
        CleanFallback(clean, n, 2, !startup_.blocks, false, wait_for_chime);
        mic_startup_blend(&startup_, x, clean, mic_gate_in_word(&gate_), wait_for_chime);
        if (!startup_.blocks) mic_denoise_set(&denoise_, 0);
      }
#endif
      running_.store(guarding ? 1 : 0);
      return guarding;
    }
    startup_.blocks = 0;
    const int rate = n * 100;
    const bool reset = restarting || !was_on_ || rate != rate_;
    was_on_ = true;
    if (reset) mic_auto_level_reset(&level_);
    const int engine = engine_.load();
    const bool changed = engine != used_engine_;
    used_engine_ = engine;
#ifdef DESTINOVA_DFN
    rate_ = rate;
    used_strength_ = strength;
    dfn_wanted_ = ModelFor(engine);
    if (reset || changed) dfn_atten_ = -1;
    TakeDfn(reset);
    Dfn* model = dfn_box_ ? dfn_box_->dfn : nullptr;
    const float speech = mic_cleanup_process(cleanup_, x, n, strength, reset, changed, model, engine == 2,
                                             0, 0, wait_for_chime);
    running_.store(model && !mic_cleanup_limited(cleanup_) ? (engine == 2 ? 3 : 2) : 1);
#else
    running_.store(1);
    const float speech = CleanFallback(x, n, strength, reset, changed, wait_for_chime);
#endif
    mic_auto_level_process(&level_, &level_settings_, speech, x, n);
    return true;
  }

 private:
#ifndef DESTINOVA_DFN
  float CleanFallback(float* x, int n, int strength, bool reset, bool changed, bool wait_for_chime) {
    const int rate = n * 100;
    if (reset) SetUpForRate(rate);
    if (reset || changed || strength != used_strength_) SetUpForStrength(strength, reset || changed);

    const bool strong = used_strength_ >= 3;
    // 1. The low cut.
    mic_filter_cut(&low_cut_, x, n);
    // 1b. Strong: the declicker.
    if (strong) mic_declick_process(&declick_, x, n, voice_left_ > 0, 0);
    // 2. The noise removal.
    const MicBands input = mic_gate_bands(&gate_, x, n, 0);
    if (mic_gate_idle(&gate_, input.all)) {
      mic_auto_level_reset(&level_);
      return 0;
    }
    const bool denoised = mic_denoise_process(&denoise_, x, n) != 0;
    if (denoised) voice_left_ = denoise_.vad > 0.5f ? 20 : std::max(0, voice_left_ - 1);

    const MicBands output = mic_gate_bands(&gate_, x, n, 1);
    mic_gate_update(&gate_, input, output, n, 2, denoise_.vad, strength, open_level_, close_level_,
                    wait_for_chime || !denoised);
    mic_gate_apply(&gate_, x, n);
    return gate_.speech ? denoise_.vad : 0;
  }

  // The voice's range, in dB below a full-scale 16-bit signal (see the top).
  static constexpr float kOpenDb = -54, kCloseDb = -62;
  static constexpr float kStrongOpenDb = -46, kStrongCloseDb = -54; // strong: only louder sound opens the gate

  void SetUpForRate(int rate) {
    rate_ = rate;
    low_cut_ = mic_filter_make(true, 120, rate);
    mic_gate_init(&gate_, static_cast<float>(rate));
    voice_left_ = 0;
    used_strength_ = 0;
  }

  // RNNoise (fresh, once: the 2025 model did worse run twice) and the gate's levels for a strength.
  void SetUpForStrength(int strength, bool restart) {
    if (strength >= 3 && (used_strength_ < 3 || declick_.rate != rate_)) mic_declick_init(&declick_, rate_);
    used_strength_ = strength;
    // All strengths use the same RNNoise pass. Preserve its buffered
    // speech across a live change, but never across capture devices.
    if (restart) {
      mic_denoise_set(&denoise_, 0);
      mic_denoise_set(&denoise_, 1);
    }
    open_level_ = 32768 * std::pow(10.0f, (strength >= 3 ? kStrongOpenDb : kOpenDb) / 20);
    close_level_ = 32768 * std::pow(10.0f, (strength >= 3 ? kStrongCloseDb : kCloseDb) / 20);
  }

#endif

#ifdef DESTINOVA_DFN
  struct Box {
    Dfn* dfn;
    int model;
  };
  struct Shared {
    // A loader may finish after the cleanup object is gone. It holds the
    // last shared reference in that case, so release any unclaimed model.
    ~Shared() {
      if (Box* box = ready.exchange(nullptr)) {
        dfn_free(box->dfn);
        delete box;
      }
    }
    std::atomic<Box*> ready{nullptr}; // made, waiting for the audio thread to take it
    std::atomic<int> asked{0};        // the model asked for last, plus 1 (0: none)
    std::atomic<unsigned> request{0}; // counts the asks: only the newest is made
    std::mutex making;                // one at a time
    std::mutex dir_mutex;             // also serializes publication with ReleaseModel
    std::string dir;                  // the models' folder
  };

  static int ModelFor(int engine) { return engine == 0 ? DFN_STANDARD : engine == 2 ? DFN_LOW_LATENCY : -1; }

  // Freed on a thread of its own: letting go of a model takes a moment, too long for the audio thread.
  static void FreeBox(Box* box) {
    if (box == nullptr) return;
    std::thread([box] {
      dfn_free(box->dfn);
      delete box;
    }).detach();
  }

  // A new model folder: true if it changed (the model is then asked for again).
  bool SetModelDir(const std::string& dir) {
    std::lock_guard<std::mutex> lock(shared_->dir_mutex);
    if (dir == shared_->dir) return false;
    shared_->dir = dir;
    return true;
  }

  // Makes DeepFilterNet's model for the engine, unless it was the one asked for last (and [again] isn't set).
  void AskForDfn(int engine, bool again) {
    const int model = ModelFor(engine);
    const int before = shared_->asked.exchange(model + 1);
    if (model < 0 || (before == model + 1 && !again)) return;
    const unsigned id = ++shared_->request;
    std::shared_ptr<Shared> shared = shared_;
    std::thread([shared, model, id] {
      std::lock_guard<std::mutex> lock(shared->making);
      if (shared->request.load() != id) return; // another was asked for since
      std::string dir;
      {
        std::lock_guard<std::mutex> dir_lock(shared->dir_mutex);
        dir = shared->dir;
      }
      const std::string path = dir + "/" + ModelFile(model);
      Dfn* dfn = dir.empty() ? nullptr : dfn_create_from_path(path.c_str(), 100);
      if (dfn == nullptr || dfn_frame_length(dfn) != 480 || dfn_sample_rate(dfn) != 48000) {
        dfn_free(dfn);
        std::lock_guard<std::mutex> dir_lock(shared->dir_mutex);
        if (shared->request.load() == id) shared->asked.store(0); // asked again next time
        return;
      }
      Box* old = new Box{dfn, model};
      {
        std::lock_guard<std::mutex> dir_lock(shared->dir_mutex);
        if (shared->request.load() == id && shared->asked.load() == model + 1) {
          old = shared->ready.exchange(old);
        }
      }
      if (old != nullptr) {
        dfn_free(old->dfn);
        delete old;
      }
    }).detach();
  }

  // Adopt a loaded model between words and limit the first pass when RNNoise also cleans.
  void TakeDfn(bool reset) {
    // A cold model initially outputs silence. Wait for a pause in the word.
    Box* ready = !reset && mic_cleanup_in_word(cleanup_) ? nullptr : shared_->ready.exchange(nullptr);
    if (ready != nullptr) {
      FreeBox(dfn_box_);
      dfn_box_ = ready;
      dfn_atten_ = -1;
    }
    if (dfn_box_ != nullptr && dfn_box_->model != dfn_wanted_) {
      FreeBox(dfn_box_);
      dfn_box_ = nullptr;
    }
    const float atten = mic_denoise_attenuation(used_strength_, used_engine_ == 2);
    if (dfn_box_ != nullptr && atten != dfn_atten_) {
      dfn_set_atten_lim(dfn_box_->dfn, atten);
      dfn_atten_ = atten;
    }
  }

  MicCleanupRs* cleanup_ = mic_cleanup_new(0);
  Box* dfn_box_ = nullptr; // in use (on the audio thread)
  int dfn_wanted_ = -1;    // the model the engine wants (-1: none)
  float dfn_atten_ = -1;   // how far it was last told it may turn noise down, in dB
#else
  struct Shared {};
  bool SetModelDir(const std::string&) { return false; }
  void AskForDfn(int, bool) {}
#endif

  std::shared_ptr<Shared> shared_;
  std::atomic<int> strength_{0};
  std::atomic<int> engine_{0};
  std::atomic<bool> reset_{false};
  std::atomic<int> running_{0};
  // On the audio thread:
  MicStartup startup_{};
  bool was_on_ = false;
  int used_strength_ = 0;
  int used_engine_ = 0;
  int rate_ = 0;
  MicAutoLevelSettings level_settings_{};
  MicAutoLevel level_{};
#ifndef DESTINOVA_DFN
  MicDenoise denoise_;
  MicDeclick declick_;
  MicFilter low_cut_;
  MicGate gate_{};
  float open_level_ = 0, close_level_ = 0;
  int voice_left_ = 0;
#endif
};
