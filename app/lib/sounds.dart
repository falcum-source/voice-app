// The short chimes for joining and leaving voice (a rising one in, a falling one out), and for messages, and the
// ringtone while someone calls you. A seasonal theme (Settings → Appearance) has its own set:
// assets/sounds/<theme>_join.wav and so on.
import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';

import 'audio_mode.dart';

class Sounds {
  Sounds._();
  static final instance = Sounds._();

  AudioPlayer? _player;

  /// Gets the player ready. Call once at start, before any call: on Android, setting how it plays also resets the
  /// phone's audio mode, which mid-call would break the call's sound. It takes no audio focus, so your game's music
  /// keeps playing under it.
  Future<void> init() async {
    try {
      // No progress bar for effects. The default updater requests a frame for every position read.
      final player = AudioPlayer()..positionUpdater = null;
      player.setReleaseMode(ReleaseMode.stop);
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
      final alerts = AudioPlayer()..positionUpdater = null;
      alerts.setReleaseMode(ReleaseMode.stop);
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
      final ring = AudioPlayer()..positionUpdater = null;
      if (defaultTargetPlatform == TargetPlatform.android && !kIsWeb) {
        await ring.setAudioContext(
          AudioContext(
            android: const AudioContextAndroid(
              audioFocus: AndroidAudioFocus.none,
              contentType: AndroidContentType.sonification,
              usageType: AndroidUsageType.notification,
            ),
          ),
        );
      }
      await ring.setVolume(_alertLoudness * alertVolume);
      _ring = ring;
    } catch (e) {
      debugPrint('Sounds unavailable: $e');
    }
  }

  /// Whether someone joining or leaving your voice room plays a chime (Settings → Notifications). Which messages play
  /// a sound is up to alerts.dart.
  bool voiceSounds = true;

  /// The seasonal theme whose sounds play ('winter', 'christmas'), or null for the usual ones. Set by the appearance.
  String? soundSet;

  static const _soundSets = {'winter', 'christmas'};
  String _sound(String name) =>
      _soundSets.contains(soundSet) ? 'sounds/${soundSet}_$name.wav' : 'sounds/$name.wav';

  void joined() => _play(_sound('join'));
  void left() => _play(_sound('leave'));
  void otherJoined() {
    if (voiceSounds) _play(_sound('join'));
  }

  void otherLeft() {
    if (voiceSounds) _play(_sound('leave'));
  }

  /// A stream (a shared screen) starting or ending in your voice room, yours or someone else's, and someone starting
  /// or stopping watching yours. Same set for every theme; off with the voice chimes.
  void streamStarted() {
    if (voiceSounds) _play('sounds/stream_start.wav');
  }

  void streamEnded() {
    if (voiceSounds) _play('sounds/stream_end.wav');
  }

  void viewerJoined() {
    if (voiceSounds) _play('sounds/viewer_join.wav');
  }

  void viewerLeft() {
    if (voiceSounds) _play('sounds/viewer_leave.wav');
  }

  /// You muted or unmuted your mic, deafened or undeafened (falling notes off, rising notes on). Same set for every
  /// theme.
  void muted(bool on) => _play(on ? 'sounds/mute.wav' : 'sounds/unmute.wav');
  void deafened(bool on) => _play(on ? 'sounds/deafen.wav' : 'sounds/undeafen.wav');

  /// Someone mentioned you or replied to you in a server.
  void pinged() => _play(_sound('ping'), alert: true);

  /// A new message in a DM or group chat.
  void message() => _play(_sound('message'), alert: true);

  /// How loud pings, messages and the ringtone are (Settings → Notifications), from 0.1 (soft) to 1 (as loud as
  /// they go).
  double alertVolume = 1;
  static const _alertLoudness = .6; // the player's volume at full

  void setAlertVolume(double volume) {
    alertVolume = volume.clamp(.1, 1);
    unawaited(_alerts?.setVolume(_alertLoudness * alertVolume).catchError((Object _) {}));
    unawaited(_ring?.setVolume(_alertLoudness * alertVolume).catchError((Object _) {}));
  }

  // ---------- The ringtone ----------

  /// Whether a call to you rings (Settings → Notifications).
  bool get ringSound => _ringSound;
  bool _ringSound = true;
  set ringSound(bool on) {
    _ringSound = on;
    _updateRing();
  }

  /// Someone's calling you in a DM or group chat ([on]), or no longer is (you answered or declined, they hung up, or
  /// it rang out): the ringtone plays over and over until then. While you're in another call it plays once, so it
  /// doesn't keep going over the people you're talking with.
  void calling(bool on) {
    _calling = on;
    _updateRing();
  }

  /// The ringtone once, to hear what it's like (Settings → Notifications). Not while a call rings.
  void ringSample() {
    if (!_ringing) _startRing(loop: false);
  }

  AudioPlayer? _ring;
  bool _calling = false;
  bool _ringing = false;

  void _updateRing() {
    final ring = _calling && _ringSound;
    if (ring == _ringing) return;
    _ringing = ring;
    if (ring) {
      _startRing(loop: !inCall());
    } else {
      unawaited(_ring?.stop().catchError((Object _) {}));
    }
  }

  void _startRing({required bool loop}) {
    final player = _ring;
    if (player == null) return;
    // iPhone sound fixes (audio_mode.dart), as for pings and messages.
    if (inCall()) {
      if (iphoneFix('noChimes')) return;
      if (iphoneFix('hushChimes')) unawaited(hushMic(const Duration(milliseconds: 1500)));
    }
    unawaited(
      () async {
        await iphoneAudio(duck: false); // over your music, and silent with the phone on silent
        await player.setReleaseMode(loop ? ReleaseMode.loop : ReleaseMode.stop);
        await player.play(AssetSource('sounds/ring.wav'));
        // Answered, declined or hung up while it was starting.
        if (loop && !_ringing) await player.stop();
      }().catchError((Object e) {
        debugPrint('Couldn’t play the ringtone: $e');
      }),
    );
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
    // iPhone sound fixes (audio_mode.dart): in voice, friends heard these through your mic.
    if (alert && inCall()) {
      if (iphoneFix('noChimes')) return;
      if (iphoneFix('hushChimes')) unawaited(hushMic(const Duration(milliseconds: 1500)));
    }
    unawaited(
      () async {
        // Pings and messages come outside calls: on an iPhone they mix in with your music (see iphoneAudio). The
        // join and leave chimes come as a call starts or ends, whose sound the call itself sets up.
        if (alert) await iphoneAudio(duck: false);
        await player.play(AssetSource(asset));
      }().catchError((Object e) {
        debugPrint('Couldn’t play $asset: $e');
      }),
    );
  }

  /// Whether you're in a call (or joining one); set by the app state. The call has the iPhone's sound set up for it
  /// then, and [iphoneAudio] leaves that alone.
  bool Function() inCall = () => false;

  /// iPhone: how the app's own sounds go with other apps' sound (one setting for the whole app). Left as it was, a
  /// chime stopped your music (Spotify and the like) and it never came back. [duck] false (pings and messages): they
  /// play over your music, and are silent with the phone on silent, like other apps' notifications. [duck] true
  /// (voice messages): your music goes quieter while it plays and back up after, and it plays on silent too. Does
  /// nothing elsewhere or in a call. Set again each time, as the call (or anything else) may have changed it since.
  Future<void> iphoneAudio({required bool duck}) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS || inCall()) return;
    try {
      await AudioPlayer.global.setAudioContext(
        AudioContext(
          iOS: duck
              ? AudioContextIOS(
                  category: AVAudioSessionCategory.playback,
                  options: const {AVAudioSessionOptions.duckOthers},
                )
              : AudioContextIOS(category: AVAudioSessionCategory.ambient),
        ),
      );
    } catch (e) {
      debugPrint('iPhone sound setting: $e');
    }
  }
}
