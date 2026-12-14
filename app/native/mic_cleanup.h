// The Windows and Android apps' own microphone clean-up: the same as the iPhone app's in game audio mode
// (ios/Runner/MicCleanup.m, where each step is explained), so all the apps have the same noise suppression settings
// (Settings → Voice & audio: strength and noise removal). On every 10 ms block of the microphone, after the voice
// engine's own clean-up and before the sound chain (mic_chain.h):
//  1. A low cut at 120 Hz: thumps, desk bumps and hum are mostly below the voice.
//  1b. Strong only: the declicker (mic_declick.h) takes out clicks and taps (keys, mouse buttons, a finger on the
//     phone) before RNNoise smears them; the sound is held back 15 ms more for it.
//  2. The noise removal chosen in Settings: DeepFilterNet 3 (Standard, native/dfn), RNNoise (Speed, the 2025 model,
//     mic_denoise.h), or Test (DeepFilterNet's low-latency model, then RNNoise). RNNoise also says when you're
//     talking (for the gate). DeepFilterNet takes about half a second to set up, so it's made on a thread of its own
//     and handed to the audio thread, from the model's file the app fetched from the site the first time it was needed
//     (lib/noise_models_io.dart, which passes its folder to Set); until it's there, if it can't be made, or in an app
//     built without it (no native/dfn/out library: DESTINOVA_DFN not defined), RNNoise cleans.
//  3. A noise gate that only opens for voice: sound that lasts (30 ms in a row), is loud enough in the voice's range
//     (200 Hz to 4 kHz), has most of its energy there, and that RNNoise takes for a voice (normal and strong). It
//     stays open while you talk and closes 300 ms after you stop.
//  4. The sound is held back 20 ms, so the gate can open before the start of a word and nothing gets cut.
// The gate opens at lower levels than the iPhone's: PC and Android microphones are set much louder or quieter from one
// to the next (the voice engine's automatic gain is off, and the boost comes after this), and what's left between words
// after the noise removal is quiet anyway.
//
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
#include "mic_declick.h"
#include "mic_filters.h"
#include "mic_denoise.h"
#ifdef DESTINOVA_DFN
#include "dfn/dfn.h"
#endif

class MicCleanup {
 public:
  MicCleanup() : shared_(std::make_shared<Shared>()) {
    mic_denoise_init(&denoise_);
    std::memset(&declick_, 0, sizeof(declick_));
  }
  MicCleanup(const MicCleanup&) = delete;
  MicCleanup& operator=(const MicCleanup&) = delete;
  ~MicCleanup() {
    mic_denoise_free(&denoise_);
#ifdef DESTINOVA_DFN
    FreeBox(dfn_box_);
    FreeBox(shared_->ready.exchange(nullptr));
#endif
  }

  /// The noise suppression's strength (0 off, 1 light, 2 normal, 3 strong), the noise removal (0 Standard:
  /// DeepFilterNet 3, 1 Speed: RNNoise, 2 Test: DeepFilterNet's low-latency model, then RNNoise), and the folder
  /// (UTF-8) with DeepFilterNet's model files (ModelFile), empty while there's none yet.
  void Set(int strength, int engine, const std::string& model_dir) {
    strength = std::max(0, std::min(3, strength));
    engine = std::max(0, std::min(2, engine));
    engine_.store(engine);
    strength_.store(strength);
    if (strength > 0) AskForDfn(engine, SetModelDir(model_dir));
  }

  bool on() const { return strength_.load() > 0; }

  /// What cleans the sound right now, for the performance report: 0 nothing (off), 1 RNNoise, 2 DeepFilterNet 3,
  /// 3 DeepFilterNet's low-latency model then RNNoise. RNNoise while DeepFilterNet's model isn't there yet.
  int Running() const { return running_.load(); }

  static const char* ModelFile(int model) {
    return model == 1 ? "DeepFilterNet3_ll_onnx.tar.gz" : "DeepFilterNet3_onnx.tar.gz";
  }

  /// The voice engine started over (a new microphone, other speakers): starts fresh, the gate closed.
  void Reset() { reset_.store(true); }

  /// Cleans one 10 ms block ([n] samples) in place. False if it's off (the block is as it was).
  bool Process(float* x, int n) {
    const int strength = strength_.load();
    if (strength == 0) {
      was_on_ = false;
      running_.store(0);
      return false;
    }
    if (x == nullptr || n <= 0 || n > kMaxBlock) return false;
    const int rate = n * 100;
    if (reset_.exchange(false) || !was_on_ || rate != rate_) SetUpForRate(rate);
    was_on_ = true;
    if (strength != used_strength_ || engine_.load() != used_engine_) SetUpForStrength(strength);
    TakeDfn();
#ifdef DESTINOVA_DFN
    running_.store(dfn_box_ != nullptr && dfn_box_->model == dfn_wanted_ ? (used_engine_ == 2 ? 3 : 2) : 1);
#else
    running_.store(1);
#endif

    const bool strong = used_strength_ >= 3;
    // 1. The low cut.
    mic_filter_cut(&low_cut_, x, n);
    // 1b. Strong: the declicker.
    if (strong) mic_declick_process(&declick_, x, n, voice_left_ > 0, 0);
#ifdef DESTINOVA_DFN
    // 1c. Too quiet for the gate: while it's closed and the voice's range of what goes into the noise removal stays
    // well under the level that opens it (6 dB, for [kQuietBlocks] blocks in a row), DeepFilterNet only listens
    // (DfnFilter): whatever it gave couldn't be heard. A louder block is cleaned in full straight away.
    if (dfn_box_ != nullptr && !open_) {
      const double in_voice = mic_filter_band(&in_low_, &in_high_, x, n, nullptr);
      const bool quiet = std::sqrt(static_cast<float>(in_voice / n)) < open_level_ * kQuietShare;
      quiet_blocks_ = quiet ? quiet_blocks_ + 1 : 0;
    } else {
      quiet_blocks_ = 0;
    }
#endif
    // 2. The noise removal.
    const bool denoised = mic_denoise_process(&denoise_, x, n) != 0;
    if (denoised) voice_left_ = denoise_.vad > 0.5f ? 20 : std::max(0, voice_left_ - 1);

    // How much of what's left is in the voice's range.
    double all = 0;
    const double voice = mic_filter_band(&voice_low_, &voice_high_, x, n, &all);
    const float voice_level = std::sqrt(static_cast<float>(voice / n));
    const bool voice_like = voice_level > open_level_ && all > 0 && voice / all > kVoiceShare &&
                            (!denoised || denoise_.vad >= kVoiceChance[used_strength_]);

    // 3. The gate.
    above_ = voice_like ? above_ + 1 : 0;
    if (!open_) {
      if (above_ >= kNeedBlocks) {
        open_ = true;
        hold_ = kHoldBlocks;
      }
    } else if (voice_level > close_level_) {
      hold_ = kHoldBlocks;
    } else if (--hold_ <= 0) {
      open_ = false;
    }

    // 4. Into the delay line; out comes the block from 20 ms ago, faded in or out.
    const float target = open_ ? 1.0f : 0.0f;
    // The sample rate fixes the block size. SetUpForRate clears both slots and resets write_.
    float* slot = ring_ + write_;
#if defined(DESTINOVA_DFN) || defined(DESTINOVA_RUST_CHAIN)
    gain_ = mic_gate_rs_process(x, slot, n, gain_, target, attack_, release_);
#else
    for (int i = 0; i < n; i++) {
      const float old = slot[i];
      slot[i] = x[i];
      gain_ += (target - gain_) * (target > gain_ ? attack_ : release_);
      x[i] = old * gain_;
    }
#endif
    write_ = (write_ + n) % (kDelayBlocks * n);
    return true;
  }

 private:
  enum {
    kMaxBlock = 960,  // 10 ms at up to 96 kHz
    kDelayBlocks = 2, // held back 20 ms
    kNeedBlocks = 3,  // 30 ms of voice in a row opens the gate
    kHoldBlocks = 30, // closes 300 ms after the voice stops
    kQuietBlocks = 10, // 100 ms too quiet for the gate (closed) before DeepFilterNet only listens
  };
  // The voice's range, in dB below a full-scale 16-bit signal (see the top).
  static constexpr float kOpenDb = -54, kCloseDb = -62;
  static constexpr float kStrongOpenDb = -46, kStrongCloseDb = -54; // strong: only louder sound opens the gate
  // How sure RNNoise must be that a block is voice before the gate opens, for each strength (light: not asked).
  static constexpr float kVoiceChance[4] = {0, 0, 0.3f, 0.5f};
  static constexpr float kVoiceShare = 0.4f; // of the sound's energy that must be in the voice's range to open
  static constexpr float kQuietShare = 0.5f; // under the gate's opening level by 6 dB counts as quiet (1c)

  void SetUpForRate(int rate) {
    rate_ = rate;
    low_cut_ = mic_filter_make(true, 120, rate);
    voice_low_ = mic_filter_make(true, 200, rate);
    voice_high_ = mic_filter_make(false, 4000, rate);
#ifdef DESTINOVA_DFN
    in_low_ = voice_low_;
    in_high_ = voice_high_;
    quiet_blocks_ = 0;
#endif
    std::memset(ring_, 0, sizeof(ring_));
    write_ = 0;
    above_ = 0;
    hold_ = 0;
    open_ = false;
    gain_ = 0;
    attack_ = 1 - std::exp(-1 / (0.003f * rate));
    release_ = 1 - std::exp(-1 / (0.06f * rate));
    voice_left_ = 0;
    used_strength_ = 0;
    SetUpForStrength(strength_.load());
  }

  // RNNoise (fresh, once: the 2025 model did worse run twice) and the gate's levels for a strength.
  void SetUpForStrength(int strength) {
    if (strength >= 3 && (used_strength_ < 3 || declick_.rate != rate_)) mic_declick_init(&declick_, rate_);
    used_strength_ = strength;
    used_engine_ = engine_.load();
    mic_denoise_set(&denoise_, 0);
    mic_denoise_set(&denoise_, std::min(strength, 1));
#ifdef DESTINOVA_DFN
    dfn_wanted_ = ModelFor(used_engine_);
    mic_denoise_set_filter(&denoise_, dfn_wanted_ >= 0 ? DfnFilter : nullptr, this, used_engine_ == 2);
    dfn_atten_ = -1;
#endif
    open_level_ = 32768 * std::pow(10.0f, (strength >= 3 ? kStrongOpenDb : kOpenDb) / 20);
    close_level_ = 32768 * std::pow(10.0f, (strength >= 3 ? kStrongCloseDb : kCloseDb) / 20);
  }

#ifdef DESTINOVA_DFN
  struct Box {
    Dfn* dfn;
    int model;
    bool quiet = false; // told dfn_set_quiet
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
    std::mutex dir_mutex;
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
        if (shared->request.load() == id) shared->asked.store(0); // asked again next time
        return;
      }
      Box* old = shared->ready.exchange(new Box{dfn, model});
      if (old != nullptr) {
        dfn_free(old->dfn);
        delete old;
      }
    }).detach();
  }

  // A newly made one is taken, one no longer wanted let go, and Light lets it turn noise down only 20 dB (the others
  // all the way).
  void TakeDfn() {
    Box* ready = shared_->ready.exchange(nullptr);
    if (ready != nullptr) {
      FreeBox(dfn_box_);
      dfn_box_ = ready;
      dfn_atten_ = -1;
    }
    if (dfn_box_ != nullptr && dfn_box_->model != dfn_wanted_) {
      FreeBox(dfn_box_);
      dfn_box_ = nullptr;
    }
    const float atten = used_strength_ == 1 ? 20.0f : 100.0f;
    if (dfn_box_ != nullptr && atten != dfn_atten_) {
      dfn_set_atten_lim(dfn_box_->dfn, atten);
      dfn_atten_ = atten;
    }
  }

  // DeepFilterNet on one 48 kHz frame, for mic_denoise.h. 0: not ready (or it failed), and RNNoise cleans instead.
  static int DfnFilter(void* ctx, float* frame) {
    MicCleanup* self = static_cast<MicCleanup*>(ctx);
    Box* box = self->dfn_box_;
    if (box == nullptr || box->model != self->dfn_wanted_) return 0;
    const bool quiet = self->quiet_blocks_ > kQuietBlocks;
    if (quiet != box->quiet) {
      dfn_set_quiet(box->dfn, quiet ? 1 : 0);
      box->quiet = quiet;
    }
    // In quiet mode RNNoise still gets the original frame for the gate.
    return dfn_process_mic(box->dfn, frame, quiet ? 1 : 0);
  }

  Box* dfn_box_ = nullptr; // in use (on the audio thread)
  int dfn_wanted_ = -1;    // the model the engine wants (-1: none)
  float dfn_atten_ = -1;   // how far it was last told it may turn noise down, in dB
  MicFilter in_low_, in_high_; // the voice's range of what goes into the noise removal (1c)
  int quiet_blocks_ = 0;                      // blocks in a row too quiet to open the gate
#else
  struct Shared {};
  bool SetModelDir(const std::string&) { return false; }
  void AskForDfn(int, bool) {}
  void TakeDfn() {}
#endif

  std::shared_ptr<Shared> shared_;
  std::atomic<int> strength_{0};
  std::atomic<int> engine_{0};
  std::atomic<bool> reset_{true};
  std::atomic<int> running_{0};
  // On the audio thread:
  bool was_on_ = false;
  int used_strength_ = 0;
  int used_engine_ = 0;
  int rate_ = 0;
  MicDenoise denoise_;
  MicDeclick declick_;
  MicFilter low_cut_, voice_low_, voice_high_;
  float ring_[kMaxBlock * kDelayBlocks];
  int write_ = 0;
  int above_ = 0, hold_ = 0;
  bool open_ = false;
  float gain_ = 0, attack_ = 0, release_ = 0, open_level_ = 0, close_level_ = 0;
  int voice_left_ = 0;
};
