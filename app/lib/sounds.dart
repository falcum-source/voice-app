// The short chimes for joining and leaving voice (a rising one in, a falling one out).
import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';

class Sounds {
  Sounds._();
  static final instance = Sounds._();

  AudioPlayer? _player;

  /// Gets the player ready. Call once at start, before any call: on Android, setting how it plays also resets the
  /// phone's audio mode, which mid-call would break the call's sound. It takes no audio focus, so your game's music
  /// keeps playing under it.
  Future<void> init() async {
    try {
      final player = AudioPlayer()..setReleaseMode(ReleaseMode.stop);
      if (defaultTargetPlatform == TargetPlatform.android && !kIsWeb) {
        await player.setAudioContext(
          AudioContext(
            android: const AudioContextAndroid(
              audioFocus: AndroidAudioFocus.none,
              contentType: AndroidContentType.sonification,
              usageType: AndroidUsageType.assistanceSonification,
            ),
          ),
        );
      }
      await player.setVolume(.6);
      _player = player;
    } catch (e) {
      debugPrint('Sounds unavailable: $e');
    }
  }

  void joined() => _play('sounds/join.wav');
  void left() => _play('sounds/leave.wav');

  void _play(String asset) {
    final player = _player;
    if (player == null) return;
    unawaited(
      player.play(AssetSource(asset)).catchError((Object e) {
        debugPrint('Couldn’t play $asset: $e');
      }),
    );
  }
}
