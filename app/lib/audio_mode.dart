// "Game audio mode": the reason this app exists.
//
// Normal voice apps open the microphone in phone-call mode. Phones then turn other sound down or off, so a game's
// own audio goes quiet while you talk. In game audio mode the voice chat plays as ordinary media instead:
//  * Android: normal (not in-call) audio mode, the media stream, and no audio focus taken, so the game keeps playing.
//  * iPhone: the audio session mixes with other apps, and Apple's call processing (which lowers other audio) is off.
// The trade-off: without the phone's call echo cancelling, use headphones, or friends may hear your game.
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

/// Called just before joining voice (after microphone permission is granted).
Future<void> applyAudioMode({required bool gameAudio}) async {
  if (!isIOS) return;
  try {
    if (gameAudio) {
      await AudioManager.instance.setPlatformVoiceProcessingAllowed(false);
      await AudioManager.instance.setAudioSessionOptions(const AudioSessionOptions.communication(apple: _gameApple));
      await _mic.invokeMethod('pickMic');
    } else {
      await AudioManager.instance.setPlatformVoiceProcessingAllowed(true);
      await AudioManager.instance.setAudioSessionManagementMode(AudioSessionManagementMode.automatic);
    }
  } catch (error) {
    debugPrint('Audio mode setup failed: $error');
  }
}

const _mic = MethodChannel('destinova/mic');

/// iPhone: the app's own clean-up against handling noise (fingers on the phone, bumps; ios/Runner/MicCleanup.m),
/// on together with noise suppression.
Future<void> setPhoneMicCleanup(bool on) async {
  if (!isIOS) return;
  try {
    await _mic.invokeMethod('set', {'on': on});
  } catch (error) {
    debugPrint('Mic clean-up: $error');
  }
}
