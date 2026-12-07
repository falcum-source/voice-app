// The Windows and Android apps' microphone clean-up: RNNoise and a noise gate, the same as the browser version's
// (native/voice_clean, plugged into the voice engine by windows/runner/voice_clean_windows.cpp and
// android/.../VoiceClean.kt). It gives the apps the website's noise suppression strengths and input volume.
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class VoiceClean {
  VoiceClean._();

  static const _channel = MethodChannel('destinova/voice_clean');

  /// Whether this app has it: the Windows and Android apps (the website has its own, iPhones only on/off).
  static bool get available =>
      !kIsWeb && (defaultTargetPlatform == TargetPlatform.windows || defaultTargetPlatform == TargetPlatform.android);

  /// Sets the [strength] (0 off to 3 strong) and input [volume] (1 as it comes, up to 2). It plugs into the voice
  /// engine once that has started, so it's called again once you're in voice. False if it couldn't be plugged in yet.
  static Future<bool> set({required int strength, required double volume}) async {
    if (!available) return false;
    try {
      return await _channel.invokeMethod<bool>('set', {'strength': strength, 'volume': volume}) ?? false;
    } catch (e) {
      debugPrint('Voice clean-up: $e');
      return false;
    }
  }
}
