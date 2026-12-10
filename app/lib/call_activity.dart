// iPhone: while you're in voice, a Live Activity on the lock screen and in the Dynamic Island shows the room, who's
// in it, how long you've been in and whether you're muted, with Mute and Leave buttons (iOS 17; iOS 16.1 shows it
// without buttons). Drawn by the widget extension (ios/CallActivity), started and updated by the app
// (CallActivity.swift) from what this sends.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'audio_mode.dart';
import 'voice.dart';

class CallActivity {
  CallActivity._(this.voice, this.place);

  static const _channel = MethodChannel('destinova/call_activity');

  final VoiceController voice;

  /// Where you're talking: the room's name and its server's (empty for a DM call).
  final ({String room, String server}) Function() place;

  String? _sent; // what was sent last, so the same state isn't sent again
  Timer? _soon;

  /// Follows [voice] on iPhone (nothing elsewhere).
  static void follow(VoiceController voice, ({String room, String server}) Function() place) {
    if (!isIOS) return;
    final activity = CallActivity._(voice, place);
    voice.addListener(activity._changed);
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
    if (_soon?.isActive ?? false) return;
    _soon = Timer(const Duration(milliseconds: 500), _send);
  }

  void _send() {
    final inCall = voice.connected || voice.connecting;
    if (!inCall || voice.roomId == null) {
      if (_sent != null) {
        _sent = null;
        unawaited(_channel.invokeMethod<void>('end').catchError((Object e) => debugPrint('Call activity: $e')));
      }
      return;
    }
    final members = voice.members;
    final where = place();
    final state = <String, Object?>{
      'callId': voice.roomId,
      'room': where.room,
      'server': where.server,
      'dm': voice.dmCall,
      // Seconds since 1970, for the timer the activity counts up itself.
      'since': (voice.since ?? DateTime.now()).millisecondsSinceEpoch / 1000,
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
    };
    // `since` to the second: the activity's own timer counts on from it.
    final key =
        '${state.entries.where((e) => e.key != 'since').map((e) => '${e.key}=${e.value}').join('|')}'
        '|${(state['since']! as double).round()}';
    if (key == _sent) return;
    _sent = key;
    unawaited(_channel.invokeMethod<void>('update', state).catchError((Object e) => debugPrint('Call activity: $e')));
  }
}
