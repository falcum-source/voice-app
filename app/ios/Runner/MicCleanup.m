// The iPhone app's microphone clean-up against handling noise: fingers moving over the phone, rubbing, bumps and
// taps. In game audio mode Apple's voice processing is off (it would turn the game down), and the voice engine's own
// noise suppression only takes out steady noise (fans, hiss), so all of that went straight to friends.
//
// It runs on every 10 ms block of the microphone, after the voice engine's clean-up and before it's sent:
//  1. A low cut at 120 Hz: thumps and knocks are mostly below the voice.
//  1b. Strong only: the declicker (native/mic_declick.h) takes out clicks and taps (buttons, a nail or finger on the
//     screen) before RNNoise smears them; see gTouchUntil below.
//  2. The noise removal chosen in Settings (gEngine below): DeepFilterNet 3 (Standard), RNNoise (Speed), or the
//     test one. Takes out typing, clicks, fingers on the screen, fans and hiss, while keeping the voice. RNNoise
//     (the 2025 model, native/mic_denoise.h) runs once, and also says when you're talking (for the gate).
//  3. A noise gate that only opens for voice: sound that lasts (30 ms in a row), is loud enough in the voice's range
//     (200 Hz to 4 kHz), has most of its energy there, and that RNNoise takes for a voice (normal and strong). A bump
//     is mostly low rumble and rubbing is mostly hiss, so neither opens it. Once open it stays open while you talk,
//     and closes 300 ms after you stop. Strong opens only for louder sound.
//  4. The sound is held back 20 ms, so the gate can open before the start of a word and nothing gets cut.
//
// It also picks which of the iPhone's microphones is used (pickMic, below).
//
// After it, the microphone's sound chain (boost, equaliser, automatic volume, compressor, limiter) runs: MicChain below,
// from app/native/mic_chain_rs.h, set from Dart with the channel's "chain" call (lib/mic_chain.dart).
//
// Last, while you share your screen, its sound (ScreenSoundMixer below) is mixed in, with your voice silenced while
// you're muted (the microphone stays on to carry it). The call's own sound is taken out of it first: iOS hands over
// everything the phone plays, the voices in the call too, and the people watching would hear themselves.
#import "MicCleanup.h"

#import <AVFoundation/AVFoundation.h>
#import <AVKit/AVKit.h>
#import <UIKit/UIKit.h>
#import <UIKit/UIGestureRecognizerSubclass.h>
#import <flutter_webrtc/AudioManager.h>
#import <flutter_webrtc/AudioProcessingAdapter.h>
#import <flutter_webrtc/FlutterWebRTCPlugin.h>
#import <time.h>
#import <math.h>
#import <sys/mman.h>
#import <sys/stat.h>
#import <fcntl.h>
#import <unistd.h>
#import <os/lock.h>
#import <stdatomic.h>
#import <string.h>

#include "../../native/mic_chain_rs.h"
#include "../../native/gif_palette.h"
#include "../../native/dfn/dfn.h"
#define DESTINOVA_RUST_CHAIN 1
#include "../../native/mic_declick.h"
#include "../../native/mic_filters.h"
#include "../../native/mic_denoise.h"
#define DESTINOVA_RUST_ECHO 1
#include "../../native/screen_echo.h"

// Strong noise suppression also takes out clicks and taps (button presses, a nail or finger on the screen): the
// declicker (native/mic_declick.h) runs first, before RNNoise, and the sound is held back 15 ms more for it. A finger on
// the screen or a volume button pressed makes it quicker to call something a click, and while you aren't talking
// (RNNoise hears no voice) the microphone is turned down as long as a finger is on the screen: sliding a finger over
// the glass makes a rubbing sound that's no click. Touches are only seen while Destinova is in front.
static _Atomic uint64_t gTouchUntil; // uptime in nanoseconds
static void noteTouch(double seconds);

// Call mode (no headphones, or the callMode fix): Apple's call processing does the clean-up (echo and steady noise).
// It lets taps on the screen and button clicks through, so RNNoise still runs on its sound, at the noise
// suppression's strength. The rest of the app's own clean-up (the low cut, the gate and its hold-back, the sound
// chain but its boost and limiter, the fixes) is left out: on top of Apple's it broke the sound. Set from Dart with the channel's "callMode"
// call (lib/audio_mode.dart, applyAudioMode). The shared screen's sound is still mixed in.
static atomic_bool gCallMode;

/// The sound chain on the microphone's first channel (others get the same sound).
@interface MicChainProcessor : NSObject <ExternalAudioProcessingDelegate>
- (void)setSettings:(MicChainSettings)settings;
@end

@implementation MicChainProcessor {
  os_unfair_lock _lock;
  MicChainSettings _settings;
  MicChainRs *_chain;
  BOOL _ready;
  BOOL _readyForCall; // set up for call mode (boost and limiter only)
}

- (instancetype)init {
  if (self = [super init]) {
    _lock = OS_UNFAIR_LOCK_INIT;
    _settings = mic_chain_defaults();
    _chain = mic_chain_rs_new(48000, 32768, &_settings);
  }
  return self;
}

- (void)dealloc {
  mic_chain_rs_free(_chain);
}

- (void)setSettings:(MicChainSettings)settings {
  os_unfair_lock_lock(&_lock);
  _settings = settings;
  if (_ready) {
    MicChainSettings used = _settings;
    if (_readyForCall) used.eq = used.level = used.comp = 0;
    mic_chain_rs_set(_chain, &used);
  }
  os_unfair_lock_unlock(&_lock);
}

- (void)audioProcessingInitializeWithSampleRate:(size_t)sampleRateHz channels:(size_t)channels {
  os_unfair_lock_lock(&_lock);
  _ready = NO;
  os_unfair_lock_unlock(&_lock);
}

- (void)audioProcessingRelease {
  os_unfair_lock_lock(&_lock);
  _ready = NO;
  os_unfair_lock_unlock(&_lock);
}

- (void)audioProcessingProcess:(RTC_OBJC_TYPE(RTCAudioBuffer) *)audioBuffer {
  // Call mode: only the boost (the mic level slider) and the limiter after it. The equaliser, automatic volume and
  // compressor on top of Apple's call processing broke the sound, but without the boost an iPad with a quiet mic was
  // hard to hear even at 500%.
  const BOOL call = atomic_load(&gCallMode);
  const size_t frames = audioBuffer.frames;
  if (frames == 0 || frames > 960 || audioBuffer.channels == 0) return;
  const float rate = frames * 100.0f; // blocks are 10 ms
  float *first = [audioBuffer rawBufferForChannel:0];
  os_unfair_lock_lock(&_lock);
  if (call && _settings.boost <= 1.001f) {
    _ready = NO; // nothing to do; starts fresh when it's used again
    os_unfair_lock_unlock(&_lock);
    return;
  }
  if (!_ready || mic_chain_rs_rate(_chain) != rate || call != _readyForCall) {
    MicChainSettings used = _settings;
    if (call) used.eq = used.level = used.comp = 0;
    mic_chain_rs_reset(_chain, rate, &used);
    _ready = YES;
    _readyForCall = call;
  }
  mic_chain_rs_process(_chain, first, (int)frames);
  os_unfair_lock_unlock(&_lock);
  for (size_t c = 1; c < audioBuffer.channels; c++) {
    memcpy([audioBuffer rawBufferForChannel:c], first, frames * sizeof(float));
  }
}

@end

// The shared screen's sound, from the broadcast extension (app/ios/Broadcast/SampleHandler.swift, AppSound): the
// sound of the apps on screen (games, videos, music), in a file both map in the shared app group. Its layout: the
// count of samples written so far (a 64-bit number), then a ring of kScreenRing samples: mono, 48 kHz, 16-bit values
// held as floats (as the voice engine's). A phone's voice engine sends one recorded stream, so the screen's sound
// goes out in the microphone's.
enum { kScreenRate = 48000, kScreenRing = 48000 };
_Static_assert(kScreenRate == 48000 && kScreenRing == 48000, "Rust screen audio format");

// iOS hands the screen extension everything the phone plays, and that includes the voices this app plays: sent on as
// they came, everyone watching heard themselves (and each other twice). So what the call plays is kept (PlayedSound,
// from the voice engine just before it's played) and taken out of the screen's sound before that is mixed in
// (native/screen_echo.h). NULL if there was no memory for it: the screen's sound then goes out as it came.
static ScreenEcho *gScreenEcho;

// A Bluetooth headset on its call profile (HFP, its own microphone in use, e.g. AirPods) with Apple's call processing
// (voice chat mode): iOS plays the call itself noticeably quieter than other apps' sound (games, music), which isn't
// turned down. So the call is played louder then (kPlayBoost, with a limiter so loud voices don't clip). Set on the
// main queue on every route change and whenever Dart sets the session up again (updatePlayBoost).
static atomic_bool gPlayBoost;
static const float kPlayBoost = 2.0f;      // +6 dB
static const float kPlayCeiling = 29000.0f; // samples are 16-bit values held as floats

static void updatePlayBoost(void) {
  AVAudioSession *session = AVAudioSession.sharedInstance;
  BOOL boost = NO;
  NSString *mode = session.mode;
  if ([mode isEqualToString:AVAudioSessionModeVoiceChat] || [mode isEqualToString:AVAudioSessionModeVideoChat]) {
    for (AVAudioSessionPortDescription *port in session.currentRoute.outputs) {
      if ([port.portType isEqualToString:AVAudioSessionPortBluetoothHFP]) boost = YES;
    }
  }
  atomic_store(&gPlayBoost, boost);
}

/// What the call plays: made louder on a Bluetooth headset's call profile (gPlayBoost), and kept for taking it out of
/// a shared screen's sound.
@interface PlayedSound : NSObject <ExternalAudioProcessingDelegate>
@end

@implementation PlayedSound {
  float _gain; // the boost now, eased in and out; lower while the limiter holds a loud voice down
}

- (instancetype)init {
  if (self = [super init]) _gain = 1;
  return self;
}

- (void)audioProcessingInitializeWithSampleRate:(size_t)sampleRateHz channels:(size_t)channels {
}

- (void)audioProcessingRelease {
}

- (void)boost:(RTC_OBJC_TYPE(RTCAudioBuffer) *)audioBuffer {
  const size_t frames = audioBuffer.frames, channels = audioBuffer.channels;
  const float want = atomic_load(&gPlayBoost) ? kPlayBoost : 1;
  if (want == 1 && _gain == 1) return;
  // The block's loudest sample decides how far it can go up (the limiter: no sample over kPlayCeiling).
  float peak = 0;
  for (size_t c = 0; c < channels; c++) {
    const float *x = [audioBuffer rawBufferForChannel:c];
    for (size_t i = 0; i < frames; i++) peak = fmaxf(peak, fabsf(x[i]));
  }
  float target = want;
  if (peak * target > kPlayCeiling) target = kPlayCeiling / peak;
  // Down at once within the block (no clipping), back up over about 100 ms.
  const float start = _gain;
  const float end = target < start ? target : start + (target - start) * 0.1f;
  for (size_t c = 0; c < channels; c++) {
    float *x = [audioBuffer rawBufferForChannel:c];
    for (size_t i = 0; i < frames; i++) {
      const float g = target < start ? fminf(start, target) : start + (end - start) * (float)(i + 1) / frames;
      x[i] *= g;
    }
  }
  _gain = fabsf(end - 1) < 1e-3f ? 1 : end;
}

- (void)audioProcessingProcess:(RTC_OBJC_TYPE(RTCAudioBuffer) *)audioBuffer {
  const size_t frames = audioBuffer.frames, channels = audioBuffer.channels;
  if (frames == 0 || frames > 960 || channels == 0) return;
  [self boost:audioBuffer];
  if (gScreenEcho == NULL) return;
  // One channel, as the screen extension makes of the phone's sound. Only read here: it's played as it is.
  const float *first = [audioBuffer rawBufferForChannel:0];
  float mono[960];
  if (channels > 1) {
    const float *second = [audioBuffer rawBufferForChannel:1];
    for (size_t i = 0; i < frames; i++) mono[i] = (first[i] + second[i]) * 0.5f;
    first = mono;
  }
  screen_echo_played(gScreenEcho, first, (int)frames, (int)(frames * 100)); // blocks are 10 ms
}

@end

@interface ScreenSoundMixer : NSObject <ExternalAudioProcessingDelegate>
@property(atomic) BOOL voice; // NO: your voice is silenced (muted while sharing), the screen's sound still goes out
- (void)setOn:(BOOL)on;
- (NSString *)echoStatus;
@end

@implementation ScreenSoundMixer {
  os_unfair_lock _lock;
  void *_map;
  double _readAt;
  // The screen's sound with the call's own sound taken out: a ring like the extension's, filled up to _cleanTo.
  float *_clean;
  uint64_t _cleanTo;
  BOOL _cleanStarted;
  uint64_t _statusWritten; // for echoStatus
}

- (instancetype)init {
  if (self = [super init]) {
    _lock = OS_UNFAIR_LOCK_INIT;
    self.voice = YES;
  }
  return self;
}

+ (NSString *)path {
  NSString *group = [NSBundle.mainBundle objectForInfoDictionaryKey:@"RTCAppGroupIdentifier"];
  if (group == nil) return nil;
  NSURL *container = [NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:group];
  return [container URLByAppendingPathComponent:@"screen_sound"].path;
}

- (void)setOn:(BOOL)on {
  void *map = NULL;
  if (on) {
    NSString *path = [ScreenSoundMixer path];
    const size_t size = sizeof(uint64_t) + kScreenRing * sizeof(float);
    int fd = path == nil ? -1 : open(path.fileSystemRepresentation, O_RDWR | O_CREAT, 0644);
    if (fd >= 0) {
      struct stat info;
      if (fstat(fd, &info) == 0 && (size_t)info.st_size < size) ftruncate(fd, size);
      void *m = mmap(NULL, size, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
      if (m != MAP_FAILED) map = m;
      close(fd);
    }
  }
  // Prepare storage off the audio thread. The lock protects both pointers
  // for the whole mix, so the previous pair can be released after the swap.
  float *clean = map != NULL && gScreenEcho != NULL ? calloc(kScreenRing, sizeof(float)) : NULL;
  os_unfair_lock_lock(&_lock);
  void *old = _map;
  float *oldClean = _clean;
  _map = map;
  _clean = clean;
  _readAt = -1;
  _cleanStarted = NO;
  os_unfair_lock_unlock(&_lock);
  free(oldClean);
  if (old != NULL) munmap(old, sizeof(uint64_t) + kScreenRing * sizeof(float));
}

/// For the performance report: how taking the call's own sound out of the screen's sound went since the last call.
/// nil while the screen's sound isn't shared.
- (NSString *)echoStatus {
  os_unfair_lock_lock(&_lock);
  const BOOL on = _map != NULL;
  uint64_t written = 0;
  if (on) written = atomic_load_explicit((_Atomic uint64_t *)_map, memory_order_acquire);
  const BOOL have = on && gScreenEcho != NULL && _clean != NULL;
  ScreenEchoStats stats = {0};
  if (have) stats = screen_echo_take_stats(gScreenEcho);
  const uint64_t came = written >= _statusWritten ? written - _statusWritten : 0;
  _statusWritten = written;
  os_unfair_lock_unlock(&_lock);
  if (!on) return nil;
  if (!have) return @"no canceller (no memory)";
  NSString *mode = atomic_load(&gCallMode) ? @"call mode" : @"game audio";
  NSString *found = stats.locked ? [NSString stringWithFormat:@"call's sound found %.0f ms late", stats.delayMs]
                    : stats.gaveUp ? @"call's sound not in it" : @"looking for the call's sound";
  NSString *voices = stats.voiced > 0
      ? [NSString stringWithFormat:@"voices played %.0f%% of the time, brought down %.0f dB, turned down %.0f%% of that",
                                   stats.voiced * 100, stats.downDb, stats.turnedDown * 100]
      : @"no voices played";
  return [NSString stringWithFormat:@"%@; %llu samples came in; %@ (taken %d, let go %d); %@", mode,
                                    (unsigned long long)came, found, stats.locks, stats.letGo, voices];
}

- (void)audioProcessingInitializeWithSampleRate:(size_t)sampleRateHz channels:(size_t)channels {
}

- (void)audioProcessingRelease {
}

- (void)audioProcessingProcess:(RTC_OBJC_TYPE(RTCAudioBuffer) *)audioBuffer {
  const size_t frames = audioBuffer.frames;
  if (frames == 0 || frames > 960 || audioBuffer.channels == 0) return;
  if (!self.voice) {
    for (size_t c = 0; c < audioBuffer.channels; c++) memset([audioBuffer rawBufferForChannel:c], 0, frames * sizeof(float));
  }
  os_unfair_lock_lock(&_lock);
  if (_map == NULL) {
    os_unfair_lock_unlock(&_lock);
    return;
  }
  const uint64_t written = atomic_load_explicit((_Atomic uint64_t *)_map, memory_order_acquire);
  const float *ring = (const float *)((uint8_t *)_map + sizeof(uint64_t));
  if (gScreenEcho != NULL && _clean != NULL) {
    // The call's own sound out of what has come in since last time. It starts afresh (with the last quarter second
    // as it came) when sharing starts, when the screen's sound stood still or skipped, and when the call stopped
    // playing for a while: the delay between what's played and the screen's sound is no longer what it was.
    if (!_cleanStarted || written < _cleanTo || written - _cleanTo > kScreenRing / 2 || screen_echo_apart(gScreenEcho, 50)) {
      _cleanTo = written > kScreenRing / 4 ? written - kScreenRing / 4 : 0;
      screen_echo_restart(gScreenEcho);
      _cleanStarted = YES;
    }
    while (_cleanTo < written) {
      const size_t at = (size_t)(_cleanTo % kScreenRing);
      const size_t count = MIN((size_t)(written - _cleanTo), (size_t)kScreenRing - at);
      memcpy(_clean + at, ring + at, count * sizeof(float));
      screen_echo_clean(gScreenEcho, _clean + at, (int)count);
      _cleanTo += count;
    }
    ring = _clean;
  }
  // Kept about 50 ms behind what's written: enough to never run dry, little enough not to lag the picture.
  if (_readAt < 0 || _readAt > written || written - _readAt > kScreenRate / 5) {
    _readAt = written > kScreenRate / 20 ? written - kScreenRate / 20 : 0;
  }
  float *first = [audioBuffer rawBufferForChannel:0];
  _readAt = screen_audio_mono_rs(ring, written, _readAt, first, (int)frames, (int)(frames * 100));
  os_unfair_lock_unlock(&_lock);
  for (size_t c = 1; c < audioBuffer.channels; c++) {
    memcpy([audioBuffer rawBufferForChannel:c], first, frames * sizeof(float));
  }
}

@end

/// Your voice on a stream to Twitch or YouTube (lib/stream_out.dart): while one may be running, the microphone after
/// its clean-up is written into `stream_voice` in the shared app group, where the screen extension mixes it into the
/// stream's sound (StreamVoice in app/ios/Broadcast/SampleHandler.swift). The same layout as the shared screen's
/// sound: the count of samples written so far, then a ring of mono 48 kHz samples (16-bit values held as floats).
@interface StreamVoiceWriter : NSObject <ExternalAudioProcessingDelegate>
- (void)setOn:(BOOL)on;
@end

@implementation StreamVoiceWriter {
  os_unfair_lock _lock;
  void *_map;
  uint64_t _written;
  double _phase;
  float _last;
}

- (instancetype)init {
  if (self = [super init]) {
    _lock = OS_UNFAIR_LOCK_INIT;
  }
  return self;
}

- (void)setOn:(BOOL)on {
  void *map = NULL;
  const size_t size = sizeof(uint64_t) + kScreenRing * sizeof(float);
  if (on) {
    NSString *group = [NSBundle.mainBundle objectForInfoDictionaryKey:@"RTCAppGroupIdentifier"];
    NSURL *container = group == nil ? nil : [NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:group];
    NSString *path = [container URLByAppendingPathComponent:@"stream_voice"].path;
    int fd = path == nil ? -1 : open(path.fileSystemRepresentation, O_RDWR | O_CREAT, 0644);
    if (fd >= 0) {
      struct stat info;
      if (fstat(fd, &info) == 0 && (size_t)info.st_size < size) ftruncate(fd, size);
      void *m = mmap(NULL, size, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
      if (m != MAP_FAILED) map = m;
      close(fd);
    }
  }
  os_unfair_lock_lock(&_lock);
  void *old = _map;
  _map = map;
  if (map != NULL) _written = atomic_load_explicit((_Atomic uint64_t *)map, memory_order_acquire);
  _phase = 0;
  _last = 0;
  os_unfair_lock_unlock(&_lock);
  if (old != NULL) munmap(old, size);
}

- (void)audioProcessingInitializeWithSampleRate:(size_t)sampleRateHz channels:(size_t)channels {
}

- (void)audioProcessingRelease {
}

- (void)audioProcessingProcess:(RTC_OBJC_TYPE(RTCAudioBuffer) *)audioBuffer {
  const size_t frames = audioBuffer.frames;
  if (frames == 0 || frames > 960 || audioBuffer.channels == 0) return;
  os_unfair_lock_lock(&_lock);
  if (_map != NULL) {
    const float *voice = [audioBuffer rawBufferForChannel:0];
    float *ring = (float *)((uint8_t *)_map + sizeof(uint64_t));
    // To 48 kHz (straight lines between samples); blocks are 10 ms.
    const double step = (double)(frames * 100) / kScreenRate;
    double t = _phase;
    while (t < (double)frames) {
      const size_t i = (size_t)t;
      const float f = (float)(t - (double)i);
      const float a = i == 0 ? _last : voice[i - 1];
      ring[_written % kScreenRing] = a + (voice[i] - a) * f;
      _written++;
      t += step;
    }
    _phase = t - (double)frames;
    _last = voice[frames - 1];
    // The samples first, then the count that says they're there.
    atomic_store_explicit((_Atomic uint64_t *)_map, _written, memory_order_release);
  }
  os_unfair_lock_unlock(&_lock);
}

@end

static float MicNumber(NSDictionary *map, NSString *key, float fallback) {
  id v = map[key];
  return [v isKindOfClass:[NSNumber class]] ? [v floatValue] : fallback;
}

static int MicFlag(NSDictionary *map, NSString *key, int fallback) {
  id v = map[key];
  return [v isKindOfClass:[NSNumber class]] ? ([v boolValue] ? 1 : 0) : fallback;
}

static MicChainSettings MicSettingsFrom(NSDictionary *map) {
  MicChainSettings s = mic_chain_defaults();
  if (![map isKindOfClass:[NSDictionary class]]) return s;
  s.boost = MicNumber(map, @"boost", s.boost);
  s.eq = MicFlag(map, @"eq", s.eq);
  s.eq_low_db = MicNumber(map, @"eqLow", s.eq_low_db);
  s.eq_mid_db = MicNumber(map, @"eqMid", s.eq_mid_db);
  s.eq_high_db = MicNumber(map, @"eqHigh", s.eq_high_db);
  s.level = MicFlag(map, @"level", s.level);
  s.level_target_db = MicNumber(map, @"levelTarget", s.level_target_db);
  s.level_max_db = MicNumber(map, @"levelMax", s.level_max_db);
  s.gate_db = MicNumber(map, @"gate", s.gate_db);
  s.comp = MicFlag(map, @"comp", s.comp);
  s.comp_threshold_db = MicNumber(map, @"compThreshold", s.comp_threshold_db);
  s.comp_ratio = MicNumber(map, @"compRatio", s.comp_ratio);
  return s;
}

enum {
  kMaxChannels = 2,
  kDelayBlocks = 2,       // held back 20 ms
  kNeedBlocks = 3,        // 30 ms of voice in a row opens the gate
  kHoldBlocks = 30,       // closes 300 ms after the voice stops
  kMaxBlock = 960,        // 10 ms at up to 96 kHz
};

static const float kOpenDb = -46;   // the voice's range, in dB below a full-scale 16-bit signal
static const float kCloseDb = -54;
static const float kStrongOpenDb = -40; // strong noise suppression: only louder sound opens the gate
static const float kStrongCloseDb = -50;
// How sure RNNoise must be that a block is voice before the gate opens, for each strength (light: not asked).
static const float kVoiceChance[4] = {0, 0, 0.3f, 0.5f};
static const float kVoiceShare = 0.4f; // of the sound's energy that must be in the voice's range to open

// Which built-in microphone is used. In game audio mode the audio session isn't in call mode (Apple's call processing
// would turn the game down), and with sound from the phone's speaker iOS then records from the back microphone, the
// one by the cameras, meant for filming what's in front of you. It faces away from you and sits right where the hand
// holding the phone goes, so friends heard you muffled, "like a hand over the mic". This picks the front microphone
// (facing you), else the bottom one (the one used for calls), else the top one: iPads have no bottom microphone,
// some none on the front either, so they recorded from the back one, behind the case and the hands. Headphone, Bluetooth and other microphones are left
// alone: only the built-in microphone's own choice is set, and only while it's the one in use. In call mode (game
// audio off) Apple's processing chooses itself, so nothing is changed then. iOS forgets the choice when the session's
// mode or category changes, so it's made again on every route change.
static atomic_bool gLeaveMicToIphone;  // iPhone sound fix: don't pick the front microphone (set further down)

static void pickMic(void) {
  if (atomic_load(&gLeaveMicToIphone)) return;
  AVAudioSession *session = AVAudioSession.sharedInstance;
  if (![session.category isEqualToString:AVAudioSessionCategoryPlayAndRecord]) return;
  NSString *mode = session.mode;
  if ([mode isEqualToString:AVAudioSessionModeVoiceChat] || [mode isEqualToString:AVAudioSessionModeVideoChat]) return;
  AVAudioSessionPortDescription *builtIn = nil;
  for (AVAudioSessionPortDescription *port in session.currentRoute.inputs) {
    if ([port.portType isEqualToString:AVAudioSessionPortBuiltInMic]) builtIn = port;
  }
  if (builtIn == nil) return;
  AVAudioSessionDataSourceDescription *want = nil;
  for (NSString *side in @[ AVAudioSessionOrientationFront, AVAudioSessionOrientationBottom, AVAudioSessionOrientationTop ]) {
    for (AVAudioSessionDataSourceDescription *source in builtIn.dataSources) {
      if ([source.orientation isEqualToString:side]) {
        want = source;
        break;
      }
    }
    if (want != nil) break;
  }
  if (want == nil || [builtIn.selectedDataSource.dataSourceID isEqualToNumber:want.dataSourceID]) return;
  NSError *error = nil;
  if (![builtIn setPreferredDataSource:want error:&error]) NSLog(@"Mic choice: %@", error);
}

// On the main queue, one at a time (route changes arrive on other threads).
// Headphones in use (wired, Bluetooth, USB): then voice can play as media (game audio). Without them the call goes
// through Apple's call processing (echo and noise removal), or friends would hear the speaker. A car or AirPlay
// counts as no headphones.
static BOOL headsetInUse(void) {
  NSArray<NSString *> *headsets = @[
    AVAudioSessionPortHeadphones, AVAudioSessionPortBluetoothA2DP, AVAudioSessionPortBluetoothHFP,
    AVAudioSessionPortBluetoothLE, AVAudioSessionPortUSBAudio
  ];
  for (AVAudioSessionPortDescription *port in AVAudioSession.sharedInstance.currentRoute.outputs) {
    if ([headsets containsObject:port.portType]) return YES;
  }
  return NO;
}

// Choosing where sound plays and which microphone is used (lib/phone_audio.dart). The speaker or earpiece is chosen
// through LiveKit (its speaker preference); here: what's there, a headset's or the iPhone's microphone (which iOS
// also sends the sound to, for a Bluetooth or wired headset), and Apple's own list of devices (AirPlay, Bluetooth).
static NSDictionary *portInfo(AVAudioSessionPortDescription *port) {
  return @{@"type" : port.portType ?: @"", @"name" : port.portName ?: @"", @"uid" : port.UID ?: @""};
}

static NSDictionary *routesNow(void) {
  AVAudioSession *session = AVAudioSession.sharedInstance;
  NSMutableArray *outputs = [NSMutableArray array];
  for (AVAudioSessionPortDescription *port in session.currentRoute.outputs) [outputs addObject:portInfo(port)];
  NSMutableArray *inputs = [NSMutableArray array];
  for (AVAudioSessionPortDescription *port in session.availableInputs ?: @[]) [inputs addObject:portInfo(port)];
  AVAudioSessionPortDescription *input = session.currentRoute.inputs.firstObject;
  return @{
    @"outputs" : outputs,
    @"inputs" : inputs,
    @"input" : input.UID ?: (id)[NSNull null],
    @"preferred" : session.preferredInput.UID ?: (id)[NSNull null],
  };
}

// The microphone chosen in the app (its UID; nil: iOS chooses). Main queue only.
// iOS forgets a preferred input whenever the session is set up again (LiveKit does that when the speaker preference
// changes, the app does it switching between game audio and call mode or for a Bluetooth headset's microphone), and
// the voice engine then recorded from iOS's own choice again: switching microphones seemed to do nothing. So the
// choice is kept here and set again on every route change where iOS has dropped it ([keepInput]).
static NSString *gWantedInput;

static AVAudioSessionPortDescription *availableInput(NSString *uid) {
  for (AVAudioSessionPortDescription *port in AVAudioSession.sharedInstance.availableInputs ?: @[]) {
    if ([port.UID isEqualToString:uid]) return port;
  }
  return nil;
}

// Sets the chosen microphone again if iOS no longer has it as the preferred one (only then, so setting it, which
// itself changes the route, doesn't loop). Not there now (unplugged, or a Bluetooth headset on its music profile):
// left until it is.
static void keepInput(void) {
  NSString *uid = gWantedInput;
  if (uid == nil) return;
  AVAudioSession *session = AVAudioSession.sharedInstance;
  if ([session.preferredInput.UID isEqualToString:uid]) return;
  AVAudioSessionPortDescription *want = availableInput(uid);
  if (want == nil) return;
  NSError *error = nil;
  if (![session setPreferredInput:want error:&error]) NSLog(@"Input choice again: %@", error);
}

// The microphone with this UID (nil: iOS chooses again). False if it isn't there now (it's set once it is).
static BOOL setInput(id uid) {
  AVAudioSession *session = AVAudioSession.sharedInstance;
  gWantedInput = [uid isKindOfClass:[NSString class]] ? [uid copy] : nil;
  AVAudioSessionPortDescription *want = nil;
  if (gWantedInput != nil) {
    want = availableInput(gWantedInput);
    if (want == nil) return NO;
  }
  NSError *error = nil;
  if (![session setPreferredInput:want error:&error]) {
    NSLog(@"Input choice: %@", error);
    return NO;
  }
  return YES;
}

// Apple's own list of where sound can play (the AirPlay button's), opened as if its button were tapped. The button is
// kept, nearly invisible, at the bottom of the window, where the list appears from.
static AVRoutePickerView *gRoutePicker;

static BOOL showRoutePicker(void) {
  UIWindow *window = nil;
  for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
    if (![scene isKindOfClass:[UIWindowScene class]]) continue;
    for (UIWindow *candidate in ((UIWindowScene *)scene).windows) {
      if (candidate.isKeyWindow) window = candidate;
    }
    if (window == nil) window = ((UIWindowScene *)scene).windows.firstObject;
    if (window != nil) break;
  }
  if (window == nil) return NO;
  if (gRoutePicker == nil) {
    gRoutePicker = [[AVRoutePickerView alloc] initWithFrame:CGRectMake(0, 0, 2, 2)];
    gRoutePicker.alpha = 0.02;
    gRoutePicker.prioritizesVideoDevices = NO;
  }
  CGSize size = window.bounds.size;
  gRoutePicker.frame = CGRectMake(size.width / 2 - 1, size.height - 90, 2, 2);
  if (gRoutePicker.superview != window) [window addSubview:gRoutePicker];
  NSMutableArray<UIView *> *views = [NSMutableArray arrayWithObject:gRoutePicker];
  while (views.count > 0) {
    UIView *view = views.firstObject;
    [views removeObjectAtIndex:0];
    if ([view isKindOfClass:[UIButton class]]) {
      [(UIButton *)view sendActionsForControlEvents:UIControlEventTouchUpInside];
      return YES;
    }
    [views addObjectsFromArray:view.subviews];
  }
  return NO;
}

static void pickMicSoon(void) {
  dispatch_async(dispatch_get_main_queue(), ^{
    keepInput();
    pickMic();
  });
}

// iPhone sound fixes to try one by one (Settings → Voice & audio → iPhone sound fixes, lib/audio_mode.dart). Each is
// off unless turned on there. Those that work on the microphone's sound run here, last before the screen's sound:
//  * hissCut: two low-pass filters at 6.5 kHz take out the top of the sound, where hiss is (voices stay clear).
//  * hush: the microphone goes silent for a moment: while the volume buttons are used (volumeKeys), or while a
//    message or ping sound plays (hushChimes). The sound is held back 50 ms then, so the silence also covers the
//    start of the click or chime that came in just before the app heard of it.
static atomic_bool gHissCut;
static atomic_bool gHushing;           // volumeKeys or hushChimes on: hold the sound back
static atomic_bool gVolumeKeys;
static _Atomic uint64_t gHushUntil;    // uptime in nanoseconds

static uint64_t uptimeNs(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }

static void hushFor(double seconds) {
  const uint64_t until = uptimeNs() + (uint64_t)(seconds * 1e9);
  uint64_t now = atomic_load(&gHushUntil);
  while (until > now && !atomic_compare_exchange_weak(&gHushUntil, &now, until)) {
  }
}

enum { kFixDelayBlocks = 5, kFixChannels = 2, kFixMaxBlock = 960 };

@interface PhoneFixes : NSObject <ExternalAudioProcessingDelegate>
@end

@implementation PhoneFixes {
  size_t _rate;
  MicFilter _hiss[kFixChannels][2];
  float _ring[kFixChannels][kFixMaxBlock * kFixDelayBlocks];
  size_t _write;
  float _gain, _step;
  BOOL _delaying;
}

- (void)audioProcessingInitializeWithSampleRate:(size_t)sampleRateHz channels:(size_t)channels {
  _rate = 0;
}

- (void)audioProcessingRelease {
  _rate = 0;
}

- (void)audioProcessingProcess:(RTC_OBJC_TYPE(RTCAudioBuffer) *)audioBuffer {
  const BOOL call = atomic_load(&gCallMode);
  const BOOL hiss = !call && atomic_load(&gHissCut), hushing = !call && atomic_load(&gHushing);
  if (!hiss && !hushing) {
    _delaying = NO;
    return;
  }
  const size_t frames = audioBuffer.frames;
  const size_t channels = MIN(audioBuffer.channels, (size_t)kFixChannels);
  if (frames == 0 || frames > kFixMaxBlock || channels == 0) return;
  const size_t rate = frames * 100; // blocks are 10 ms
  if (rate != _rate) {
    _rate = rate;
    const MicFilter filter = mic_filter_make(NO, MIN(6500.0, rate * 0.45), rate);
    for (size_t c = 0; c < kFixChannels; c++) _hiss[c][0] = _hiss[c][1] = filter;
    memset(_ring, 0, sizeof(_ring));
    _write = 0;
    _gain = 1;
    _step = 1 - expf(-1 / (0.005f * rate));
  }
  if (hushing && !_delaying) { // starting to hold back: from silence, not old sound
    memset(_ring, 0, sizeof(_ring));
    _write = 0;
  }
  _delaying = hushing;
  const float target = hushing && uptimeNs() < atomic_load(&gHushUntil) ? 0 : 1;
  const size_t size = frames * kFixDelayBlocks;
  float gain = _gain;
  for (size_t c = 0; c < channels; c++) {
    float *x = [audioBuffer rawBufferForChannel:c];
    if (hiss) {
      mic_filter_cut(&_hiss[c][0], x, frames);
      mic_filter_cut(&_hiss[c][1], x, frames);
    }
    // Each channel starts the same fade. Swap in place with the oldest 10 ms slot.
    if (hushing) gain = mic_gate_rs_process(x, &_ring[c][_write], (int)frames, _gain, target, _step, _step);
  }
  _gain = hushing ? gain : 1;
  if (hushing) _write = (_write + frames) % size;
}

@end

// Tells the fixes when the volume changes (the volume buttons): the microphone goes quiet for a moment if volumeKeys
// is on.
@interface VolumeWatcher : NSObject
@end

@implementation VolumeWatcher
- (void)observeValueForKeyPath:(NSString *)keyPath
                      ofObject:(id)object
                        change:(NSDictionary *)change
                       context:(void *)context {
  if (atomic_load(&gVolumeKeys)) hushFor(0.35);
  noteTouch(0.4); // the button's click comes with it
}
@end

// Apple's own voice processing (echo and noise removal, what call apps such as Discord use) with other apps turned
// down as little as Apple allows (iOS 17 and later): the appleVoice fix. Called before joining and once joined.
static void setAppleDucking(void) {
  RTCAudioDeviceModule *adm = FlutterWebRTCPlugin.sharedSingleton.peerConnectionFactory.audioDeviceModule;
  if (adm == nil) return;
  adm.advancedDuckingEnabled = NO;
  adm.duckingLevel = RTCAudioDuckingLevelMin;
}

// Apple's microphone modes (iOS 15 and later): Standard, Voice Isolation (Apple's own noise removal, which also takes
// out taps and clicks) and Wide Spectrum. Only the person can choose one, in the panel iOS shows (Control Center's
// Mic Mode); it's offered while a call uses Apple's call processing (call mode) and iOS remembers it for the app.
static NSString *micModeName(NSInteger mode) {
  switch (mode) {
    case 1:
      return @"wideSpectrum";
    case 2:
      return @"voiceIsolation";
    default:
      return @"standard";
  }
}

static id micModes(void) {
  if (@available(iOS 15.0, *)) {
    return @{
      @"preferred" : micModeName(AVCaptureDevice.preferredMicrophoneMode),
      @"active" : micModeName(AVCaptureDevice.activeMicrophoneMode),
    };
  }
  return [NSNull null];
}

static BOOL showMicModes(void) {
  if (@available(iOS 15.0, *)) {
    [AVCaptureDevice showSystemUserInterface:AVCaptureSystemUserInterfaceMicrophoneModes];
    return YES;
  }
  return NO;
}

static void noteTouch(double seconds) {
  const uint64_t until = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) + (uint64_t)(seconds * 1e9);
  uint64_t now = atomic_load(&gTouchUntil);
  while (until > now && !atomic_compare_exchange_weak(&gTouchUntil, &now, until)) {
  }
}

static BOOL touching(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) < atomic_load(&gTouchUntil); }

// Sees every touch on the app's window (fingers down, sliding and lifted) without taking any of them: it never
// recognises a gesture and lets the touches through to the app at once.
@interface TouchHint : UIGestureRecognizer <UIGestureRecognizerDelegate>
@end

@implementation TouchHint
- (instancetype)init {
  if (self = [super initWithTarget:nil action:nil]) {
    self.cancelsTouchesInView = NO;
    self.delaysTouchesBegan = NO;
    self.delaysTouchesEnded = NO;
    self.delegate = self;
  }
  return self;
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)a shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)b {
  return YES;
}
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  [super touchesBegan:touches withEvent:event];
  noteTouch(0.15);
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  [super touchesMoved:touches withEvent:event];
  noteTouch(0.15);
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  [super touchesEnded:touches withEvent:event];
  noteTouch(0.15); // lifting the finger can click too
  [self finishIfDone:event];
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  [super touchesCancelled:touches withEvent:event];
  [self finishIfDone:event];
}
- (void)finishIfDone:(UIEvent *)event {
  for (UITouch *touch in event.allTouches) {
    if (touch.phase != UITouchPhaseEnded && touch.phase != UITouchPhaseCancelled) return;
  }
  self.state = UIGestureRecognizerStateFailed; // ready for the next touch
}
@end

// Puts the touch watcher on the app's window (once). On the main queue.
static void watchTouches(void) {
  static TouchHint *hint;
  if (hint != nil && hint.view != nil) return;
  for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
    if (![scene isKindOfClass:[UIWindowScene class]]) continue;
    for (UIWindow *window in ((UIWindowScene *)scene).windows) {
      if (!window.isKeyWindow && window != ((UIWindowScene *)scene).windows.firstObject) continue;
      if (hint == nil) hint = [[TouchHint alloc] init];
      [window addGestureRecognizer:hint];
      return;
    }
  }
}

// The noise removal chosen in Settings → Voice & audio (lib/audio_mode.dart, sent with the "set" call):
//  0 Standard: DeepFilterNet 3 (native/dfn): also cleans under the voice while you talk, about 30 ms of delay. RNNoise
//    only listens, to say when you're talking (the gate and the declicker use that).
//  1 Speed: RNNoise alone (the 2025 model): less work for the phone and about 10 ms of delay.
//  2 Test: DeepFilterNet 3's low-latency model (about 10 ms), then one RNNoise pass.
// DeepFilterNet takes about half a second to set up, so it's made on a queue of its own and handed to the audio thread;
// until it's there (or if it can't be made), RNNoise cleans.
static atomic_int gEngine;
typedef struct {
  Dfn *dfn;
  int model;
} DfnBox;
typedef struct {
  DfnBox *box;   // in use (on the audio thread)
  int wanted;    // the model the engine wants (-1: none)
} DfnUse;
static _Atomic(DfnBox *) gDfnReady; // made, waiting for the audio thread to take it
static atomic_int gDfnAsked;        // the model asked for last, plus 1 (0: none)

static dispatch_queue_t dfnQueue(void) {
  static dispatch_queue_t queue;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    queue = dispatch_queue_create("destinova.dfn", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL,
                                                                                          QOS_CLASS_UTILITY, 0));
  });
  return queue;
}

static void freeDfnBox(DfnBox *box) {
  if (box == NULL) return;
  dispatch_async(dfnQueue(), ^{
    dfn_free(box->dfn);
    free(box);
  });
}

static int dfnModelFor(int engine) { return engine == 0 ? DFN_STANDARD : engine == 2 ? DFN_LOW_LATENCY : -1; }

// Makes DeepFilterNet's model for the engine, unless it was the one asked for last.
static void askForDfn(int engine) {
  const int model = dfnModelFor(engine);
  if (atomic_exchange(&gDfnAsked, model + 1) == model + 1 || model < 0) return;
  dispatch_async(dfnQueue(), ^{
    if (atomic_load(&gDfnAsked) != model + 1) return; // another was asked for since
    Dfn *dfn = dfn_create(model, 100);
    if (dfn == NULL || dfn_frame_length(dfn) != 480 || dfn_sample_rate(dfn) != 48000) {
      NSLog(@"DeepFilterNet: model %d couldn't be set up", model);
      dfn_free(dfn);
      atomic_store(&gDfnAsked, 0); // asked again next time
      return;
    }
    DfnBox *box = malloc(sizeof(DfnBox));
    box->dfn = dfn;
    box->model = model;
    DfnBox *old = atomic_exchange(&gDfnReady, box);
    if (old != NULL) {
      dfn_free(old->dfn);
      free(old);
    }
  });
}

// Runs DeepFilterNet on one 48 kHz frame for mic_denoise.h. 0: not ready (or it failed), and RNNoise cleans instead.
static int dfnFilter(void *ctx, float *frame) {
  DfnUse *use = ctx;
  if (use->box == NULL || use->box->model != use->wanted) return 0;
  return dfn_process_mic(use->box->dfn, frame, 0);
}

@interface MicCleanup () <ExternalAudioProcessingDelegate>
@end

@implementation MicCleanup {
  atomic_bool _on;
  atomic_bool _reset;
  atomic_int _strength; // 0 off, 1 light, 2 normal, 3 strong (set from Dart)
  int _usedStrength;    // what the gate and RNNoise were last set up for (on the audio thread)
  MicDenoise _denoise;
  size_t _rate;
  MicFilter _lowCut[kMaxChannels], _voiceLow, _voiceHigh;
  float _ring[kMaxChannels][kMaxBlock * kDelayBlocks];
  size_t _write;
  int _above, _hold;
  BOOL _open;
  float _gain, _attack, _release, _openLevel, _closeLevel;
  BOOL _wasCall; // the last block was in call mode (on the audio thread)
  MicDeclick _declick; // strong: clicks and taps out, before RNNoise
  int _voiceLeft;      // 10 ms blocks RNNoise is still taken to hear a voice (it heard one in the last 200 ms)
  float _touchGain;    // strong, call mode: turned down while a finger is on the screen and you aren't talking
  int _usedEngine;     // the noise removal set up (on the audio thread)
  DfnUse _dfnUse;      // DeepFilterNet, for the Standard and Test engines
  float _dfnAtten;     // how far it was last told it may turn noise down, in dB
}

+ (instancetype)shared {
  static MicCleanup *shared;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    shared = [[MicCleanup alloc] init];
  });
  return shared;
}

+ (void)startWithMessenger:(NSObject<FlutterBinaryMessenger> *)messenger {
  MicCleanup *cleanup = [MicCleanup shared];
  [AudioManager.sharedInstance.capturePostProcessingAdapter addProcessing:cleanup];
  static MicChainProcessor *chain;
  chain = [[MicChainProcessor alloc] init];
  [AudioManager.sharedInstance.capturePostProcessingAdapter addProcessing:chain];
  static PhoneFixes *fixes;
  fixes = [[PhoneFixes alloc] init];
  [AudioManager.sharedInstance.capturePostProcessingAdapter addProcessing:fixes];
  static VolumeWatcher *volume;
  volume = [[VolumeWatcher alloc] init];
  [AVAudioSession.sharedInstance addObserver:volume forKeyPath:@"outputVolume" options:0 context:nil];
  // Before the shared screen's sound is mixed in: only your voice goes to a stream this way.
  static StreamVoiceWriter *streamVoice;
  streamVoice = [[StreamVoiceWriter alloc] init];
  [AudioManager.sharedInstance.capturePostProcessingAdapter addProcessing:streamVoice];
  // What the call plays, for taking it out of a shared screen's sound (before the mixer that reads it is added).
  gScreenEcho = screen_echo_new();
  static PlayedSound *played;
  played = [[PlayedSound alloc] init];
  [AudioManager.sharedInstance.renderPreProcessingAdapter addProcessing:played];
  static ScreenSoundMixer *screen;
  screen = [[ScreenSoundMixer alloc] init];
  [AudioManager.sharedInstance.capturePostProcessingAdapter addProcessing:screen];
  FlutterMethodChannel *channel = [FlutterMethodChannel methodChannelWithName:@"destinova/mic"
                                                              binaryMessenger:messenger];
  [channel setMethodCallHandler:^(FlutterMethodCall *call, FlutterResult result) {
    if ([call.method isEqualToString:@"set"]) {
      NSNumber *on = call.arguments[@"on"];
      NSNumber *strength = call.arguments[@"strength"];
      BOOL next = [on isKindOfClass:[NSNumber class]] && on.boolValue;
      // An app from before strengths only sends on or off: normal.
      int level = !next ? 0 : [strength isKindOfClass:[NSNumber class]] ? MAX(1, MIN(3, strength.intValue)) : 2;
      atomic_store(&cleanup->_strength, level);
      // The noise removal (an app from before the choice sends none: Standard).
      NSNumber *engine = call.arguments[@"engine"];
      const int chosen = [engine isKindOfClass:[NSNumber class]] ? MAX(0, MIN(2, engine.intValue)) : 0;
      atomic_store(&gEngine, chosen);
      if (level > 0) askForDfn(chosen);
      if (level >= 3) {
        dispatch_async(dispatch_get_main_queue(), ^{
          watchTouches();
        });
      }
      if (atomic_exchange(&cleanup->_on, next) != next) atomic_store(&cleanup->_reset, YES);
      result(nil);
    } else if ([call.method isEqualToString:@"callMode"]) {
      atomic_store(&gCallMode, [call.arguments isKindOfClass:[NSNumber class]] && [call.arguments boolValue]);
      dispatch_async(dispatch_get_main_queue(), ^{
        updatePlayBoost();
      });
      result(nil);
    } else if ([call.method isEqualToString:@"chain"]) {
      [chain setSettings:MicSettingsFrom(call.arguments)];
      result(@YES);
    } else if ([call.method isEqualToString:@"screenSound"]) {
      const BOOL on = [call.arguments isKindOfClass:[NSNumber class]] && [call.arguments boolValue];
      [screen setOn:on];
      result(@(on));
    } else if ([call.method isEqualToString:@"screenEcho"]) {
      result([screen echoStatus]);
    } else if ([call.method isEqualToString:@"streamVoice"]) {
      [streamVoice setOn:[call.arguments isKindOfClass:[NSNumber class]] && [call.arguments boolValue]];
      result(nil);
    } else if ([call.method isEqualToString:@"voice"]) {
      screen.voice = !([call.arguments isKindOfClass:[NSNumber class]] && ![call.arguments boolValue]);
      result(nil);
    } else if ([call.method isEqualToString:@"fixes"]) {
      NSDictionary *map = [call.arguments isKindOfClass:[NSDictionary class]] ? call.arguments : @{};
      BOOL (^flag)(NSString *) = ^BOOL(NSString *key) {
        id v = map[key];
        return [v isKindOfClass:[NSNumber class]] && [v boolValue];
      };
      atomic_store(&gHissCut, flag(@"hissCut"));
      atomic_store(&gVolumeKeys, flag(@"volumeKeys"));
      atomic_store(&gHushing, flag(@"volumeKeys") || flag(@"hushChimes"));
      atomic_store(&gLeaveMicToIphone, flag(@"leaveMic"));
      result(nil);
    } else if ([call.method isEqualToString:@"hush"]) {
      NSNumber *ms = [call.arguments isKindOfClass:[NSNumber class]] ? call.arguments : @0;
      hushFor(ms.doubleValue / 1000);
      result(nil);
    } else if ([call.method isEqualToString:@"appleDucking"]) {
      dispatch_async(dispatch_get_main_queue(), ^{
        setAppleDucking();
        updatePlayBoost(); // called once the session is set up again
      });
      result(nil);
    } else if ([call.method isEqualToString:@"pickMic"]) {
      pickMicSoon();
      result(nil);
    } else if ([call.method isEqualToString:@"headset"]) {
      result(@(headsetInUse()));
    } else if ([call.method isEqualToString:@"routes"]) {
      NSMutableDictionary *routes = [routesNow() mutableCopy];
      routes[@"headset"] = @(headsetInUse());
      result(routes);
    } else if ([call.method isEqualToString:@"setInput"]) {
      result(@(setInput(call.arguments)));
    } else if ([call.method isEqualToString:@"keepInput"]) {
      keepInput();
      result(nil);
    } else if ([call.method isEqualToString:@"micModes"]) {
      result(micModes());
    } else if ([call.method isEqualToString:@"showMicModes"]) {
      dispatch_async(dispatch_get_main_queue(), ^{
        showMicModes();
      });
      result(@YES);
    } else if ([call.method isEqualToString:@"routePicker"]) {
      result(@(showRoutePicker()));
    } else {
      result(FlutterMethodNotImplemented);
    }
  }];
  [NSNotificationCenter.defaultCenter addObserverForName:AVAudioSessionRouteChangeNotification
                                                  object:nil
                                                   queue:nil
                                              usingBlock:^(NSNotification *note) {
                                                pickMicSoon();
                                                NSNumber *reason = note.userInfo[AVAudioSessionRouteChangeReasonKey];
                                                const BOOL newDevice =
                                                    reason.unsignedIntegerValue ==
                                                    AVAudioSessionRouteChangeReasonNewDeviceAvailable;
                                                // Headphones in or out: Dart switches between game audio and call mode.
                                                dispatch_async(dispatch_get_main_queue(), ^{
                                                  updatePlayBoost();
                                                  [channel invokeMethod:@"headset" arguments:@(headsetInUse())];
                                                  // And refreshes the list of devices to choose from.
                                                  [channel invokeMethod:@"routes" arguments:@(newDevice)];
                                                });
                                              }];
}

- (instancetype)init {
  if (self = [super init]) {
    atomic_init(&_on, NO);
    atomic_init(&_reset, YES);
    atomic_init(&_strength, 0);
    mic_denoise_init(&_denoise);
  }
  return self;
}

- (void)setUpForRate:(size_t)rate {
  _rate = rate;
  for (size_t c = 0; c < kMaxChannels; c++) _lowCut[c] = mic_filter_make(YES, 120, rate);
  _voiceLow = mic_filter_make(YES, 200, rate);
  _voiceHigh = mic_filter_make(NO, 4000, rate);
  memset(_ring, 0, sizeof(_ring));
  _write = 0;
  _above = 0;
  _hold = 0;
  _open = NO;
  _gain = 0;
  _attack = 1 - expf(-1 / (0.003f * rate));
  _release = 1 - expf(-1 / (0.06f * rate));
  _voiceLeft = 0;
  _touchGain = 1;
  [self setUpForStrength:atomic_load(&_strength)];
}

// RNNoise (fresh) and the gate's levels for a strength. On the audio thread.
// RNNoise runs once at light and normal, twice only at strong: two passes (as on the website) on top of the iPhone's
// own processing made voices sound watery. In call mode, on Apple's call processing, it always runs once.
- (void)setUpForStrength:(int)strength {
  if (strength >= 3 && (_usedStrength < 3 || _declick.rate != (int)_rate)) mic_declick_init(&_declick, (int)_rate);
  _usedStrength = strength;
  // RNNoise once (the 2025 model did worse run twice), with DeepFilterNet first for Standard and Test.
  _usedEngine = atomic_load(&gEngine);
  mic_denoise_set(&_denoise, 0);
  mic_denoise_set(&_denoise, MIN(strength, 1));
  _dfnUse.wanted = dfnModelFor(_usedEngine);
  // Standard (engine 2) runs RNNoise on the sound after DeepFilterNet. Not in call mode: Apple's call processing has
  // already taken the noise out there, and a third noise removal on top of two made voices sound robotic (since
  // 2026-12-10, when every iPhone got Standard). RNNoise then only listens (for the gate), as it did before.
  mic_denoise_set_filter(&_denoise, _dfnUse.wanted >= 0 ? dfnFilter : NULL, &_dfnUse, _usedEngine == 2 && !_wasCall);
  _dfnAtten = -1;
  // The voice engine's samples are 16-bit values held as floats.
  _openLevel = 32768 * powf(10, (strength >= 3 ? kStrongOpenDb : kOpenDb) / 20);
  _closeLevel = 32768 * powf(10, (strength >= 3 ? kStrongCloseDb : kCloseDb) / 20);
}

- (void)audioProcessingInitializeWithSampleRate:(size_t)sampleRateHz channels:(size_t)channels {
  atomic_store(&_reset, YES);
}

- (void)audioProcessingRelease {
  atomic_store(&_reset, YES);
}

- (void)audioProcessingProcess:(RTC_OBJC_TYPE(RTCAudioBuffer) *)audioBuffer {
  if (!atomic_load(&_on)) return;
  const size_t frames = audioBuffer.frames;
  const size_t channels = MIN(audioBuffer.channels, (size_t)kMaxChannels);
  if (frames == 0 || frames > kMaxBlock || channels == 0) return;
  const size_t rate = frames * 100; // blocks are 10 ms
  // Into or out of call mode: everything starts fresh (RNNoise, and the gate from closed).
  const BOOL call = atomic_load(&gCallMode);
  const BOOL switched = call != _wasCall;
  _wasCall = call;
  if (atomic_exchange(&_reset, NO) || switched || rate != _rate) [self setUpForRate:rate];
  if (atomic_load(&_strength) != _usedStrength || atomic_load(&gEngine) != _usedEngine) {
    [self setUpForStrength:atomic_load(&_strength)];
  }
  // DeepFilterNet: a newly made one is taken, one the engine no longer wants is let go, and Light lets it turn noise
  // down only 20 dB (the others all the way).
  DfnBox *ready = atomic_exchange(&gDfnReady, NULL);
  if (ready != NULL) {
    freeDfnBox(_dfnUse.box);
    _dfnUse.box = ready;
    _dfnAtten = -1;
  }
  if (_dfnUse.box != NULL && _dfnUse.box->model != _dfnUse.wanted) {
    freeDfnBox(_dfnUse.box);
    _dfnUse.box = NULL;
  }
  const float atten = _usedStrength == 1 ? 20 : 100;
  if (_dfnUse.box != NULL && atten != _dfnAtten) {
    dfn_set_atten_lim(_dfnUse.box->dfn, atten);
    _dfnAtten = atten;
  }

  float *data[kMaxChannels];
  for (size_t c = 0; c < channels; c++) data[c] = [audioBuffer rawBufferForChannel:c];

  const BOOL strong = _usedStrength >= 3;
  const BOOL touch = strong && touching();

  // Call mode: RNNoise alone, on what Apple's call processing leaves (taps, clicks, fingers on the screen); at strong
  // the declicker before it, and the microphone turned down while a finger is on the screen and you aren't talking.
  if (call) {
    if (strong) mic_declick_process(&_declick, data[0], (int)frames, _voiceLeft > 0, touch);
    const BOOL denoised = mic_denoise_process(&_denoise, data[0], (int)frames);
    if (denoised) _voiceLeft = _denoise.vad > 0.5f ? 20 : MAX(0, _voiceLeft - 1);
    if (strong) {
      const float target = touch && _voiceLeft == 0 ? 0.05f : 1;
      if (target != 1 || _touchGain != 1) {
        float gain = _touchGain;
        for (size_t i = 0; i < frames; i++) {
          gain += (target - gain) * (target < gain ? _attack : _release);
          data[0][i] *= gain;
        }
        _touchGain = fabsf(gain - 1) < 1e-3f ? 1 : gain;
      }
    }
    if (denoised || strong) {
      for (size_t c = 1; c < audioBuffer.channels; c++) {
        memcpy([audioBuffer rawBufferForChannel:c], data[0], frames * sizeof(float));
      }
    }
    return;
  }

  // 1. The low cut.
  for (size_t c = 0; c < channels; c++) {
    mic_filter_cut(&_lowCut[c], data[c], frames);
  }

  // 1b. Strong: the declicker (clicks and taps), on the first channel.
  if (strong) mic_declick_process(&_declick, data[0], (int)frames, _voiceLeft > 0, touch);

  // 2. RNNoise, on the first channel (the others get the same sound).
  const BOOL denoised = mic_denoise_process(&_denoise, data[0], (int)frames);
  if (denoised) _voiceLeft = _denoise.vad > 0.5f ? 20 : MAX(0, _voiceLeft - 1);
  if (denoised || strong) {
    for (size_t c = 1; c < channels; c++) memcpy(data[c], data[0], frames * sizeof(float));
  }

  // How much of what's left is in the voice's range (on the first channel).
  double all = 0;
  const double voice = mic_filter_band(&_voiceLow, &_voiceHigh, data[0], frames, &all);
  const float voiceLevel = sqrtf((float)(voice / frames));
  const BOOL voiceLike = voiceLevel > _openLevel && all > 0 && voice / all > kVoiceShare &&
                         (!denoised || _denoise.vad >= kVoiceChance[_usedStrength]);

  // 3. The gate.
  _above = voiceLike ? _above + 1 : 0;
  if (!_open) {
    if (_above >= kNeedBlocks) {
      _open = YES;
      _hold = kHoldBlocks;
    }
  } else if (voiceLevel > _closeLevel) {
    _hold = kHoldBlocks;
  } else if (--_hold <= 0) {
    _open = NO;
  }

  // 4. Into the delay line; out comes the block from 20 ms ago, faded in or out.
  const float target = _open ? 1 : 0;
  float gain = _gain;
  for (size_t c = 0; c < channels; c++) {
    gain = mic_gate_rs_process(data[c], _ring[c] + _write, (int)frames, _gain, target, _attack, _release);
  }
  _gain = gain;
  _write = (_write + frames) % (kDelayBlocks * frames);
  // A second channel the voice engine has but this doesn't clean: send it silent rather than raw.
  for (size_t c = channels; c < audioBuffer.channels; c++) {
    memset([audioBuffer rawBufferForChannel:c], 0, frames * sizeof(float));
  }
}

@end
