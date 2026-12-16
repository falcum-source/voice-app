// Android shows a foreground-service notification during voice. With game audio mode off
// it also treats the room as a phone call, so headsets and the system call controls work.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

class AndroidVoiceSession {
  AndroidVoiceSession({required this.onEnd, this.foreground = _foreground}) {
    _channel.setMethodCallHandler(_event);
  }

  static const _channel = MethodChannel('destinova/voice');
  final Future<void> Function() onEnd;
  final Future<void> Function({required bool on, required String? name, required bool microphone}) foreground;

  int _revision = 0;
  int? _call;
  bool _active = false;
  bool _requested = false;
  bool _running = false;
  String? _room;
  bool _microphone = false;
  Future<void> _changes = Future.value();

  bool get phoneCall => _active && _call == _revision;

  Future<void> _event(MethodCall call) async {
    if (!phoneCall || call.arguments != _call) return;
    if (call.method == 'callEnded' || call.method == 'callFailed') {
      _call = null;
      // Android declining to manage a call leaves the room connected with its notification.
      if (call.method == 'callEnded') await onEnd();
    }
  }

  // Starting and stopping the service both check its current state asynchronously. Two
  // concurrent checks can leave it running after hang-up or stop it in the new room.
  Future<void> _enqueue(Future<void> Function() change) {
    return _changes = _changes.then((_) => change()).catchError((Object error) {
      debugPrint('Background voice: $error');
    });
  }

  void _backButton(bool inVoice) {
    unawaited(
      _channel.invokeMethod<void>('inVoice', inVoice).catchError((Object error) {
        debugPrint('Back button: $error');
      }),
    );
  }

  Future<void> start({required String? name, required bool gameAudio, required bool microphone}) {
    if (_active) unawaited(stop());
    final revision = ++_revision;
    _active = true;
    _backButton(true);
    return _enqueue(() async {
      if (revision != _revision) return;
      if (!gameAudio) {
        _call = revision;
        try {
          final ok = await _channel.invokeMethod<bool>('startCall', {'name': name, 'request': revision});
          if (ok != true) _call = null;
        } catch (e) {
          debugPrint('Voice call: $e');
          _call = null;
        }
      }
      if (revision != _revision) return;
      _room = name;
      _microphone = microphone;
      await _startService();
    });
  }

  Future<void> _startService() async {
    // A timeout may leave a partially started service that still needs stopping on hang-up.
    _requested = true;
    await foreground(on: true, name: _room, microphone: _microphone);
    _running = true;
  }

  /// Android can deny a service start when the app has just gone into the background.
  /// Retry on return without placing another phone call or disturbing a healthy service.
  Future<void> resume() {
    final revision = _revision;
    if (!_active || !_requested || _running) return Future.value();
    return _enqueue(() async {
      if (revision == _revision && !_running) await _startService();
    });
  }

  /// A listener who grants microphone access while already in the room can now talk
  /// in the background. The service types can only change by restarting the service.
  Future<void> enableMicrophone() {
    final revision = _revision;
    return _enqueue(() async {
      if (revision != _revision || !_active || !_requested || (_running && _microphone)) return;
      if (_running) {
        await foreground(on: false, name: _room, microphone: false);
        _running = false;
        if (revision != _revision) return;
      }
      _microphone = true;
      await _startService();
    });
  }

  Future<void> stop() {
    if (!_active) return _changes;
    _active = false;
    _revision++;
    _backButton(false);
    return _enqueue(() async {
      if (_call != null) {
        _call = null;
        try {
          await _channel.invokeMethod<void>('endCall');
        } catch (e) {
          debugPrint('Ending voice call: $e');
        }
      }
      if (!_requested) return;
      _requested = false;
      _running = false;
      final room = _room;
      _room = null;
      await foreground(on: false, name: room, microphone: _microphone);
    });
  }

  static Future<void> _foreground({required bool on, required String? name, required bool microphone}) async {
    // Alerts requests notification access once. Android can run a foreground service
    // when that permission was declined, so joining a call should never ask again.
    if (!on) {
      final result = await FlutterForegroundTask.stopService();
      if (result is ServiceRequestFailure && result.error is! ServiceNotStartedException) throw result.error;
      return;
    }
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'voice',
        channelName: 'Voice chat',
        channelDescription: 'Shown while you are in a voice room.',
        onlyAlertOnce: true,
      ),
      iosNotificationOptions: const IOSNotificationOptions(showNotification: false),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.nothing(),
        allowWakeLock: true,
        allowWifiLock: true,
      ),
    );
    // A previous process may have left its service running. Starting a second one
    // would silently keep the old room's title and microphone permissions.
    if (await FlutterForegroundTask.isRunningService) {
      final stopped = await FlutterForegroundTask.stopService();
      if (stopped is ServiceRequestFailure && stopped.error is! ServiceNotStartedException) throw stopped.error;
    }
    final result = await FlutterForegroundTask.startService(
      serviceTypes: [if (microphone) ForegroundServiceTypes.microphone, ForegroundServiceTypes.mediaPlayback],
      notificationTitle: 'In voice${name == null ? '' : ': $name'}',
      notificationText: 'Tap to open',
      notificationIcon: const NotificationIcon(metaDataName: 'destinova.notificationIcon'),
    );
    if (result is ServiceRequestFailure) throw result.error;
  }
}
