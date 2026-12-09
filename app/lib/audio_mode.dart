// "Game audio mode": the reason this app exists.
//
// Normal voice apps open the microphone in phone-call mode. Phones then turn other sound down or off, so a game's
// own audio goes quiet while you talk. In game audio mode the voice chat plays as ordinary media instead:
//  * Android: normal (not in-call) audio mode, the media stream, and no audio focus taken, so the game keeps playing.
//  * iPhone: the audio session mixes with other apps, and Apple's call processing (which lowers other audio) is off.
// The trade-off: without the phone's call echo cancelling, use headphones, or friends may hear your game.
// So on an iPhone, game audio is only used with headphones (wired, Bluetooth, USB): without them voice is a normal
// call (Apple's echo and noise removal, other audio turned down), and it switches when headphones go in or out.
// Out of call mode an iPhone records from its back microphone (by the cameras, under your hand), which sounds muffled;
// ios/Runner/MicCleanup.m switches to the front or bottom microphone.
// LiveKit marks its audio-session controls experimental; they are the only way to choose these modes.
// ignore_for_file: experimental_member_use
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:livekit_client/livekit_client.dart';

bool get isAndroid => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
bool get isIOS => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
bool get isPhone => isAndroid || isIOS;

/// A phone, in the app or in a phone's browser: the phone picks the microphone and speaker itself (headphones,
/// Bluetooth), and a phone browser lists no devices to choose from.
bool get onPhone =>
    defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS;

const _gameAndroid = AndroidAudioSessionConfiguration(
  audioMode: AndroidAudioMode.normal,
  manageAudioFocus: false,
  streamType: AndroidAudioStreamType.music,
  usageType: AndroidAudioAttributesUsageType.media,
  contentType: AndroidAudioAttributesContentType.speech,
);

const _gameApple = AppleAudioSessionConfiguration(
  category: AppleAudioCategory.playAndRecord,
  categoryOptions: {
    AppleAudioCategoryOption.mixWithOthers,
    AppleAudioCategoryOption.allowBluetoothA2DP,
    AppleAudioCategoryOption.allowAirPlay,
    AppleAudioCategoryOption.defaultToSpeaker,
  },
  mode: AppleAudioMode.default_,
);

// Game audio with a Bluetooth headset's microphone, only when that microphone is chosen (phone_audio.dart): A2DP
// (music quality) has no microphone, so the headset goes on its call profile (HFP). That sounded poor outside Apple's
// voice-chat mode, so it's voice chat as in other voice apps (Apple's call processing and AirPods' better call link),
// still mixing with the game and with Apple's ducking of it kept as low as it goes.
const _gameAppleHeadsetMic = AppleAudioSessionConfiguration(
  category: AppleAudioCategory.playAndRecord,
  categoryOptions: {
    AppleAudioCategoryOption.mixWithOthers,
    AppleAudioCategoryOption.allowBluetooth,
    AppleAudioCategoryOption.allowBluetoothA2DP,
    AppleAudioCategoryOption.allowAirPlay,
    AppleAudioCategoryOption.defaultToSpeaker,
  },
  mode: AppleAudioMode.voiceChat,
);

/// iPhone: a Bluetooth headset's microphone was chosen, so game audio keeps the headset on its call profile.
bool iphoneBluetoothMic = false;

/// iPhone: turns [iphoneBluetoothMic] on or off and, in game audio mode, sets the audio session up again for it.
Future<void> setIphoneBluetoothMic(bool on) async {
  if (!isIOS || iphoneBluetoothMic == on) return;
  iphoneBluetoothMic = on;
  if (!iphoneGameAudio.value) return;
  try {
    await _setGameSession();
  } catch (error) {
    debugPrint('Bluetooth microphone: $error');
  }
}

Future<void> _setGameSession() async {
  if (iphoneBluetoothMic) {
    // Apple's call processing is on: the app's own clean-up steps back as in call mode (MicCleanup.m, gCallMode).
    await _mic.invokeMethod('callMode', true);
    await _mic.invokeMethod('appleDucking');
    await AudioManager.instance.setPlatformVoiceProcessingAllowed(true);
    await AudioManager.instance.setAudioSessionOptions(
      const AudioSessionOptions.communication(apple: _gameAppleHeadsetMic),
    );
    await _mic.invokeMethod('appleDucking');
    return;
  }
  await _mic.invokeMethod('callMode', false);
  final apple = iphoneFix('appleVoice');
  if (apple) await _mic.invokeMethod('appleDucking');
  await AudioManager.instance.setPlatformVoiceProcessingAllowed(apple);
  await AudioManager.instance.setAudioSessionOptions(const AudioSessionOptions.communication(apple: _gameApple));
  if (apple) await _mic.invokeMethod('appleDucking');
  await _mic.invokeMethod('pickMic');
}

/// Game audio mode as the app started with it: on Android, the mode voice is in until the app is opened again.
bool gameAudioAtStart = true;

/// Called once when the app starts. On Android the choice is fixed until the app is opened again,
/// because WebRTC reads it when its audio engine is created.
Future<void> startAudioEngine({required bool gameAudio}) async {
  if (kIsWeb) return;
  gameAudioAtStart = gameAudio;
  try {
    await LiveKitClient.initialize(
      initialAudioSessionOptions: isAndroid && gameAudio ? const AudioSessionOptions.communication(android: _gameAndroid) : null,
    );
  } catch (error) {
    debugPrint('Audio engine setup failed: $error');
  }
}

/// iPhone: whether voice is in game audio mode right now (game audio on and headphones in). Shown as the
/// "Game audio on" chip.
final iphoneGameAudio = ValueNotifier<bool>(false);

/// iPhone: whether headphones (wired, Bluetooth, USB) are what sound plays on.
Future<bool> iphoneHeadset() async {
  if (!isIOS) return false;
  try {
    return await _mic.invokeMethod<bool>('headset') ?? false;
  } catch (error) {
    debugPrint('Headset check: $error');
    return false;
  }
}

/// iPhone: [changed] is called with whether headphones are in use whenever the sound's route changes.
void watchIphoneHeadset(void Function(bool headset) changed) {
  if (!isIOS) return;
  _mic.setMethodCallHandler((call) async {
    if (call.method == 'headset') changed(call.arguments == true);
    // The devices to choose from changed (lib/phone_audio.dart); true when a new one was connected.
    if (call.method == 'routes') onIphoneRoutes?.call(call.arguments == true);
  });
}

/// iPhone: called when the sound's route changes, with whether a device was just connected (see [watchIphoneHeadset]).
void Function(bool newDevice)? onIphoneRoutes;

/// Called just before joining voice (after microphone permission is granted), and on an iPhone again when
/// headphones go in or out. On an iPhone game audio is only used with headphones.
Future<void> applyAudioMode({required bool gameAudio}) async {
  if (!isIOS) return;
  try {
    await sendIphoneFixes();
    final game = gameAudio && !iphoneFix('callMode') && (iphoneFix('speakerGame') || await iphoneHeadset());
    iphoneGameAudio.value = game;
    // Call mode is Apple's call processing with RNNoise on top (against taps and clicks); the rest of the app's own
    // mic clean-up, the sound chain and the fixes are left out (ios/Runner/MicCleanup.m, gCallMode), as on top of
    // Apple's they broke the sound.
    await _mic.invokeMethod('callMode', !game);
    if (game) {
      await _setGameSession();
    } else {
      await AudioManager.instance.setPlatformVoiceProcessingAllowed(true);
      await AudioManager.instance.setAudioSessionManagementMode(AudioSessionManagementMode.automatic);
    }
  } catch (error) {
    debugPrint('Audio mode setup failed: $error');
  }
}

const _mic = MethodChannel('destinova/mic');

/// iPhone: the app's own clean-up (RNNoise and a noise gate against typing, fingers on the phone, bumps;
/// ios/Runner/MicCleanup.m), at the noise suppression's strength (0 off, 1 light, 2 normal, 3 strong).
Future<void> setPhoneMicCleanup(int strength) async {
  if (!isIOS) return;
  try {
    await _mic.invokeMethod('set', {'on': strength > 0, 'strength': strength});
    await _mic.invokeMethod('tune', phoneMicTune.value?.levels);
  } catch (error) {
    debugPrint('Mic clean-up: $error');
  }
}

/// iPhone, "Tune to my voice": the low cut and gate levels tuned for this person (null: the standard ones). Loaded
/// from the settings at start (state.dart) and sent with the clean-up's strength.
final phoneMicTune = ValueNotifier<MicTune?>(null);

/// What "Tune to my voice" found (native/mic_tune.h, through ios/Runner/MicCleanup.m).
class MicTune {
  const MicTune({
    required this.strength,
    required this.lowCut,
    required this.open,
    required this.close,
    this.boost = 1,
    this.voice = 0,
    this.room = 0,
    this.taps = 0,
    this.kept = 0,
    this.noiseOut = 0,
    this.tapBlocks = 0,
    this.error = 0,
  });

  /// 0 fine; 1 too short, 2 too little talking, 3 no quiet moment.
  final int error;
  final int strength;
  final double lowCut;
  final double open;
  final double close;
  final double boost;
  final double voice;
  final double room;
  final double taps;
  final double kept;
  final double noiseOut;
  final int tapBlocks;

  static double _n(Object? v, double fallback) => v is num ? v.toDouble() : fallback;

  factory MicTune.fromMap(Map<Object?, Object?> map) => MicTune(
    error: (map['error'] as num?)?.toInt() ?? 0,
    strength: ((map['strength'] as num?)?.toInt() ?? 2).clamp(1, 3),
    lowCut: _n(map['lowCut'], 120),
    open: _n(map['open'], -46),
    close: _n(map['close'], -54),
    boost: _n(map['boost'], 1),
    voice: _n(map['voice'], 0),
    room: _n(map['room'], 0),
    taps: _n(map['taps'], 0),
    kept: _n(map['kept'], 0),
    noiseOut: _n(map['noiseOut'], 0),
    tapBlocks: (map['tapBlocks'] as num?)?.toInt() ?? 0,
  );

  /// What the native clean-up uses.
  Map<String, double> get levels => {'lowCut': lowCut, 'open': open, 'close': close};

  /// What's kept in the settings.
  Map<String, Object> toMap() => {
    'strength': strength,
    'lowCut': lowCut,
    'open': open,
    'close': close,
    'boost': boost,
    'voice': voice,
    'room': room,
    'taps': taps,
    'kept': kept,
    'noiseOut': noiseOut,
    'tapBlocks': tapBlocks,
  };
}

/// Sends the tuned levels (or none) to the clean-up; they apply from the next moment on, also mid-call.
Future<void> applyPhoneMicTune(MicTune? tune) async {
  phoneMicTune.value = tune;
  if (!isIOS) return;
  try {
    await _mic.invokeMethod('tune', tune?.levels);
  } catch (error) {
    debugPrint('Mic tune: $error');
  }
}

/// Starts recording the microphone for tuning. 'recording', or 'callMode' (no headphones: Apple's call processing
/// does the clean-up then, and the app's own, which this tunes, doesn't run), or null if it failed.
Future<String?> startMicTune() async {
  if (!isIOS) return null;
  try {
    return await _mic.invokeMethod<String>('tuneStart');
  } catch (error) {
    debugPrint('Mic tune: $error');
    return null;
  }
}

/// How far the recording is: seconds recorded, the microphone's level now (dB) and whether it's still recording.
Future<({double seconds, double level, bool recording})> micTuneStatus() async {
  try {
    final map = await _mic.invokeMapMethod<String, Object?>('tuneStatus') ?? const {};
    return (
      seconds: (map['seconds'] as num?)?.toDouble() ?? 0,
      level: (map['level'] as num?)?.toDouble() ?? -100,
      recording: map['recording'] == true,
    );
  } catch (error) {
    debugPrint('Mic tune: $error');
    return (seconds: 0.0, level: -100.0, recording: false);
  }
}

/// Stops recording and tunes from it (takes a moment). Null if it failed.
Future<MicTune?> finishMicTune() async {
  try {
    final map = await _mic.invokeMapMethod<Object?, Object?>('tuneFinish');
    return map == null ? null : MicTune.fromMap(map);
  } catch (error) {
    debugPrint('Mic tune: $error');
    return null;
  }
}

/// Stops recording and throws the recording away.
Future<void> cancelMicTune() async {
  if (!isIOS) return;
  try {
    await _mic.invokeMethod('tuneCancel');
  } catch (error) {
    debugPrint('Mic tune: $error');
  }
}

/// iPhone: Apple's microphone mode ('standard', 'voiceIsolation' or 'wideSpectrum'), as chosen for this app and as in
/// use now. Null before iOS 15 (no modes).
Future<({String preferred, String active})?> iphoneMicModes() async {
  if (!isIOS) return null;
  try {
    final modes = await _mic.invokeMapMethod<String, Object?>('micModes');
    if (modes == null) return null;
    return (preferred: '${modes['preferred']}', active: '${modes['active']}');
  } catch (error) {
    debugPrint('Mic modes: $error');
    return null;
  }
}

/// iPhone: opens iOS's Mic Mode panel, where Voice Isolation is chosen (it lists the modes while a call uses Apple's
/// call processing, so in call mode).
Future<void> showIphoneMicModes() async {
  if (!isIOS) return;
  try {
    await _mic.invokeMethod('showMicModes');
  } catch (error) {
    debugPrint('Mic modes: $error');
  }
}

/// iPhone sound fixes to try one at a time (Settings → Voice & audio, iPhone only). All off unless turned on there,
/// so nothing changes for anyone who leaves them alone. The ones on the microphone's sound are in
/// ios/Runner/MicCleanup.m (PhoneFixes); the rest are in this file, voice.dart (Apple's mic volume) and sounds.dart.
class IphoneFix {
  const IphoneFix(this.id, this.title, this.subtitle, {this.rejoin = false});
  final String id;
  final String title;
  final String subtitle;

  /// Takes effect the next time you join a room (the others at once).
  final bool rejoin;
}

const iphoneFixes = [
  IphoneFix(
    'appleVoice',
    'Apple’s echo and noise removal',
    'What call apps like Discord use: takes out hiss, clicks and sounds from your phone, with game audio turned down '
        'as little as Apple allows (iOS 17 or newer).',
    rejoin: true,
  ),
  IphoneFix(
    'appleGain',
    'Automatic mic volume',
    'The voice engine evens out your mic volume (Apple’s own with the fix above).',
    rejoin: true,
  ),
  IphoneFix(
    'callMode',
    'Full call mode, like Discord',
    'As if game audio mode were off, even with headphones: Apple’s call processing, and your game goes quieter.',
    rejoin: true,
  ),
  IphoneFix(
    'speakerGame',
    'Game audio on the speaker too',
    'Game audio mode without headphones as well, as before Dec 9 (no Apple call processing): to compare how your mic '
        'sounds. Friends may hear your game and themselves from your speaker.',
    rejoin: true,
  ),
  IphoneFix('hissCut', 'Cut hiss', 'Takes out the highest sounds (above 6.5 kHz), where hiss is.'),
  IphoneFix('volumeKeys', 'Silent mic while changing volume', 'Your mic goes quiet for a moment when you press the volume buttons.'),
  IphoneFix('hushChimes', 'Silent mic during message sounds', 'Your mic goes quiet while a message or ping sound plays.'),
  IphoneFix(
    'silentPush',
    'Silent notifications in voice',
    'iPhone notifications come without a sound while you’re in a voice room (they still show).',
    rejoin: true,
  ),
  IphoneFix('noChimes', 'No message sounds in voice', 'Messages and pings make no sound while you’re in a voice room.'),
  IphoneFix(
    'leaveMic',
    'Let the iPhone pick the mic',
    'Undoes the front mic choice (the iPhone picks, as before 0.1.9).',
    rejoin: true,
  ),
];

/// Which [iphoneFixes] are on (their ids); loaded and saved by the app state.
Set<String> iphoneFixesOn = {};

bool iphoneFix(String id) => isIOS && iphoneFixesOn.contains(id);

/// Sends the fixes that work on the microphone's sound to the iPhone app.
Future<void> sendIphoneFixes() async {
  if (!isIOS) return;
  try {
    await _mic.invokeMethod('fixes', {
      for (final id in iphoneFixesOn) id: true,
      // Apple's voice processing uses the iPhone's microphones together: it isn't given just one.
      if (iphoneFixesOn.contains('appleVoice')) 'leaveMic': true,
    });
  } catch (error) {
    debugPrint('iPhone fixes: $error');
  }
}

/// The appleVoice fix: other apps turned down as little as Apple allows, set again once the mic is running.
Future<void> appleDuckingAgain() async {
  if (!isIOS) return;
  try {
    await _mic.invokeMethod('appleDucking');
  } catch (error) {
    debugPrint('Apple ducking: $error');
  }
}

/// The microphone goes silent for [time] (the hushChimes fix).
Future<void> hushMic(Duration time) async {
  if (!isIOS) return;
  try {
    await _mic.invokeMethod('hush', time.inMilliseconds);
  } catch (error) {
    debugPrint('Hush: $error');
  }
}
