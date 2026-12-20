import 'dart:async';

import 'package:flutter/foundation.dart';

import 'airplay_io.dart';
import 'voice.dart' show VoiceController;

/// Your Phone owns the receiver while open. A local screen share can take
/// over until the page is reopened, the share ends or UxPlay exits.
class AirPlayReceiver extends ChangeNotifier {
  static final instance = AirPlayReceiver();

  AirPlaySession? _session;
  VoiceController? _sharing;
  bool limitFps = false;
  int height = 0;
  bool get active => _session != null;
  Object? _starting;
  bool _stopping = false;
  String? get busy => _stopping
      ? 'Stopping…'
      : _starting != null
      ? 'Starting AirPlay…'
      : null;
  String? error;

  void attach(VoidCallback refresh) {
    _unwatch();
    addListener(refresh);
  }

  void detach(VoidCallback refresh, VoiceController? voice) {
    removeListener(refresh);
    if (hasListeners || (!active && _starting == null)) return;
    if (voice != null && voice.sharingScreen) {
      _sharing = voice;
      voice.addListener(_checkShare);
    } else {
      unawaited(stop());
    }
  }

  void _unwatch() {
    _sharing?.removeListener(_checkShare);
    _sharing = null;
  }

  void _checkShare() {
    if (_sharing?.sharingScreen == false) unawaited(stop());
  }

  Future<void> start(Future<AirPlaySession> Function() launch) async {
    if (busy != null || active) return;
    error = null;
    final attempt = _starting = Object();
    notifyListeners();
    try {
      final current = await launch();
      if (_starting != attempt) {
        current.ready.ignore();
        await current.stop();
        return;
      }
      _session = current;
      await current.ready;
      unawaited(
        current.process.exitCode.then((_) {
          if (_session != current) return;
          _session = null;
          _unwatch();
          error = 'Receiver closed. Start AirPlay again to reconnect.';
          notifyListeners();
        }),
      );
    } catch (_) {
      if (_starting != attempt) return;
      await stop();
      error = 'Could not start AirPlay. Check disk space and private network access, then try again.';
    } finally {
      if (_starting == attempt) _starting = null;
      notifyListeners();
    }
  }

  Future<void> stop() async {
    _unwatch();
    _starting = null;
    final current = _session;
    if (current == null) return;
    _session = null;
    _stopping = true;
    notifyListeners();
    try {
      await current.stop();
    } catch (_) {
      error = 'Could not stop AirPlay. Close the receiver window.';
    } finally {
      _stopping = false;
      notifyListeners();
    }
  }
}
