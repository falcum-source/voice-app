// The iPhone app's microphone clean-up against handling noise: fingers moving over the phone, rubbing, bumps and
// taps. In game audio mode Apple's voice processing is off (it would turn the game down), and the voice engine's own
// noise suppression only takes out steady noise (fans, hiss), so all of that went straight to friends.
//
// It runs on every 10 ms block of the microphone, after the voice engine's clean-up and before it's sent:
//  1. A low cut at 120 Hz: thumps and knocks are mostly below the voice.
//  1b. Strong only: the declicker (native/dfn/src/declick.rs) takes out clicks and taps (buttons, a nail or finger on the
//     screen) before RNNoise smears them; see gTouchUntil below.
//  2. The noise removal chosen in Settings (gEngine below): DeepFilterNet 3 (Lighter), RNNoise (Speed), or the
//     low-latency model plus RNNoise (Standard). Takes out typing, clicks, fingers on the screen, fans and hiss, while keeping the voice. RNNoise
//     (the 2025 model, native/dfn/src/cleanup.rs) runs once, and also says when you're talking (for the gate).
//  3. The gate checks what survived noise removal, how the level varies, and the detector's
//     speech score. It uses the denoiser's existing lookahead, opens on confirmed speech
//     and stays open for 300 ms after the last word. After startup, call mode hands off
//     to Apple's own processing. RNNoise only checks speech when DeepFilterNet runs there.
//
// It also picks which of the iPhone's microphones is used (pickMic, below).
//
// Automatic volume follows detected speech. Then the microphone's sound chain (boost, equaliser,
// compressor, limiter) runs: MicChain below,
// from app/native/dfn/src/mic_chain.rs, set from Dart with the channel's "chain" call (lib/mic_chain.dart).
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
#include "../../native/mic_cleanup_rs.h"
#include "../../native/mic_auto_level.h"
#include "../../native/screen_echo.h"
#include "../../native/app_core.h"
#include "../../native/gif_palette.h"

// Strong noise suppression also takes out clicks and taps (button presses, a nail or finger on the screen): the
// declicker (native/dfn/src/declick.rs) runs first, before RNNoise, and the sound is held back 15 ms more for it. A finger on
// the screen or a volume button pressed makes it quicker to call something a click, and while you aren't talking
// (RNNoise hears no voice) the microphone is turned down as long as a finger is on the screen: sliding a finger over
// the glass makes a rubbing sound that's no click. Touches are only seen while Destinova is in front.
static _Atomic uint64_t gTouchUntil; // uptime in nanoseconds
static void noteTouch(double seconds);

// Call mode uses Apple's echo and noise processing. The startup gate adds no buffering and hands off once
// the mic has settled. Leave out the low cut, ongoing gate, EQ and compressor.
// Stacking these on Apple's processing spoiled the voice. Shared screen audio is still mixed in.
static atomic_bool gCallMode;
// Capture can stay open to carry screen sound while voice is muted.
// The cleanup and final stream writer must see the same mute control.
static atomic_bool gVoiceMuted;

/// The sound chain on the microphone's first channel (others get the same sound).
@interface MicChainProcessor : NSObject <ExternalAudioProcessingDelegate>
- (void)setSettings:(MicChainSettings)settings;
- (void)reset;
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
    used.level = 0; // the speech detector controls automatic volume before this chain
    if (_readyForCall) used.eq = used.comp = 0;
    mic_chain_rs_set(_chain, &used);
  }
  os_unfair_lock_unlock(&_lock);
}

- (void)reset {
  os_unfair_lock_lock(&_lock);
  _ready = NO;
  os_unfair_lock_unlock(&_lock);
}

- (void)audioProcessingInitializeWithSampleRate:(size_t)sampleRateHz channels:(size_t)channels {
  [self reset];
}

- (void)audioProcessingRelease {
  [self reset];
}

- (void)audioProcessingProcess:(RTC_OBJC_TYPE(RTCAudioBuffer) *)audioBuffer {
  // Keep the limiter after both the speech-aware level and the manual boost. Don't stack the
  // original expander, EQ or compressor on top of Apple's call processing.
  const BOOL call = atomic_load(&gCallMode);
  const size_t frames = audioBuffer.frames;
  if (frames == 0 || frames > 960 || audioBuffer.channels == 0) return;
  const float rate = frames * 100.0f; // blocks are 10 ms
  float *first = [audioBuffer rawBufferForChannel:0];
  os_unfair_lock_lock(&_lock);
  if (call && !_settings.level && _settings.boost <= 1.001f) {
    _ready = NO; // nothing to do; starts fresh when it's used again
    os_unfair_lock_unlock(&_lock);
    return;
  }
  if (!_ready || mic_chain_rs_rate(_chain) != rate || call != _readyForCall) {
    MicChainSettings used = _settings;
    used.level = 0;
    if (call) used.eq = used.comp = 0;
    if (_chain) mic_chain_rs_reset(_chain, rate, &used);
    else _chain = mic_chain_rs_new(rate, 32768, &used);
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
enum { kScreenRing = 48000 };

// iOS hands the screen extension everything the phone plays, and that includes the voices this app plays: sent on as
// they came, everyone watching heard themselves (and each other twice). So what the call plays is kept (PlayedSound,
// from the voice engine just before it's played) and taken out of the screen's sound before that is mixed in
// (native/screen_echo.h). Screen audio stays off if the canceller could not be created.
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
  float peak = 0, firstPeak = 0;
  for (size_t c = 0; c < channels; c++) {
    const float *x = [audioBuffer rawBufferForChannel:c];
    firstPeak = fmaxf(firstPeak, fabsf(x[0]));
    for (size_t i = 0; i < frames; i++) peak = fmaxf(peak, fabsf(x[i]));
  }
  float target = want;
  if (peak * target > kPlayCeiling) target = kPlayCeiling / peak;
  // Start turning down within this block, reaching each peak in time.
  // Applying the lowest gain to the entire block made a step at the
  // boundary, even when the peak was near the end. Recover over ~100 ms.
  const float start = _gain;
  const float end = target < start ? target : start + (target - start) * 0.1f;
  // Carry the previous block's final gain over to the first sample when
  // it is safe. An immediate loud sample still needs immediate limiting.
  const size_t offset = end < start && frames > 1 && firstPeak * start <= kPlayCeiling ? 1 : 0;
  float step = (end - start) / (frames - offset);
  if (end < start && peak * start > kPlayCeiling) {
    for (size_t c = 0; c < channels; c++) {
      const float *x = [audioBuffer rawBufferForChannel:c];
      step = audio_peak_step(x + offset, (int)(frames - offset), start, end, step, kPlayCeiling, 0);
    }
  }
  for (size_t c = 0; c < channels; c++) {
    float *x = [audioBuffer rawBufferForChannel:c];
    for (size_t i = 0; i < frames; i++) {
      const float gain = start + step * (float)(i + 1 - offset);
      x[i] *= end < start ? fmaxf(end, gain) : gain;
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
  float mono[960];
  memcpy(mono, [audioBuffer rawBufferForChannel:0], frames * sizeof(float));
  if (channels > 1) {
    const float *second = [audioBuffer rawBufferForChannel:1];
    for (size_t i = 0; i < frames; i++) mono[i] = (mono[i] + second[i]) * 0.5f;
  }
  screen_echo_played(gScreenEcho, mono, (int)frames, (int)(frames * 100)); // blocks are 10 ms
}

@end

@interface ScreenSoundMixer : NSObject <ExternalAudioProcessingDelegate>
@property(atomic) BOOL remoteSpeaking;
- (BOOL)setOn:(BOOL)on;
- (NSString *)echoStatus;
@end

@implementation ScreenSoundMixer {
  os_unfair_lock _lock;
  void *_map;
  uint64_t _statusWritten; // for echoStatus
}

- (instancetype)init {
  if (self = [super init]) {
    _lock = OS_UNFAIR_LOCK_INIT;
  }
  return self;
}

+ (NSString *)path {
  NSString *group = [NSBundle.mainBundle objectForInfoDictionaryKey:@"RTCAppGroupIdentifier"];
  if (group == nil) return nil;
  NSURL *container = [NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:group];
  return [container URLByAppendingPathComponent:@"screen_sound"].path;
}

- (BOOL)setOn:(BOOL)on {
  void *map = NULL;
  if (on && gScreenEcho != NULL) {
    NSString *path = [ScreenSoundMixer path];
    const size_t size = sizeof(uint64_t) + kScreenRing * sizeof(float);
    int fd = path == nil ? -1 : open(path.fileSystemRepresentation, O_RDWR | O_CREAT, 0644);
    if (fd >= 0) {
      struct stat info;
      if (fstat(fd, &info) == 0 && ((size_t)info.st_size >= size || ftruncate(fd, size) == 0)) {
        void *m = mmap(NULL, size, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
        if (m != MAP_FAILED) map = m;
      }
      close(fd);
    }
  }
  os_unfair_lock_lock(&_lock);
  void *old = _map;
  _map = map;
  if (map != NULL) {
    _statusWritten = atomic_load_explicit((_Atomic uint64_t *)map, memory_order_acquire);
    screen_echo_start(gScreenEcho, _statusWritten);
  }
  os_unfair_lock_unlock(&_lock);
  if (old != NULL) munmap(old, sizeof(uint64_t) + kScreenRing * sizeof(float));
  return map != NULL;
}

/// For the performance report: how taking the call's own sound out of the screen's sound went since the last call.
/// nil while the screen's sound isn't shared.
- (NSString *)echoStatus {
  os_unfair_lock_lock(&_lock);
  const BOOL on = _map != NULL;
  uint64_t written = 0;
  if (on) written = atomic_load_explicit((_Atomic uint64_t *)_map, memory_order_acquire);
  ScreenEchoStats stats = {0};
  if (on) stats = screen_echo_take_stats(gScreenEcho);
  const uint64_t came = written >= _statusWritten ? written - _statusWritten : 0;
  _statusWritten = written;
  os_unfair_lock_unlock(&_lock);
  if (!on) return nil;
  NSString *mode = atomic_load(&gCallMode) ? @"call mode" : @"game audio";
  NSString *found = stats.locked ? [NSString stringWithFormat:@"call's sound found %.0f ms late", stats.delayMs]
                    : stats.gaveUp ? @"call's sound not in it" : @"looking for the call's sound";
  NSString *voices = stats.voiced > 0
      ? [NSString stringWithFormat:@"voices played %.0f%% of the time, brought down %.0f dB, turned down %.0f%% of that",
                                   stats.voiced * 100, stats.downDb, stats.turnedDown * 100]
      : @"no voices played";
  if (stats.protectedBlocks > 0) {
    voices = [voices stringByAppendingFormat:@"; missing playback reference, held screen audio for %.2f s",
                                             stats.protectedBlocks / 100.0];
  }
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
  os_unfair_lock_lock(&_lock);
  if (_map == NULL) {
    os_unfair_lock_unlock(&_lock);
    return;
  }
  const uint64_t written = atomic_load_explicit((_Atomic uint64_t *)_map, memory_order_acquire);
  const float *ring = (const float *)((uint8_t *)_map + sizeof(uint64_t));
  float *first = [audioBuffer rawBufferForChannel:0];
  screen_echo_mix(gScreenEcho, ring, written, first, (int)frames, self.remoteSpeaking);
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
  VoiceResampler _resampler;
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
      if (fstat(fd, &info) == 0 && ((size_t)info.st_size >= size || ftruncate(fd, size) == 0)) {
        void *m = mmap(NULL, size, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
        if (m != MAP_FAILED) map = m;
      }
      close(fd);
    }
  }
  os_unfair_lock_lock(&_lock);
  void *old = _map;
  _map = map;
  if (map != NULL) _written = atomic_load_explicit((_Atomic uint64_t *)map, memory_order_acquire);
  _resampler = (VoiceResampler){0};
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
  // Capture can stay live during screen sharing and push-to-talk standby.
  // Silence both the stream and the call here, before mixing screen sound.
  const BOOL sending = !atomic_load(&gVoiceMuted);
  if (!sending) {
    for (size_t c = 0; c < audioBuffer.channels; c++) memset([audioBuffer rawBufferForChannel:c], 0, frames * sizeof(float));
  }
  os_unfair_lock_lock(&_lock);
  if (_map != NULL) {
    if (!sending) _resampler = (VoiceResampler){0};
    const float *voice = [audioBuffer rawBufferForChannel:0];
    float *ring = (float *)((uint8_t *)_map + sizeof(uint64_t));
    _written = stream_voice_write(&_resampler, ring, _written, voice, (int)frames);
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
  kMaxBlock = 960,        // 10 ms at up to 96 kHz
};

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
static BOOL headsetInUse(NSArray<AVAudioSessionPortDescription *> *outputs) {
  NSArray<NSString *> *headsets = @[
    AVAudioSessionPortHeadphones, AVAudioSessionPortBluetoothA2DP, AVAudioSessionPortBluetoothHFP,
    AVAudioSessionPortBluetoothLE, AVAudioSessionPortUSBAudio
  ];
  // A second output can still play into the microphone. Keep echo
  // protection until every active output is a headset.
  for (AVAudioSessionPortDescription *port in outputs) {
    if (![headsets containsObject:port.portType]) return NO;
  }
  return outputs.count > 0;
}

// Choosing where sound plays and which microphone is used (lib/phone_audio.dart). The speaker or earpiece is chosen
// through LiveKit (its speaker preference); here: what's there, a headset's or the iPhone's microphone (which iOS
// also sends the sound to, for a Bluetooth or wired headset), and Apple's own list of devices (AirPlay, Bluetooth).
static NSDictionary *portInfo(AVAudioSessionPortDescription *port) {
  return @{@"type" : port.portType ?: @"", @"name" : port.portName ?: @"", @"uid" : port.UID ?: @""};
}

static NSDictionary *routesNow(void) {
  AVAudioSession *session = AVAudioSession.sharedInstance;
  AVAudioSessionRouteDescription *route = session.currentRoute;
  NSMutableArray *outputs = [NSMutableArray array];
  for (AVAudioSessionPortDescription *port in route.outputs) [outputs addObject:portInfo(port)];
  NSMutableArray *inputs = [NSMutableArray array];
  for (AVAudioSessionPortDescription *port in session.availableInputs ?: @[]) [inputs addObject:portInfo(port)];
  AVAudioSessionPortDescription *input = route.inputs.firstObject;
  return @{
    @"outputs" : outputs,
    @"headset" : @(headsetInUse(route.outputs)),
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

@interface PhoneFixes : NSObject <ExternalAudioProcessingDelegate>
- (void)reset;
@end

@implementation PhoneFixes {
  PhoneFixesRs *_fixes;
  atomic_bool _reset;
}

- (instancetype)init {
  if (self = [super init]) {
    _fixes = phone_fixes_new();
    atomic_init(&_reset, YES);
  }
  return self;
}

- (void)dealloc {
  phone_fixes_free(_fixes);
}

- (void)audioProcessingInitializeWithSampleRate:(size_t)sampleRateHz channels:(size_t)channels {
  [self reset];
}

- (void)audioProcessingRelease {
  [self reset];
}

- (void)reset {
  atomic_store(&_reset, YES);
}

- (void)audioProcessingProcess:(RTC_OBJC_TYPE(RTCAudioBuffer) *)audioBuffer {
  const BOOL call = atomic_load(&gCallMode);
  const BOOL hiss = !call && atomic_load(&gHissCut), hushing = !call && atomic_load(&gHushing);
  if (!hiss && !hushing) {
    phone_fixes_process(_fixes, NULL, NULL, 0, 0, 0, 0, 0);
    return;
  }
  const size_t frames = audioBuffer.frames;
  if (frames == 0 || frames > kMaxBlock || audioBuffer.channels == 0) return;
  float *left = [audioBuffer rawBufferForChannel:0];
  float *right = audioBuffer.channels > 1 ? [audioBuffer rawBufferForChannel:1] : NULL;
  const BOOL mute = hushing && uptimeNs() < atomic_load(&gHushUntil);
  phone_fixes_process(_fixes, left, right, (int)frames, atomic_exchange(&_reset, NO), hiss, hushing, mute);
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
//  0 Lighter: DeepFilterNet 3 (native/dfn): also cleans under the voice while you talk, about 30 ms of delay. RNNoise
//    only listens, to say when you're talking (the gate and the declicker use that).
//  1 Speed: RNNoise alone (the 2025 model): less work for the phone and about 20 ms of delay.
//  2 Standard: DeepFilterNet 3's low-latency model (about 10 ms), then one RNNoise pass (detection only in call mode).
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
static atomic_int gDfnRequest;      // goes up each time one is asked for or let go of: only the last one counts
// Held (briefly, never on the audio thread) to hand over a finished model or let go of it, so that none is handed over
// after a call.
static os_unfair_lock gDfnHandover = OS_UNFAIR_LOCK_INIT;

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
  if (atomic_exchange(&gDfnAsked, model + 1) == model + 1) return;
  const int request = atomic_fetch_add(&gDfnRequest, 1) + 1;
  if (model < 0) return;
  dispatch_async(dfnQueue(), ^{
    if (atomic_load(&gDfnRequest) != request) return; // another was asked for since, or it was let go of
    Dfn *dfn = dfn_create(model, 100);
    if (dfn == NULL || dfn_frame_length(dfn) != 480 || dfn_sample_rate(dfn) != 48000) {
      NSLog(@"DeepFilterNet: model %d couldn't be set up", model);
      dfn_free(dfn);
      if (atomic_load(&gDfnRequest) == request) atomic_store(&gDfnAsked, 0); // asked again next time
      return;
    }
    DfnBox *box = malloc(sizeof(DfnBox));
    if (box == NULL) {
      dfn_free(dfn);
      if (atomic_load(&gDfnRequest) == request) atomic_store(&gDfnAsked, 0);
      return;
    }
    box->dfn = dfn;
    box->model = model;
    os_unfair_lock_lock(&gDfnHandover);
    DfnBox *old = atomic_load(&gDfnRequest) == request ? atomic_exchange(&gDfnReady, box) : box;
    os_unfair_lock_unlock(&gDfnHandover);
    if (old != NULL) {
      dfn_free(old->dfn);
      free(old);
    }
  });
}

// Lets go of a model the audio thread hasn't taken yet, also one still being made.
static void dropReadyDfn(void) {
  os_unfair_lock_lock(&gDfnHandover);
  atomic_fetch_add(&gDfnRequest, 1);
  atomic_store(&gDfnAsked, 0); // asked for again at the next call
  DfnBox *ready = atomic_exchange(&gDfnReady, NULL);
  os_unfair_lock_unlock(&gDfnHandover);
  freeDfnBox(ready);
}

@interface MicCleanup () <ExternalAudioProcessingDelegate>
- (void)setLevel:(MicChainSettings)settings;
- (void)releaseModel;
@end

@implementation MicCleanup {
  MicStartup _startup;
  atomic_bool _reset;
  atomic_int _strength; // 0 off, 1 light, 2 normal, 3 strong (set from Dart)
  int _usedStrength;    // what the gate and RNNoise were last set up for (on the audio thread)
  int _mutedBlocks;
  MicCleanupRs *_cleanup;
  _Atomic uint64_t _chimeUntil;
  os_unfair_lock _levelLock;
  MicAutoLevelSettings _levelSettings;
  MicAutoLevel _level;
  size_t _rate;
  BOOL _wasCall;
  int _usedEngine;     // the noise removal set up (on the audio thread)
  DfnUse _dfnUse;      // DeepFilterNet, for the Lighter and Standard engines
  os_unfair_lock _dfnLock; // held while the audio thread uses it, and (a moment) to take it away after a call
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
      // The noise removal (an app from before the choice sends none: Lighter).
      NSNumber *engine = call.arguments[@"engine"];
      const int chosen = [engine isKindOfClass:[NSNumber class]] ? MAX(0, MIN(2, engine.intValue)) : 0;
      atomic_store(&gEngine, chosen);
      if (level > 0) askForDfn(chosen);
      if (level >= 3) {
        dispatch_async(dispatch_get_main_queue(), ^{
          watchTouches();
        });
      }
      atomic_store(&cleanup->_strength, level);
      result(nil);
    } else if ([call.method isEqualToString:@"releaseCleanup"]) {
      [cleanup releaseModel];
      result(nil);
    } else if ([call.method isEqualToString:@"settle"]) {
      const BOOL guarded = cleanup->_cleanup != NULL &&
                           AudioManager.sharedInstance.capturePostProcessingAdapter != nil;
      const BOOL wait = [call.arguments isKindOfClass:[NSNumber class]] && [call.arguments boolValue];
      atomic_store(&cleanup->_chimeUntil, guarded && wait ? uptimeNs() + 2000000000ULL : 0);
      atomic_store(&cleanup->_reset, YES);
      [chain reset];
      [fixes reset];
      result(@(guarded));
    } else if ([call.method isEqualToString:@"chimeDone"]) {
      atomic_store(&cleanup->_chimeUntil, 0);
      result(nil);
    } else if ([call.method isEqualToString:@"callMode"]) {
      atomic_store(&gCallMode, [call.arguments isKindOfClass:[NSNumber class]] && [call.arguments boolValue]);
      dispatch_async(dispatch_get_main_queue(), ^{
        updatePlayBoost();
      });
      result(nil);
    } else if ([call.method isEqualToString:@"chain"]) {
      MicChainSettings settings = MicSettingsFrom(call.arguments);
      mic_chain_clean(&settings);
      [cleanup setLevel:settings];
      [chain setSettings:settings];
      result(@YES);
    } else if ([call.method isEqualToString:@"screenSound"]) {
      const BOOL on = [call.arguments isKindOfClass:[NSNumber class]] && [call.arguments boolValue];
      screen.remoteSpeaking = NO;
      result(@([screen setOn:on]));
    } else if ([call.method isEqualToString:@"screenSpeaker"]) {
      screen.remoteSpeaking = [call.arguments isKindOfClass:[NSNumber class]] && [call.arguments boolValue];
      result(nil);
    } else if ([call.method isEqualToString:@"screenEcho"]) {
      result([screen echoStatus]);
    } else if ([call.method isEqualToString:@"streamVoice"]) {
      [streamVoice setOn:[call.arguments isKindOfClass:[NSNumber class]] && [call.arguments boolValue]];
      result(nil);
    } else if ([call.method isEqualToString:@"voice"]) {
      atomic_store(&gVoiceMuted, [call.arguments isKindOfClass:[NSNumber class]] && ![call.arguments boolValue]);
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
      result(@(headsetInUse(AVAudioSession.sharedInstance.currentRoute.outputs)));
    } else if ([call.method isEqualToString:@"routes"]) {
      result(routesNow());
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
                                                  [channel invokeMethod:@"headset" arguments:@(headsetInUse(AVAudioSession.sharedInstance.currentRoute.outputs))];
                                                  // And refreshes the list of devices to choose from.
                                                  [channel invokeMethod:@"routes" arguments:@(newDevice)];
                                                });
                                              }];
}

- (instancetype)init {
  if (self = [super init]) {
    atomic_init(&_reset, YES);
    atomic_init(&_strength, 0);
    atomic_init(&_chimeUntil, 0);
    _levelLock = OS_UNFAIR_LOCK_INIT;
    _dfnLock = OS_UNFAIR_LOCK_INIT;
    _cleanup = mic_cleanup_new(1);
  }
  return self;
}

- (void)setLevel:(MicChainSettings)s {
  os_unfair_lock_lock(&_levelLock);
  _levelSettings = (MicAutoLevelSettings){s.level, s.level_target_db, s.level_max_db, s.gate_db, s.boost};
  os_unfair_lock_unlock(&_levelLock);
}

// After a call: DeepFilterNet's model (8 or 36 MB before it's unpacked) isn't kept until the next one.
- (void)releaseModel {
  dropReadyDfn(); // first: from here on the audio thread finds none to take
  os_unfair_lock_lock(&_dfnLock);
  DfnBox *box = _dfnUse.box;
  _dfnUse.box = NULL;
  os_unfair_lock_unlock(&_dfnLock);
  freeDfnBox(box);
}

- (void)dealloc {
  mic_cleanup_free(_cleanup);
  freeDfnBox(_dfnUse.box);
}

- (void)audioProcessingInitializeWithSampleRate:(size_t)sampleRateHz channels:(size_t)channels {
  atomic_store(&_reset, YES);
}

- (void)audioProcessingRelease {
  atomic_store(&_reset, YES);
}

- (void)audioProcessingProcess:(RTC_OBJC_TYPE(RTCAudioBuffer) *)audioBuffer {
  const size_t frames = audioBuffer.frames;
  const size_t channels = MIN(audioBuffer.channels, (size_t)kMaxChannels);
  if (frames == 0 || frames > kMaxBlock || channels == 0) return;
  const size_t rate = frames * 100; // blocks are 10 ms
  // Into or out of call mode: everything starts fresh (RNNoise, and the gate from closed).
  const BOOL call = atomic_load(&gCallMode);
  const int strength = atomic_load(&_strength);
  const int engine = atomic_load(&gEngine);
  const BOOL restart = atomic_exchange(&_reset, NO) || call != _wasCall || rate != _rate;
  const BOOL muted = atomic_load(&gVoiceMuted);
  if (muted) {
    // Keep muted samples out of the filters, including their delay lines.
    // StreamVoiceWriter still checks for a mute during this callback.
    for (size_t c = 0; c < audioBuffer.channels; c++) {
      memset([audioBuffer rawBufferForChannel:c], 0, frames * sizeof(float));
    }
  }
  if (mic_cleanup_paused(&_mutedBlocks, muted, restart)) return;
  const BOOL reset = restart || !_usedStrength;
  const BOOL changed = engine != _usedEngine;
  _rate = rate;
  _wasCall = call;
  _usedStrength = strength;
  _usedEngine = engine;
  const uint64_t until = atomic_load(&_chimeUntil);
  const BOOL blocked = until && uptimeNs() < until;
  float *first = [audioBuffer rawBufferForChannel:0];
  if (!strength) {
    // Switching suppression off mid-call must leave the sound untouched.
    // Only a new capture device or an explicit settle arms this guard.
    if (mic_cleanup_startup(&_startup, _cleanup, first, (int)frames, restart, blocked)) {
      for (size_t c = 1; c < audioBuffer.channels; c++) {
        memcpy([audioBuffer rawBufferForChannel:c], first, frames * sizeof(float));
      }
    }
    return;
  }
  _startup.blocks = 0;
  os_unfair_lock_lock(&_dfnLock); // (until the model has cleaned this block, below)
  _dfnUse.wanted = dfnModelFor(engine);
  if (reset || changed) _dfnAtten = -1;
  if (reset) mic_auto_level_reset(&_level);
  // A cold model initially outputs silence. Wait for a pause in speech.
  DfnBox *ready = !reset && mic_cleanup_in_word(_cleanup) ? NULL : atomic_exchange(&gDfnReady, NULL);
  if (ready != NULL) {
    freeDfnBox(_dfnUse.box);
    _dfnUse.box = ready;
    _dfnAtten = -1;
  }
  if (_dfnUse.box != NULL && _dfnUse.box->model != _dfnUse.wanted) {
    freeDfnBox(_dfnUse.box);
    _dfnUse.box = NULL;
  }
  const float atten = mic_denoise_attenuation(strength, engine == 2 && !call);
  if (_dfnUse.box != NULL && atten != _dfnAtten) {
    dfn_set_atten_lim(_dfnUse.box->dfn, atten);
    _dfnAtten = atten;
  }

  Dfn *model = _dfnUse.box ? _dfnUse.box->dfn : NULL;
  const float speech = mic_cleanup_process(_cleanup, first, (int)frames, strength, reset, changed, model,
                                           engine == 2, call, strength >= 3 && touching(), blocked);
  os_unfair_lock_unlock(&_dfnLock);
  os_unfair_lock_lock(&_levelLock);
  const MicAutoLevelSettings settings = _levelSettings;
  os_unfair_lock_unlock(&_levelLock);
  mic_auto_level_process(&_level, &settings, speech, first, (int)frames);
  const size_t copies = call ? audioBuffer.channels : channels;
  for (size_t c = 1; c < copies; c++) {
    memcpy([audioBuffer rawBufferForChannel:c], first, frames * sizeof(float));
  }
  if (call) return;
  // A second channel the voice engine has but this doesn't clean: send it silent rather than raw.
  for (size_t c = channels; c < audioBuffer.channels; c++) {
    memset([audioBuffer rawBufferForChannel:c], 0, frames * sizeof(float));
  }
}

@end
