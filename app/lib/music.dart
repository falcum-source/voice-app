// Music in a server's voice room: a queue everyone in the room shares. Anyone there adds a song (an audio file from
// their device), and every app in the room plays it at the same moment; pause, skip and remove work for everyone.
// The server keeps the queue and where the song is up to (server/music.mjs); this plays it here and keeps in step.
//
// Each app plays the file itself (it isn't sent through anyone's microphone), so it sounds as good as the file, and
// each person has their own music volume. Like the chimes, it takes no audio focus on Android, so a game keeps its sound.
import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'api.dart';
import 'soundboard.dart';

class MusicController extends ChangeNotifier {
  MusicController(this.api);
  final Api api;

  /// The room's soundboard: its plays come with the room's music (see soundboard.dart).
  late final soundboard = Soundboard(api);

  /// The room being followed (the server voice room you're in), if any.
  String? get roomId => _roomId;
  String? _roomId;

  /// The room's music as last heard from the server; null until then.
  RoomMusic? music;

  /// True while a song is being sent to the server.
  bool adding = false;

  /// The last thing that went wrong (adding a song, or playing one), for the music bar.
  String? error;

  /// How loud music plays for you (0–1), kept on this device.
  double volume = defaultVolume;
  static const defaultVolume = .5;
  void Function(double volume)? onVolumeChanged;

  AudioPlayer? _player;
  String? _loadedId; // the song the player has loaded
  bool _deafened = false;
  int _following = 0; // changes each time follow() picks another room, so an older wait knows to stop
  http.Client? _client;
  Timer? _checker;
  StreamSubscription<void>? _completed;
  Future<void> _syncing = Future.value();

  /// Gets the player ready. Called once at start, before any call: on Android, setting how it plays resets the
  /// phone's audio mode, which mid-call would break the call's sound (see Sounds.init).
  Future<void> init() async {
    await soundboard.init();
    try {
      final player = AudioPlayer()..setReleaseMode(ReleaseMode.stop);
      if (defaultTargetPlatform == TargetPlatform.android && !kIsWeb) {
        await player.setAudioContext(
          AudioContext(
            android: const AudioContextAndroid(
              audioFocus: AndroidAudioFocus.none,
              contentType: AndroidContentType.music,
              usageType: AndroidUsageType.media,
            ),
          ),
        );
      }
      await player.setVolume(volume);
      _completed = player.onPlayerComplete.listen((_) => _ended());
      _player = player;
    } catch (e) {
      debugPrint('Music unavailable: $e');
    }
  }

  /// Follows the music of this voice room (null: none, e.g. you left voice or are in a DM call).
  void follow(String? roomId) {
    if (roomId == _roomId) return;
    _roomId = roomId;
    soundboard.follow(roomId);
    final mine = ++_following;
    _client?.close();
    _client = null;
    _checker?.cancel();
    _checker = null;
    music = null;
    error = null;
    _queueSync();
    notifyListeners();
    if (roomId == null) return;
    unawaited(_listen(roomId, mine));
    // Every few seconds the player's place is checked against the room's, in case it drifted (a slow connection,
    // a pause while loading).
    _checker = Timer.periodic(const Duration(seconds: 5), (_) => _queueSync());
  }

  /// Deafened: the music goes quiet for you too (it carries on for the others).
  set deafened(bool value) {
    if (value == _deafened) return;
    _deafened = value;
    _queueSync();
  }

  void setVolume(double value) {
    volume = value.clamp(0, 1);
    unawaited(_player?.setVolume(volume).catchError((Object _) {}));
    onVolumeChanged?.call(volume);
    notifyListeners();
  }

  // Waits on the room's music and plays along with each change.
  Future<void> _listen(String roomId, int mine) async {
    var failures = 0;
    while (_following == mine) {
      final client = _client = http.Client();
      try {
        final next = await api.music(roomId, mark: music?.mark ?? '', client: client);
        if (_following != mine) return;
        failures = 0;
        _got(next);
      } catch (e) {
        if (_following != mine) return;
        failures++;
        await Future<void>.delayed(Duration(seconds: failures < 3 ? 2 : 8));
      } finally {
        client.close();
      }
    }
  }

  void _got(RoomMusic next) {
    final room = _roomId;
    if (room != null) soundboard.heard(room, next, deafened: _deafened);
    music = next;
    notifyListeners();
    _queueSync();
  }

  // One change to the player at a time, in order.
  void _queueSync() {
    _syncing = _syncing.then((_) => _sync()).catchError((Object e) {
      debugPrint('Music: $e');
    });
  }

  Future<void> _sync() async {
    final player = _player;
    if (player == null) return;
    final now = music;
    final song = now?.current;
    if (song == null || _roomId == null) {
      if (_loadedId != null) {
        _loadedId = null;
        await player.stop();
        await player.release();
      }
      return;
    }
    if (_loadedId != song.id) {
      _loadedId = song.id;
      await player.stop();
      try {
        await player.setSource(UrlSource(song.url));
      } catch (e) {
        _loadedId = null;
        error = 'Couldn’t play “${song.title}”.';
        notifyListeners();
        return;
      }
      if (error != null) {
        error = null;
        notifyListeners();
      }
      // The first app to know how long it is tells the server, which then starts the next song on time.
      if (song.length == null) {
        final length = await player.getDuration();
        final room = _roomId;
        if (length != null && length > Duration.zero && room != null) {
          unawaited(api.songLoaded(room, song.id, length).catchError((Object _) {}));
        }
      }
    }
    if (music?.current?.id != song.id) return; // it changed while loading: the next sync plays the new one
    final current = music!;
    var target = current.positionNow;
    final length = song.length ?? await player.getDuration();
    if (length != null && length > Duration.zero && target >= length) {
      // Past its end here: the server moves on any moment now.
      if (player.state == PlayerState.playing) await player.pause();
      return;
    }
    if (current.paused || _deafened) {
      if (player.state == PlayerState.playing) await player.pause();
      if (current.paused) await _seekIfOff(player, target);
      return;
    }
    target = current.positionNow;
    await _seekIfOff(player, target);
    if (player.state != PlayerState.playing) {
      await player.resume();
      // Starting takes a moment, more so the first time: catch up with where the room is by now.
      await _seekIfOff(player, music?.current?.id == song.id ? music!.positionNow : target, tolerance: 800);
    }
  }

  Future<void> _seekIfOff(AudioPlayer player, Duration target, {int tolerance = 1500}) async {
    final at = await player.getCurrentPosition();
    if (at == null || (at - target).inMilliseconds.abs() > tolerance) await player.seek(target);
  }

  // The song finished here: the server moves on (unless that's too early by its clock).
  void _ended() {
    final room = _roomId;
    final song = music?.current;
    if (room == null || song == null || song.id != _loadedId) return;
    unawaited(api.songEnded(room, song.id).catchError((Object _) {}));
  }

  /// Adds a song (an audio file's [bytes], named [name]) to the room's queue.
  Future<void> add(String name, Uint8List bytes) async {
    final room = _roomId;
    if (room == null) return;
    adding = true;
    error = null;
    notifyListeners();
    try {
      final next = await api.addSong(room, name, bytes);
      if (_roomId == room) _got(next);
    } on ApiException catch (e) {
      error = e.message;
    } finally {
      adding = false;
      notifyListeners();
    }
  }

  /// Plays a soundboard sound for everyone in the room (you hear it too, from the answer).
  Future<void> playSound(SoundboardSound sound) async {
    final room = _roomId;
    if (room == null) return;
    await soundboard.play(room, sound, (next) {
      if (_roomId == room) _got(next);
    });
  }

  Future<void> pause() => _control('pause');
  Future<void> resume() => _control('resume');
  Future<void> skip() => _control('skip', songId: music?.current?.id);
  Future<void> remove(Song song) => _control('remove', songId: song.id);
  Future<void> seek(Duration position) => _control('seek', position: position);

  Future<void> _control(String action, {String? songId, Duration? position}) async {
    final room = _roomId;
    if (room == null) return;
    try {
      final next = await api.musicControl(room, action, songId: songId, position: position);
      if (_roomId == room) _got(next);
    } on ApiException catch (e) {
      error = e.message;
      notifyListeners();
    }
  }

  /// Where the song playing is up to, for the music bar.
  Duration get position => music?.positionNow ?? Duration.zero;

  @override
  void dispose() {
    follow(null);
    soundboard.dispose();
    unawaited(_completed?.cancel());
    unawaited(_player?.dispose());
    super.dispose();
  }
}
