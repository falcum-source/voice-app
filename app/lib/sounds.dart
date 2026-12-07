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
      final alerts = AudioPlayer()..setReleaseMode(ReleaseMode.stop);
      if (defaultTargetPlatform == TargetPlatform.android && !kIsWeb) {
        await alerts.setAudioContext(
          AudioContext(
            android: const AudioContextAndroid(
              audioFocus: AndroidAudioFocus.none,
              contentType: AndroidContentType.sonification,
              usageType: AndroidUsageType.notification,
            ),
          ),
        );
      }
      await alerts.setVolume(_alertLoudness * alertVolume);
      _alerts = alerts;
    } catch (e) {
      debugPrint('Sounds unavailable: $e');
    }
  }

  /// Whether someone joining or leaving your voice room plays a chime (Settings → Notifications). Which messages play
  /// a sound is up to alerts.dart.
  bool voiceSounds = true;

  void joined() => _play('sounds/join.wav');
  void left() => _play('sounds/leave.wav');
  void otherJoined() {
    if (voiceSounds) _play('sounds/join.wav');
  }

  void otherLeft() {
    if (voiceSounds) _play('sounds/leave.wav');
  }

  /// Someone mentioned you or replied to you in a server.
  void pinged() => _play('sounds/ping.wav', alert: true);

  /// A new message in a DM or group chat.
  void message() => _play('sounds/message.wav', alert: true);

  /// How loud pings and messages are (Settings → Notifications), from 0.1 (soft) to 1 (as loud as they go).
  double alertVolume = 1;
  static const _alertLoudness = .6; // the player's volume at full

  void setAlertVolume(double volume) {
    alertVolume = volume.clamp(.1, 1);
    unawaited(_alerts?.setVolume(_alertLoudness * alertVolume).catchError((Object _) {}));
  }

  AudioPlayer? _alerts;
  final _lastAlert = <String, DateTime>{};

  void _play(String asset, {bool alert = false}) {
    // Pings and messages have their own player, so they don't cut off a voice chime (and vice versa). A burst of
    // the same sound plays it once, not a stutter; a ping still plays right after a message sound (it matters more).
    if (alert) {
      final now = DateTime.now();
      final last = _lastAlert[asset];
      if (last != null && now.difference(last) < const Duration(milliseconds: 1500)) return;
      _lastAlert[asset] = now;
    }
    final player = alert ? (_alerts ?? _player) : _player;
    if (player == null) return;
    unawaited(
      player.play(AssetSource(asset)).catchError((Object e) {
        debugPrint('Couldn’t play $asset: $e');
      }),
    );
  }
}
