// Tells the iPhone's screen extension whether anybody sees the screen you share in a call (through AppDelegate.swift
// to ios/Broadcast/SampleHandler.swift). It makes a JPEG of every picture, which the app decodes again for the call.
// While nobody watches all of that is thrown away, so the extension makes no pictures then.
// ignore_for_file: implementation_imports, invalid_use_of_internal_member
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:livekit_client/livekit_client.dart' show EventsListener, LocalVideoTrack, Room, SignalEvent;
import 'package:livekit_client/src/internal/events.dart';

import 'audio_mode.dart' show isIOS;

class ScreenViewers {
  static const _channel = MethodChannel('destinova/stream');

  // Runs after somebody was last seen: too early to say that nobody watches.
  Timer? _justSeen;
  Timer? _again;

  /// Somebody sees your screen, or may from now on: every picture again at once. [asked] when the voice server has just
  /// asked for it: said once more a moment later, as the first picture can be there before the encoder is on, and a
  /// still screen gives no other.
  void somebody({bool asked = false}) {
    if (!isIOS) return;
    _justSeen?.cancel();
    _justSeen = Timer(const Duration(seconds: 15), () {});
    _say(true);
    if (!asked) return;
    _again?.cancel();
    _again = Timer(const Duration(milliseconds: 250), () => _say(true));
  }

  /// Nobody is sent your screen right now. Checked and said every five seconds: the extension only believes it for
  /// twelve, so it's back at every picture by itself when it hears nothing more.
  void nobody() {
    if (isIOS && _justSeen?.isActive == false) _say(false);
  }

  /// The share ended, or another one began.
  void forget() {
    _justSeen?.cancel();
    _justSeen = null;
    _again?.cancel();
    _again = null;
  }

  /// Whether the voice server asks for [track] in any codec. A viewer who can't play the one it's shared in gets
  /// another, made of the same pictures, while the first one is off.
  static bool wanted(LocalVideoTrack track) => track.subscribedCodecs.any((c) => c.qualities.any((q) => q.enabled));

  /// Hears from [room]'s server that somebody starts watching the track you share ([mine], by its id). That comes from
  /// the server, whatever app they watch with. To be disposed with the room.
  EventsListener<SignalEvent>? follow(Room room, bool Function(String trackSid) mine) {
    if (!isIOS) return null;
    return room.engine.signalClient.createListener()
      ..on<SignalSubscribedQualityUpdatedEvent>((e) {
        final on = e.subscribedQualities.any((q) => q.enabled) ||
            e.subscribedCodecs.any((c) => c.qualities.any((q) => q.enabled));
        if (on && mine(e.trackSid)) somebody(asked: true);
      });
  }

  void _say(bool watched) {
    unawaited(
      _channel
          .invokeMethod<void>('screenWatched', watched)
          .catchError((Object e) => debugPrint('Screen viewers: $e')),
    );
  }
}
