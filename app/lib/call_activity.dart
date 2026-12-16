// iPhone: while you're in voice, a Live Activity on the lock screen and in the Dynamic Island shows the room, who's
// in it, how long you've been in and whether you're muted, with Mute and Leave buttons (iOS 17; iOS 16.1 shows it
// without buttons). Drawn by the widget extension (ios/CallActivity), started and updated by the app
// (CallActivity.swift) from what this sends. It follows the app's look: the accent colour, and frosted glass when
// that's on; a one-to-one call shows the other person's picture.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'audio_mode.dart';
import 'avatars.dart';
import 'ui/theme.dart';
import 'voice.dart';

class CallActivity {
  CallActivity._(this.voice, this.place);

  static const _channel = MethodChannel('destinova/call_activity');

  final VoiceController voice;

  /// Where you're talking: the room's name and its server's (empty for a DM call), and in a one-to-one call the
  /// other person's username, whose picture it shows.
  final ({String room, String server, String? picture}) Function() place;

  String? _pictureOf; // whose picture [_picture] is (or is being fetched)
  Uint8List? _picture;

  String? _sent; // what was sent last, so the same state isn't sent again
  DateTime? _connectingSince;
  Timer? _soon;

  /// Follows [voice] on iPhone (nothing elsewhere).
  static void follow(VoiceController voice, ({String room, String server, String? picture}) Function() place) {
    if (!isIOS) return;
    final activity = CallActivity._(voice, place);
    voice.addListener(activity._changed);
    Appearance.instance.addListener(activity._changed); // a new accent colour or frosted glass
    // The Mute, Deafen and Leave buttons on the lock screen (CallActivity.swift's intents) come here.
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'toggleMic':
          if (voice.connected) await voice.toggleMic();
        case 'toggleDeafen':
          if (voice.connected) await voice.toggleDeafen();
        case 'leave':
          if (voice.connected || voice.connecting) await voice.leave();
      }
    });
    activity._changed();
  }

  // Voice notifies often (someone speaking, stream health): the state is gathered a moment later, at most every
  // half second, and only sent when what the activity shows has changed (iOS limits how often it redraws anyway).
  void _changed() {
    if ((!voice.connected && !voice.connecting) || voice.roomId == null) {
      // End before iOS suspends the app. A pending throttled update must not revive the call.
      _soon?.cancel();
      _soon = null;
      _connectingSince = null;
      _pictureOf = null;
      _picture = null;
      if (_sent != null) {
        _sent = null;
        unawaited(_channel.invokeMethod<void>('end').catchError((Object e) => debugPrint('Call activity: $e')));
      }
      return;
    }
    _connectingSince ??= DateTime.now();
    if (_soon?.isActive ?? false) return;
    _soon = Timer(const Duration(milliseconds: 500), _send);
  }

  void _send() {
    final members = voice.members;
    final where = place();
    _fetchPicture(where.picture);
    final look = Appearance.instance;
    final state = <String, Object?>{
      'callId': voice.roomId,
      'room': where.room,
      'server': where.server,
      'dm': voice.dmCall,
      // Seconds since 1970, for the timer the activity counts up itself.
      'since': (voice.since ?? _connectingSince!).millisecondsSinceEpoch / 1000,
      'count': members.isEmpty ? 1 : members.length, // you, while connecting
      // The first few others in the call, by name (you're left out: you know you're there).
      'names': [for (final m in members.where((m) => !m.isYou).take(4)) m.name],
      'micOn': voice.micLive,
      'deafened': voice.deafened,
      'serverMuted': voice.serverMuted,
      'status': voice.connecting
          ? 'connecting'
          : voice.reconnecting
          ? 'reconnecting'
          : 'connected',
      'accent': look.accentColor.toARGB32(),
      'frosted': look.glassy,
      'picture': where.picture == null || where.picture != _pictureOf ? null : _picture,
    };
    // `since` to the second: the activity's own timer counts on from it.
    final key =
        '${state.entries.where((e) => e.key != 'since' && e.key != 'picture').map((e) => '${e.key}=${e.value}').join('|')}'
        '|${(state['since']! as double).round()}|${identityHashCode(state['picture'])}';
    if (key == _sent) return;
    _sent = key;
    unawaited(_channel.invokeMethod<void>('update', state).catchError((Object e) => debugPrint('Call activity: $e')));
  }

  /// Fetches [username]'s picture (a still one) once, and sends the activity again when it's here.
  void _fetchPicture(String? username) {
    if (username == _pictureOf) return;
    _pictureOf = username;
    _picture = null;
    if (username == null) return;
    unawaited(
      Avatars.instance.still(username).then((bytes) {
        if (_pictureOf != username || bytes == null) return;
        _picture = bytes;
        _changed();
      }).catchError((Object _) {}),
    );
  }
}
