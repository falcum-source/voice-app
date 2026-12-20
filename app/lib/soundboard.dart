// The soundboard in a server's voice room: anyone there plays one of the server's short sounds, and every app in
// the room plays it once. Plays come with what RoomSoundsController (room_sounds.dart) already
// follows, so this only plays the new ones it hears of.
//
// Each app plays the file itself, at that person's own soundboard volume, on players of its own: the call carries on
// under it. Like the chimes, it takes no audio focus on Android, so a game keeps its sound.
import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';

import 'api.dart';

class Soundboard extends ChangeNotifier {
  Soundboard(this.api) : _newPlayer = AudioPlayer.new;
  @visibleForTesting
  Soundboard.withPlayers(this.api, this._newPlayer);
  final Api api;
  final AudioPlayer Function() _newPlayer;

  /// How loud sounds play for you (0–1), kept on this device.
  double volume = defaultVolume;
  static const defaultVolume = .6;
  void Function(double volume)? onVolumeChanged;

  /// The last sound played in your room ("ana played 🎺 Airhorn"), for a few seconds.
  SoundPlay? showing;

  /// Until when you can't play another sound (the server lets each person play one every few seconds).
  DateTime? waitUntil;
  static const cooldown = Duration(seconds: 3);

  /// Sounds stop after this long, whatever the file (the server refuses longer ones when it can tell their length).
  static const maxLength = Duration(milliseconds: 5500);

  // Three slots let effects overlap. Android must set the audio context
  // before a call. On Windows each slot starts its own native media engine.
  static const _slots = 3;
  bool _onDemand = false;
  final _players = <AudioPlayer>[];
  final _stopAfter = <AudioPlayer, Timer>{};
  int _next = 0;
  final _heard = <String>{}; // plays already played (or skipped) here
  String? _roomId;
  bool _fresh = true; // the room's first answer: most of what it lists was played before you came
  Timer? _hide;

  /// Gets the players ready. Called once at start, before any call (see the note on [_players]).
  Future<void> init() async {
    try {
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows) {
        _onDemand = true;
        return;
      }
      for (var i = 0; i < _slots; i++) {
        // No progress bar for effects. The default updater requests a frame for every position read.
        final player = _newPlayer()..positionUpdater = null;
        player.setReleaseMode(ReleaseMode.stop);
        if (defaultTargetPlatform == TargetPlatform.android && !kIsWeb) {
          await player.setAudioContext(
            AudioContext(
              android: const AudioContextAndroid(
                audioFocus: AndroidAudioFocus.none,
                contentType: AndroidContentType.sonification,
                usageType: AndroidUsageType.media,
              ),
            ),
          );
        }
        _players.add(player);
      }
    } catch (e) {
      debugPrint('Soundboard unavailable: $e');
    }
  }

  void setVolume(double value) {
    volume = value.clamp(0, 1);
    for (final player in _players) {
      unawaited(player.setVolume(volume).catchError((Object _) {}));
    }
    onVolumeChanged?.call(volume);
    notifyListeners();
  }

  /// The room whose sounds play (null: none). A new room starts afresh.
  void follow(String? roomId) {
    if (roomId == _roomId) return;
    _roomId = roomId;
    _fresh = true;
    _heard.clear();
    showing = null;
    notifyListeners();
  }

  /// The room's sounds have come in (from waiting on them, or from an answer): plays the ones that are new.
  /// [deafened]: they're shown but not heard.
  void heard(String roomId, RoomSounds sounds, {bool deafened = false}) {
    if (roomId != _roomId) return;
    final fresh = _fresh;
    _fresh = false;
    for (final play in sounds.soundboard) {
      if (!_heard.add(play.id)) continue;
      // Ones played before you joined, or that took long to arrive, would only be confusing now.
      if (play.age > (fresh ? const Duration(seconds: 1) : const Duration(seconds: 4))) continue;
      if (!deafened) _play(play.url);
      _show(play);
    }
  }

  void _play(String url) {
    if (volume == 0) return;
    if (_onDemand && _players.length < _slots && _stopAfter.length == _players.length) {
      try {
        final next = _newPlayer()..positionUpdater = null;
        unawaited(next.setReleaseMode(ReleaseMode.stop).catchError((Object _) {}));
        _players.add(next);
      } catch (e) {
        debugPrint('Soundboard unavailable: $e');
      }
    }
    if (_players.isEmpty) return;
    final free = _onDemand ? _players.indexWhere((p) => !_stopAfter.containsKey(p)) : -1;
    final index = free < 0 ? _next % _players.length : free;
    _next = index + 1;
    final player = _players[index];
    _stopAfter.remove(player)?.cancel();
    unawaited(
      player.play(UrlSource(url), volume: volume).catchError((Object e) {
        debugPrint('Couldn’t play a sound: $e');
      }),
    );
    _stopAfter[player] = Timer(maxLength, () {
      _stopAfter.remove(player);
      unawaited(player.stop().catchError((Object _) {}));
    });
  }

  void _show(SoundPlay play) {
    showing = play;
    _hide?.cancel();
    _hide = Timer(const Duration(seconds: 4), () {
      showing = null;
      notifyListeners();
    });
    notifyListeners();
  }

  /// Plays [sound] just for you (to hear it before putting it in a room, or in the server's settings).
  void preview(SoundboardSound sound) => _play(api.soundUrl(sound));

  /// Plays [sound] for everyone in the room. The answer carries the play, which [onAnswer] passes on to [heard], so
  /// you hear it at once too. Throws ApiException (e.g. too soon after your last one).
  Future<void> play(String roomId, SoundboardSound sound, void Function(RoomSounds sounds) onAnswer) async {
    waitUntil = DateTime.now().add(cooldown);
    notifyListeners();
    Timer(cooldown, notifyListeners);
    try {
      onAnswer(await api.playSound(roomId, sound.id));
    } catch (_) {
      waitUntil = null;
      notifyListeners();
      rethrow;
    }
  }

  /// Whether you have to wait before playing another sound.
  bool get waiting => waitUntil != null && DateTime.now().isBefore(waitUntil!);

  @override
  void dispose() {
    _hide?.cancel();
    for (final timer in _stopAfter.values) {
      timer.cancel();
    }
    for (final player in _players) {
      unawaited(player.dispose());
    }
    super.dispose();
  }
}
