// Following the soundboard of the server voice room you're in: waits on the room (server/room-sounds.mjs) and plays
// each sound someone plays there (see soundboard.dart).
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'api.dart';
import 'soundboard.dart';

class RoomSoundsController extends ChangeNotifier {
  RoomSoundsController(this.api);
  final Api api;

  /// The room's soundboard (see soundboard.dart).
  late final soundboard = Soundboard(api);

  /// The room being followed (the server voice room you're in), if any.
  String? get roomId => _roomId;
  String? _roomId;

  String _mark = '';
  bool _deafened = false;
  int _following = 0; // changes each time follow() picks another room, so an older wait knows to stop
  http.Client? _client;

  /// Gets the players ready. Called once at start, before any call (see Sounds.init).
  Future<void> init() => soundboard.init();

  /// Follows this voice room's soundboard (null: none, e.g. you left voice or are in a DM call).
  void follow(String? roomId) {
    if (roomId == _roomId) return;
    _roomId = roomId;
    soundboard.follow(roomId);
    final mine = ++_following;
    _client?.close();
    _client = null;
    _mark = '';
    notifyListeners();
    if (roomId != null) unawaited(_listen(roomId, mine));
  }

  /// Deafened: sounds played in the room aren't played for you.
  set deafened(bool value) => _deafened = value;

  // Waits on the room and plays each sound played there.
  Future<void> _listen(String roomId, int mine) async {
    var failures = 0;
    while (_following == mine) {
      final client = _client = api.newClient();
      try {
        final next = await api.roomSounds(roomId, mark: _mark, client: client);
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

  void _got(RoomSounds next) {
    final room = _roomId;
    if (room != null) soundboard.heard(room, next, deafened: _deafened);
    _mark = next.mark;
  }

  /// Plays a soundboard sound for everyone in the room (you hear it too, from the answer).
  Future<void> playSound(SoundboardSound sound) async {
    final room = _roomId;
    if (room == null) return;
    await soundboard.play(room, sound, (next) {
      if (_roomId == room) _got(next);
    });
  }

  @override
  void dispose() {
    follow(null);
    soundboard.dispose();
    super.dispose();
  }
}
