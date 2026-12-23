// iOS uses APNs. Configured Android builds use Firebase data messages.
// Keep local delivery until the server confirms remote registration.
import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'api.dart';

class Push {
  Push(this.api, {DateTime Function()? now}) : _now = now ?? DateTime.now {
    if (!available) return;
    _channel.setMethodCallHandler(_fromNative);
    if (_android) _launchTap = _takeOpened();
  }

  final Api api;
  final DateTime Function() _now;
  DateTime? _lastIosSave;
  static const _channel = MethodChannel('destinova/push');

  static bool get _android => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  static bool get available => _android || (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS);
  Future<String?>? _launchTap;
  bool _tapped = false;
  Future<bool> openedFromNotification() async => await _launchTap != null || _tapped;

  Future<String?> _takeOpened() async {
    try {
      return await _channel.invokeMethod<String>('takeOpened');
    } catch (_) {
      return null;
    }
  }

  /// A push was tapped: opens its chat ('dm:…' or 'group:…').
  void Function(String target)? onOpen;

  /// A push was tapped before [ready]: what its chat needs can be asked for already.
  void Function(String target)? onWaiting;

  /// The push whose chat still has to open once the app is ready: the one that opened the app, or one tapped since.
  Future<String?> launchTarget() async {
    if (!available || _ready) return null;
    final launch = _launch;
    final tap = await (_launchTap ??= _takeOpened());
    if (launch != _launch) return null; // opened meanwhile, or signed out
    if (tap != null && tap.isNotEmpty) _pending ??= tap;
    return _pending;
  }

  /// The server has this device's token and sends pushes (so the app doesn't show its own notifications as well).
  bool get active => _active;
  bool _active = false;
  String? _token;
  bool _wanted = false;
  String? _sentFor; // the sign-in the token was last given with
  Future<void> _changes = Future.value();
  int _launch = 0;

  /// Signed in (or notifications turned on): asks the platform for the token (and to allow notifications, the first time),
  /// then gives it to the server. [on] false takes it back.
  Future<void> set(bool on) async {
    if (!available) return;
    _wanted = on;
    if (!on) {
      _active = false;
      if (_android) unawaited(_channel.invokeMethod<void>('signedOut').catchError((Object _) {}));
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
    // On resume, refresh Apple's token and renew the server registration.
    // Avoid repeated saves on rapid app switches (30 requests per 10 minutes).
    if (!_android && _sentFor != null) {
      final last = _lastIosSave;
      if (_sentFor == api.token && last != null && _now().difference(last).abs() < const Duration(minutes: 1)) {
        return;
      }
      _sentFor = null;
    }
    if (_android && _token != null) {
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
    _launchTap = null;
    _tapped = false;
    _token = null;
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
        final binding = sha256.convert(utf8.encode('android-push:$session')).toString();
        final active = _android
            ? await api.saveAndroidPushToken(token, binding)
            : await api.savePushToken(token, sandbox: kDebugMode);
        if (!_wanted || session != api.token || token != _token) return;
        if (_android) {
          await _channel.invokeMethod<void>('binding', active ? binding : null);
          if (!_wanted || session != api.token || token != _token) return;
        }
        _active = active;
        _sentFor = session;
        if (!_android) _lastIosSave = _now();
      } catch (e) {
        if (!_android && session == api.token && token == _token) _active = false;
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
      onWaiting?.call(target);
    }
  }

  /// Your servers and chats have loaded: a push tapped before now (or while the app was closed) opens its chat.
  Future<void> ready() async {
    final session = api.token;
    if (!available || session == null || _ready) return;
    final launch = ++_launch;
    String? initial;
    // One known already opens right away.
    if (_pending == null) {
      final asked = _launchTap;
      initial = await (asked ?? _takeOpened());
      // iOS may not have known yet when it was first asked.
      if (initial == null && _pending == null && asked != null && !_android) initial = await _takeOpened();
      if (launch != _launch || session != api.token) return;
    }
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
    if (!available || (_android && !_active)) return;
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

  Future<Object?> _fromNative(MethodCall call) async {
    switch (call.method) {
      case 'token':
        if (!_wanted || api.token == null) return null;
        final token = call.arguments as String?;
        if (token != _token) {
          _sentFor = null;
          _active = false;
        }
        _token = token;
        await _send();
      case 'error':
        if (!_android) _active = false;
        debugPrint('Push registration failed: ${call.arguments}');
      case 'opened':
        _tapped = true;
        final target = call.arguments as String?;
        if (target != null && target.isNotEmpty) _open(target);
        return true;
    }
    return null;
  }
}
