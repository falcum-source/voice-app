// Push notifications on the iPhone, through Apple. iOS freezes the app a few seconds after you leave it, so the app
// can't tell you about new messages itself then: instead it gives the server this iPhone's push token
// (`POST /api/me/push`), and the server sends DMs, group chat messages, @mentions and replies through Apple, as you
// chose in Settings → Notifications (see the server's push.mjs). Turning "Push notifications" off takes the token back.
// The native side is in ios/Runner/AppDelegate.swift (channel `destinova/push`).
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'api.dart';

class Push {
  Push(this.api) {
    if (!available) return;
    _channel.setMethodCallHandler(_fromIos);
  }

  final Api api;
  static const _channel = MethodChannel('destinova/push');

  /// Only the iPhone app (Android and the PC app still show their own notifications).
  static bool get available => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  /// A push was tapped: opens its chat ('dm:…' or 'group:…').
  void Function(String target)? onOpen;

  /// The server has this iPhone's token and sends pushes (so the app doesn't show its own notifications as well).
  bool get active => _active;
  bool _active = false;
  String? _token;
  bool _wanted = false;
  String? _sentFor; // the sign-in the token was last given with
  Future<void> _changes = Future.value();
  int _launch = 0;

  /// Signed in (or notifications turned on): asks iOS for the token (and to allow notifications, the first time),
  /// then gives it to the server. [on] false takes it back.
  Future<void> set(bool on) async {
    if (!available) return;
    _wanted = on;
    if (!on) {
      _active = false;
      final token = _token;
      final session = api.token;
      _sentFor = null;
      if (token != null && session != null) {
        // A save already in flight must finish before the removal reaches the server.
        await (_changes = _changes.then((_) async {
          if (api.token != session) return;
          try {
            await api.removePushToken(token);
          } catch (e) {
            debugPrint('Push token not removed: $e');
          }
        }));
      }
      return;
    }
    if (_token != null) {
      await _send();
      return;
    }
    try {
      await _channel.invokeMethod<void>('register');
    } catch (e) {
      debugPrint('Push: $e');
    }
  }

  /// Signed out: the server stops sending to the old sign-in by itself.
  void signedOut() {
    _launch++;
    _wanted = false;
    _active = false;
    _ready = false;
    _sentFor = null;
    _pending = null;
    _read.clear();
    if (available) unawaited(_channel.invokeMethod<void>('signedOut').catchError((Object _) {}));
  }

  Future<void> _send() async {
    final token = _token;
    final session = api.token;
    if (!_wanted || token == null || session == null || _sentFor == session) return;
    await (_changes = _changes.then((_) async {
      if (!_wanted || session != api.token || token != _token || _sentFor == session) return;
      try {
        final active = await api.savePushToken(token, sandbox: kDebugMode);
        if (!_wanted || session != api.token || token != _token) return;
        _active = active;
        _sentFor = session;
      } catch (e) {
        debugPrint('Push token not saved: $e');
      }
    }));
  }

  // Taps wait until your chats have loaded (a push tapped while the app was closed), see [ready].
  bool _ready = false;
  String? _pending;
  void _open(String target) {
    if (api.token == null) return;
    if (_ready) {
      onOpen?.call(target);
    } else {
      _pending = target;
    }
  }

  /// Your servers and chats have loaded: a push tapped before now (or while the app was closed) opens its chat.
  Future<void> ready() async {
    final session = api.token;
    if (!available || session == null || _ready) return;
    final launch = ++_launch;
    String? initial;
    try {
      initial = await _channel.invokeMethod<String>('takeOpened');
    } catch (_) {}
    if (launch != _launch || session != api.token) return;
    _ready = true;
    // A live tap may have arrived while iOS was handing over the launch notification.
    final target = _pending ?? initial;
    _pending = null;
    if (target != null && target.isNotEmpty) onOpen?.call(target);
  }

  // Chats read since the last time their pushes were taken away (sent to iOS together, once per moment).
  final _read = <String>{};
  bool _clearing = false;

  /// A chat was read ('dm:…' for a DM or group chat; 'mention:…' for a server's mentions and replies): its pushes go
  /// from Notification Centre and the lock screen (iOS keeps them there after you've read them in the app).
  void read(String about) {
    if (!available) return;
    final target = about.startsWith('mention:') ? 'group:${about.substring(8)}' : about;
    if (!target.startsWith('dm:') && !target.startsWith('group:')) return;
    _read.add(target);
    if (_clearing) return;
    _clearing = true;
    scheduleMicrotask(() {
      _clearing = false;
      final targets = _read.toList();
      _read.clear();
      unawaited(_channel.invokeMethod<void>('clear', targets).catchError((Object _) {}));
    });
  }

  Future<Object?> _fromIos(MethodCall call) async {
    switch (call.method) {
      case 'token':
        final token = call.arguments as String?;
        if (token != null && token != _token) _sentFor = null;
        _token = token;
        await _send();
      case 'error':
        debugPrint('Push registration failed: ${call.arguments}');
      case 'opened':
        final target = call.arguments as String?;
        if (target != null && target.isNotEmpty) _open(target);
        return true;
    }
    return null;
  }
}
