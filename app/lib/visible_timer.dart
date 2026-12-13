import 'dart:async';

import 'package:flutter/foundation.dart';

/// Periodic UI work has no pending timer while the app or the view is hidden.
class VisibleTimer {
  VisibleTimer(
    this._active,
    this._interval,
    this._tick, {
    bool initialVisibility = true,
    this.onPause,
    this.refreshOnResume = false,
  }) {
    _shown = initialVisibility;
    _active.addListener(_sync);
    _sync();
  }

  final ValueListenable<bool> _active;
  final Duration _interval;
  final VoidCallback _tick;
  final VoidCallback? onPause;
  final bool refreshOnResume;
  bool _paused = false;
  late bool _shown;
  Timer? _timer;

  bool get running => _timer != null;

  set shown(bool value) {
    if (_shown == value) return;
    _shown = value;
    _sync();
  }

  void _sync() {
    if (_shown && _active.value) {
      _timer ??= Timer.periodic(_interval, (_) => _tick());
      if (_paused) {
        _paused = false;
        if (refreshOnResume) _tick();
      }
    } else if (_timer != null) {
      _timer!.cancel();
      _timer = null;
      _paused = true;
      onPause?.call();
    }
  }

  void dispose() {
    _active.removeListener(_sync);
    _timer?.cancel();
    _timer = null;
  }
}
