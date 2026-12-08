// The iPhone app's microphone clean-up against handling noise: fingers moving over the phone, rubbing, bumps and
// taps. In game audio mode Apple's voice processing is off (it would turn the game down), and the voice engine's own
// noise suppression only takes out steady noise (fans, hiss), so all of that went straight to friends.
//
// It runs on every 10 ms block of the microphone, after the voice engine's clean-up and before it's sent:
//  1. A low cut at 120 Hz: thumps and knocks are mostly below the voice.
//  2. A noise gate that only opens for voice: sound that lasts (30 ms in a row), is loud enough in the voice's range
//     (200 Hz to 4 kHz), and has most of its energy there. A bump is mostly low rumble and rubbing is mostly hiss, so
//     neither opens it. Once open it stays open while you talk, and closes 300 ms after you stop.
//  3. The sound is held back 20 ms, so the gate can open before the start of a word and nothing gets cut.
//
// It also picks which of the iPhone's microphones is used (pickMic, below).
#import "MicCleanup.h"

#import <AVFoundation/AVFoundation.h>
#import <flutter_webrtc/AudioManager.h>
#import <flutter_webrtc/AudioProcessingAdapter.h>
#import <math.h>
#import <stdatomic.h>
#import <string.h>

enum {
  kMaxChannels = 2,
  kDelayBlocks = 2,       // held back 20 ms
  kNeedBlocks = 3,        // 30 ms of voice in a row opens the gate
  kHoldBlocks = 30,       // closes 300 ms after the voice stops
  kMaxBlock = 960,        // 10 ms at up to 96 kHz
};

static const float kOpenDb = -46;   // the voice's range, in dB below a full-scale 16-bit signal
static const float kCloseDb = -54;
static const float kVoiceShare = 0.4f; // of the sound's energy that must be in the voice's range to open

typedef struct {
  float b0, b1, b2, a1, a2;
} Biquad;

typedef struct {
  float x1, x2, y1, y2;
} BiquadState;

static Biquad biquad(BOOL highPass, double hz, double rate) {
  const double w = 2 * M_PI * hz / rate, cw = cos(w), alpha = sin(w) / (2 * M_SQRT1_2);
  const double a0 = 1 + alpha;
  Biquad f;
  if (highPass) {
    f.b0 = (1 + cw) / 2 / a0;
    f.b1 = -(1 + cw) / a0;
  } else {
    f.b0 = (1 - cw) / 2 / a0;
    f.b1 = (1 - cw) / a0;
  }
  f.b2 = f.b0;
  f.a1 = -2 * cw / a0;
  f.a2 = (1 - alpha) / a0;
  return f;
}

static inline float run(const Biquad *f, BiquadState *s, float x) {
  const float y = f->b0 * x + f->b1 * s->x1 + f->b2 * s->x2 - f->a1 * s->y1 - f->a2 * s->y2;
  s->x2 = s->x1;
  s->x1 = x;
  s->y2 = s->y1;
  s->y1 = y;
  return y;
}

// Which built-in microphone is used. In game audio mode the audio session isn't in call mode (Apple's call processing
// would turn the game down), and with sound from the phone's speaker iOS then records from the back microphone, the
// one by the cameras, meant for filming what's in front of you. It faces away from you and sits right where the hand
// holding the phone goes, so friends heard you muffled, "like a hand over the mic". This picks the front microphone
// (facing you), else the bottom one (the one used for calls). Headphone, Bluetooth and other microphones are left
// alone: only the built-in microphone's own choice is set, and only while it's the one in use. In call mode (game
// audio off) Apple's processing chooses itself, so nothing is changed then. iOS forgets the choice when the session's
// mode or category changes, so it's made again on every route change.
static void pickMic(void) {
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
  for (NSString *side in @[ AVAudioSessionOrientationFront, AVAudioSessionOrientationBottom ]) {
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
static void pickMicSoon(void) {
  dispatch_async(dispatch_get_main_queue(), ^{
    pickMic();
  });
}

@interface MicCleanup () <ExternalAudioProcessingDelegate>
@end

@implementation MicCleanup {
  atomic_bool _on;
  atomic_bool _reset;
  size_t _rate;
  Biquad _lowCut, _voiceLow, _voiceHigh;
  BiquadState _lowCutState[kMaxChannels], _voiceLowState, _voiceHighState;
  float _ring[kMaxChannels][kMaxBlock * (kDelayBlocks + 1)];
  size_t _write;
  int _above, _hold;
  BOOL _open;
  float _gain, _attack, _release, _openLevel, _closeLevel;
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
  FlutterMethodChannel *channel = [FlutterMethodChannel methodChannelWithName:@"destinova/mic"
                                                              binaryMessenger:messenger];
  [channel setMethodCallHandler:^(FlutterMethodCall *call, FlutterResult result) {
    if ([call.method isEqualToString:@"set"]) {
      NSNumber *on = call.arguments[@"on"];
      BOOL next = [on isKindOfClass:[NSNumber class]] && on.boolValue;
      if (atomic_exchange(&cleanup->_on, next) != next) atomic_store(&cleanup->_reset, YES);
      result(nil);
    } else if ([call.method isEqualToString:@"pickMic"]) {
      pickMicSoon();
      result(nil);
    } else {
      result(FlutterMethodNotImplemented);
    }
  }];
  [NSNotificationCenter.defaultCenter addObserverForName:AVAudioSessionRouteChangeNotification
                                                  object:nil
                                                   queue:nil
                                              usingBlock:^(NSNotification *note) {
                                                pickMicSoon();
                                              }];
}

- (instancetype)init {
  if (self = [super init]) {
    atomic_init(&_on, NO);
    atomic_init(&_reset, YES);
  }
  return self;
}

- (void)setUpForRate:(size_t)rate {
  _rate = rate;
  _lowCut = biquad(YES, 120, rate);
  _voiceLow = biquad(YES, 200, rate);
  _voiceHigh = biquad(NO, 4000, rate);
  memset(_lowCutState, 0, sizeof(_lowCutState));
  memset(&_voiceLowState, 0, sizeof(_voiceLowState));
  memset(&_voiceHighState, 0, sizeof(_voiceHighState));
  memset(_ring, 0, sizeof(_ring));
  _write = 0;
  _above = 0;
  _hold = 0;
  _open = NO;
  _gain = 0;
  _attack = 1 - expf(-1 / (0.003f * rate));
  _release = 1 - expf(-1 / (0.06f * rate));
  // The voice engine's samples are 16-bit values held as floats.
  _openLevel = 32768 * powf(10, kOpenDb / 20);
  _closeLevel = 32768 * powf(10, kCloseDb / 20);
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
  if (atomic_exchange(&_reset, NO) || rate != _rate) [self setUpForRate:rate];

  float *data[kMaxChannels];
  for (size_t c = 0; c < channels; c++) data[c] = [audioBuffer rawBufferForChannel:c];

  // 1. The low cut, and how much of what's left is in the voice's range (measured on the first channel).
  double all = 0, voice = 0;
  for (size_t c = 0; c < channels; c++) {
    float *x = data[c];
    for (size_t i = 0; i < frames; i++) {
      const float y = run(&_lowCut, &_lowCutState[c], x[i]);
      x[i] = y;
      if (c == 0) {
        const float v = run(&_voiceHigh, &_voiceHighState, run(&_voiceLow, &_voiceLowState, y));
        all += (double)y * y;
        voice += (double)v * v;
      }
    }
  }
  const float voiceLevel = sqrtf((float)(voice / frames));
  const BOOL voiceLike = voiceLevel > _openLevel && all > 0 && voice / all > kVoiceShare;

  // 2. The gate.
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

  // 3. Into the delay line; out comes the block from 20 ms ago, faded in or out.
  const size_t size = frames * (kDelayBlocks + 1);
  const size_t read = (_write + size - kDelayBlocks * frames) % size;
  const float target = _open ? 1 : 0;
  float gain = _gain;
  for (size_t c = 0; c < channels; c++) {
    float *x = data[c];
    float *ring = _ring[c];
    gain = _gain;
    for (size_t i = 0; i < frames; i++) {
      ring[(_write + i) % size] = x[i];
      gain += (target - gain) * (target > gain ? _attack : _release);
      x[i] = ring[(read + i) % size] * gain;
    }
  }
  _gain = gain;
  _write = (_write + frames) % size;
  // A second channel the voice engine has but this doesn't clean: send it silent rather than raw.
  for (size_t c = channels; c < audioBuffer.channels; c++) {
    memset([audioBuffer rawBufferForChannel:c], 0, frames * sizeof(float));
  }
}

@end
