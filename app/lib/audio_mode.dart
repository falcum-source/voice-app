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
import 'dart:async';
import 'dart:math' show min;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState, WidgetsBinding;
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc show WebRTC;
import 'package:livekit_client/livekit_client.dart';

import 'desktop.dart';
import 'noise_models.dart';

bool get isAndroid => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
bool get isIOS => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
bool get isPhone => isAndroid || isIOS;

/// The apps with a native speech detector and microphone sound chain.
bool get appMicrophone => isPhone || (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows);
bool get canChooseNoiseEngine => appMicrophone && (!isAndroid || androidNoiseModels);

/// Speed on phones keeps RNNoise, the speech detector and startup guard
/// without running a second neural network on every 10 ms block.
/// Explicit engine choices are restored separately by savedMicProcessing.
const standardNoiseEngine = 2;
int get recommendedNoiseEngine {
  if (isPhone) return 1;
  return appMicrophone ? standardNoiseEngine : 0;
}

/// For now the phone apps have no input mode setting (push to talk): always voice activity.
bool get phoneInputMode => false;

/// For now the iPhone sound fixes (testing) are hidden in Settings and none of them is used; the saved ones are kept.
bool get showIphoneFixes => false;

/// A phone, in the app or in a phone's browser: the phone picks the microphone and speaker itself (headphones,
/// Bluetooth), and a phone browser lists no devices to choose from.
bool get onPhone =>
    defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS;

const gameAndroidSession = AndroidAudioSessionConfiguration(
  audioMode: AndroidAudioMode.normal,
  manageAudioFocus: false,
  streamType: AndroidAudioStreamType.music,
  usageType: AndroidAudioAttributesUsageType.media,
  contentType: AndroidAudioAttributesContentType.speech,
);

const gameAppleSession = AppleAudioSessionConfiguration(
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
const gameAppleHeadsetMicSession = AppleAudioSessionConfiguration(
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

// Call mode (no headphones, or the callMode fix): Apple's call processing, as LiveKit's own set-up, but mixing with
// other apps. Without mixing, another app starting its sound (a YouTube video on an iPad) took the sound away from the
// call, and iOS then stopped the app in the background, so you dropped out of voice. Mixing, the other app plays on
// (turned down by Apple's call processing, as before) and the call stays.
const callAppleSession = AppleAudioSessionConfiguration(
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

/// Apple's voiceChat session and the capture device must agree on Voice Processing I/O.
bool get iphoneCallProcessing => isIOS && (!iphoneGameAudio.value || iphoneBluetoothMic);

/// iPhone: turns [iphoneBluetoothMic] on or off and, in game audio mode, sets the audio session up again for it.
Future<void> setIphoneBluetoothMic(bool on) async {
  if (!isIOS || iphoneBluetoothMic == on) return;
  iphoneBluetoothMic = on;
  if (!iphoneGameAudio.value) return;
  try {
    await _setIphoneSession();
  } catch (error) {
    debugPrint('Bluetooth microphone: $error');
  }
}

Future<void> _setIphoneSession() async {
  final game = iphoneGameAudio.value;
  final call = iphoneCallProcessing;
  final apple = call || iphoneFix('appleVoice');
  // Changing the route can trigger more device events while iOS is busy.
  // Keep the session and the native microphone on the latest choice.
  bool current() => game == iphoneGameAudio.value && call == iphoneCallProcessing;
  await _mic.invokeMethod('callMode', call);
  if (game && apple && current()) await _mic.invokeMethod('appleDucking');
  if (!current()) return;
  await AudioManager.instance.setPlatformVoiceProcessingAllowed(apple);
  if (!current()) return;
  await AudioManager.instance.setAudioSessionOptions(
    AudioSessionOptions.communication(apple: game ? (call ? gameAppleHeadsetMicSession : gameAppleSession) : callAppleSession),
  );
  if (game && apple && current()) await _mic.invokeMethod('appleDucking');
  if (!call && current()) await _mic.invokeMethod('pickMic');
}

/// Game audio mode as the app started with it: on Android, the mode voice is in until the app is opened again.
bool gameAudioAtStart = true;

/// Finished once the voice engine and the app's sounds are set up. On computers main.dart does that just after the
/// app is on screen, so it opens sooner, and on phones once it's there with what it opens on ([untilOpened]); joining
/// voice and getting a room ready wait for it first.
Future<void> audioEngineReady = Future.value();

/// Completed by the first one who wants to talk ([wantAudioEngine]). (Tests put their own here.)
Completer<void> audioEngineWanted = Completer();

/// Someone wants to talk now: a voice engine still waiting for the app to open starts at once.
void wantAudioEngine() {
  if (!audioEngineWanted.isCompleted) audioEngineWanted.complete();
}

/// Phones: starting the voice engine holds up the thread that draws the app and that takes the phone's launch screen
/// away. So it waits until the app's first screen is there and nothing it opens on is still coming ([opening]), and until
/// no finger has moved anything for a moment (a list scrolled right away would stop halfway), or for [wantAudioEngine].
/// Not longer than 5 seconds, on a network that's slow or gone.
Future<void> untilOpened(bool Function() opening, {@visibleForTesting bool Function()? drawn}) async {
  final binding = WidgetsBinding.instance;
  // Opened in the background: there may never be a screen. (Not [WidgetsBinding.framesEnabled], which is off too until
  // main.dart has put the app in place.)
  const away = {AppLifecycleState.hidden, AppLifecycleState.paused, AppLifecycleState.detached};
  if (away.contains(binding.lifecycleState)) return;
  final opened = Completer<void>();
  var looks = 0;
  var still = 0;
  // Half a second from the last touch: what it set going has mostly come to rest by then.
  void touched(PointerEvent _) => still = -8;
  binding.pointerRouter.addGlobalRoute(touched);
  final look = Timer.periodic(const Duration(milliseconds: 50), (_) {
    still = (drawn?.call() ?? binding.firstFrameRasterized) && !opening() ? still + 1 : min(still, 0);
    // So the last look too: what came last has been drawn, and the phone had a moment to put the app on screen.
    if (still == 2 || ++looks == 100) opened.complete();
  });
  await Future.any([opened.future, audioEngineWanted.future]);
  look.cancel();
  binding.pointerRouter.removeGlobalRoute(touched);
}

/// Called once when the app starts. On Android the choice is fixed until the app is opened again,
/// because WebRTC reads it when its audio engine is created.
Future<void> startAudioEngine({required bool gameAudio}) async {
  if (kIsWeb) return;
  gameAudioAtStart = gameAudio;
  if (isPhone) {
    // With the voice library's own settings: they're what phones have always had. (Only the first start counts, and that
    // was the one for its list of devices.) The settings below have never been in use there, and would change how calls
    // sound.
    try {
      await rtc.WebRTC.initialize(options: {'logSeverity': 'none'});
    } catch (error) {
      debugPrint('Voice engine: $error');
    }
  }
  try {
    await LiveKitClient.initialize(
      initialAudioSessionOptions: isAndroid && gameAudio ? const AudioSessionOptions.communication(android: gameAndroidSession) : null,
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

/// iPhone: headsets (by name) that lose the sound as soon as game audio mode is set. Game audio mode leaves the
/// headset's call profile out (that's what keeps the game loud), and some headsets (a SteelSeries Arctis on an iPad)
/// then don't take the sound at all: it went to the speaker, which made voice a call, which brought the headset back,
/// which made it game audio again, so sound and microphone flipped between the headset and the iPad every second or
/// two. Such a headset stays in call mode (with its own microphone) until the app is opened again.
final _callOnlyHeadsets = <String>{};
String? _gameHeadset;
DateTime? _gameSince;

/// Read the route and the headset name together. During a Bluetooth switch
/// two separate queries can describe different outputs.
Future<String?> _headsetName() async {
  try {
    final routes = await _mic.invokeMapMethod<String, Object?>('routes');
    if (routes?['headset'] != true) return null;
    final outputs = routes?['outputs'];
    if (outputs is List && outputs.isNotEmpty && outputs.first is Map) return (outputs.first as Map)['name'] as String? ?? '';
  } catch (error) {
    debugPrint('Sound route: $error');
  }
  return null;
}

/// Allow time for temporary route changes when connecting a headset or
/// switching Bluetooth profiles. An established headset falling back to
/// the speaker needs call processing right away.
bool get _headsetSettling {
  final since = _gameSince;
  return since != null && DateTime.now().difference(since) <= const Duration(seconds: 6);
}

Duration iphoneRouteDelay(bool headset) =>
    headset || _headsetSettling || iphoneBluetoothMic ? const Duration(milliseconds: 800) : Duration.zero;

void _iphoneGameLostHeadset() {
  final settling = _headsetSettling;
  final name = _gameHeadset;
  _gameSince = null;
  if (!settling || name == null || name.isEmpty) return;
  _callOnlyHeadsets.add(name);
  debugPrint('Game audio mode lost $name: kept in call mode');
}

/// iPhone: called when the sound's route changes, with whether a device was just connected (see [watchIphoneHeadset]).
void Function(bool newDevice)? onIphoneRoutes;

/// Called just before joining voice (after microphone permission is granted), and on an iPhone again when
/// headphones go in or out. On an iPhone game audio is only used with headphones.
Future<void> applyAudioMode({required bool gameAudio, required bool Function() current, bool routeChange = false}) async {
  if (!isIOS) return;
  try {
    if (!routeChange) await sendIphoneFixes();
    var game = gameAudio && !iphoneFix('callMode');
    if (game && !iphoneFix('speakerGame')) {
      final name = await _headsetName();
      if (!current()) return;
      game = name != null && !_callOnlyHeadsets.contains(name);
      if (routeChange && game == iphoneGameAudio.value) return;
      if (!game && iphoneGameAudio.value) _iphoneGameLostHeadset();
      if (game && !iphoneGameAudio.value) {
        _gameHeadset = name;
        _gameSince = DateTime.now();
      }
    }
    if (!current()) return;
    iphoneGameAudio.value = game;
    // In call mode Apple handles echo and rumble. Keep the startup gate, noise removal,
    // speech levelling and limiter. Leave out the ongoing gate, EQ and compressor
    // because they interfere with Apple's processing (MicCleanup.m, gCallMode).
    await _setIphoneSession();
  } catch (error) {
    debugPrint('Audio mode setup failed: $error');
  }
}

const _mic = MethodChannel('destinova/mic');

/// The apps' own clean-up (the noise removal and a noise gate against typing, clicks, fingers on the phone, bumps:
/// ios/Runner/MicCleanup.m on the iPhone, native/mic_cleanup.h on Windows and Android), at the noise suppression's
/// strength (0 off, 1 light, 2 normal, 3 strong), with the noise removal [engine] (0 Lighter: DeepFilterNet 3, 1
/// Speed: RNNoise, 2 Standard: low latency and RNNoise). Windows and Android fetch DeepFilterNet's model the first time
/// (noise_models.dart): RNNoise cleans until it's there, then it's sent again with the model's folder.
Future<void> setAppMicCleanup(int strength, int engine) {
  if (!appMicrophone) return Future.value();
  _releaseCleanup?.cancel();
  _releaseCleanup = null;
  final active = _sentCleanup;
  // Phones always send it: Android also joins a voice engine that was started anew with it.
  if (Desktop.available && active != null && active.strength == strength && active.engine == engine) {
    return active.ready;
  }
  final ready = _applyCleanup(strength, engine);
  _sentCleanup = (strength: strength, engine: engine, ready: ready);
  return ready;
}

Object? _cleanup;
({int strength, int engine, Future<void> ready})? _sentCleanup;
Timer? _releaseCleanup;

/// Keep the filter warm through a room switch (on Windows also a short mute).
/// A hang-up cancels pending model loads immediately, even before the first
/// block, and gives back the memory of the noise removal's model.
void releaseMicCleanup({bool standby = false}) {
  if (_sentCleanup == null) return;
  if (standby) {
    _releaseCleanup ??= Timer(const Duration(seconds: 12), releaseMicCleanup);
    return;
  }
  _releaseCleanup?.cancel();
  _releaseCleanup = null;
  _sentCleanup = null;
  _cleanup = null;
  unawaited(_mic.invokeMethod<void>('releaseCleanup').catchError((Object error) {
    debugPrint('Releasing mic clean-up: $error');
  }));
}

Future<void> _applyCleanup(int strength, int engine) async {
  // Two calls can have identical settings. Only the current request owns
  // the result of a late file lookup or download.
  final request = _cleanup = Object();
  Future<void> send(String? modelDir) async {
    try {
      await _mic.invokeMethod('set', {
        'on': strength > 0,
        'strength': strength,
        'engine': engine,
        'modelDir': ?modelDir,
      });
    } catch (error) {
      debugPrint('Mic clean-up: $error');
    }
  }

  if (isIOS || strength == 0) return send(null);
  final here = await noiseModelDirIfHere(engine);
  if (_cleanup != request) return;
  await send(here);
  if (_cleanup != request || here != null || engine == 1) return;
  // Fetched meanwhile (joining voice doesn't wait for it), then sent again if the settings haven't changed.
  unawaited(
    fetchNoiseModel(engine).then((dir) async {
      if (dir != null && _cleanup == request) await send(dir);
    }),
  );
}

/// Windows app, for the performance report: what the microphone's clean-up cost since the last call. [blocks] 10 ms
/// blocks went through it; the noise removal and gate took [cleanupMs] in all (its slowest block [worstMs]) and the
/// sound chain [chainMs]; [running] is what cleans (0 off, 1 RNNoise, 2 DeepFilterNet 3, 3 DeepFilterNet's
/// low-latency model then RNNoise). Null elsewhere.
Future<({int blocks, double cleanupMs, double chainMs, double worstMs, int running})?> readMicTiming() async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.windows) return null;
  try {
    final map = await _mic.invokeMapMethod<String, Object?>('timing');
    if (map == null) return null;
    double ms(String key) => (map[key] as num?)?.toDouble() ?? 0;
    return (
      blocks: (map['blocks'] as num?)?.toInt() ?? 0,
      cleanupMs: ms('cleanupMs'),
      chainMs: ms('chainMs'),
      worstMs: ms('worstMs'),
      running: (map['running'] as num?)?.toInt() ?? 0,
    );
  } catch (_) {
    return null;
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
