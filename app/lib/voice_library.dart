// The Windows app: the voice library (WebRTC, through the flutter_webrtc and livekit_client plugins) starts the first
// time it's needed (joining a call, the device lists in Settings, the screen picker), not when the app opens. Until
// then none of WebRTC is in the app: not its threads, its audio devices or its memory (windows/runner/voice_plugins.h).
// Once started it stays until the app closes. Elsewhere it's always there.
import 'package:flutter/foundation.dart';

import 'audio_mode.dart';
import 'desktop.dart';

class VoiceLibrary {
  VoiceLibrary._();

  static bool get _later => Desktop.available;
  static bool _started = false;
  static Future<void>? _starting;
  static final _waiting = <void Function()>[];

  /// When it was started this time (performance report); null while it isn't.
  static DateTime? startedAt;

  /// The app's game audio setting at start, for the voice engine (main.dart).
  static bool gameAudio = true;

  /// Whether the voice library is there now (calling into it before would fail).
  static bool get loaded => !_later || _started;

  /// Starts it if it isn't yet, and finishes once it's there with the voice engine set up.
  static Future<void> load() {
    // A user can confirm while the plugins are loaded but the engine is
    // still starting. Both callers must wait for the same initialization.
    if (_starting != null) return _starting!;
    if (loaded) return Future.value();
    return _starting ??= () async {
      try {
        await Desktop.loadVoice();
      } catch (e) {
        debugPrint('Voice library: $e');
      }
      startedAt = DateTime.now();
      await startAudioEngine(gameAudio: gameAudio);
      _started = true;
      for (final run in List.of(_waiting)) {
        try {
          run();
        } catch (e) {
          debugPrint('Voice library: $e');
        }
      }
      _waiting.clear();
    }().whenComplete(() => _starting = null);
  }

  /// Runs [run] once the voice library is there (now if it is), without starting it.
  static void whenLoaded(void Function() run) {
    if (loaded) {
      run();
    } else {
      _waiting.add(run);
    }
  }
}
