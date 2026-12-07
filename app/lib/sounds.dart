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
      await alerts.setVolume(.6);
      _alerts = alerts;
    } catch (e) {
      debugPrint('Sounds unavailable: $e');
    }
  }

  /// Which sounds play (Settings → Notifications): someone joining or leaving your voice room, and pings and
  /// messages.
  bool voiceSounds = true;
  bool messageSounds = true;

  void joined() => _play('sounds/join.wav');
  void left() => _play('sounds/leave.wav');
  void otherJoined() {
    if (voiceSounds) _play('sounds/join.wav');
  }

  void otherLeft() {
    if (voiceSounds) _play('sounds/leave.wav');
  }

  /// Someone mentioned you or replied to you in a server.
  void pinged() {
    if (messageSounds) _play('sounds/ping.wav', alert: true);
  }

  /// A new message in a DM or group chat.
  void message() {
    if (messageSounds) _play('sounds/message.wav', alert: true);
  }

  AudioPlayer? _alerts;
  DateTime _lastAlert = DateTime(0);

  void _play(String asset, {bool alert = false}) {
    // Pings and messages have their own player, so they don't cut off a voice chime (and vice versa); a burst of
    // them plays one sound, not a stutter.
    if (alert) {
      final now = DateTime.now();
      if (now.difference(_lastAlert) < const Duration(milliseconds: 1500)) return;
      _lastAlert = now;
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
