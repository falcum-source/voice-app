import 'dart:async';

import 'package:flutter/foundation.dart';

/// Visible periodic widgets with the same interval wake together. The clock
/// has no listeners (and no pending timer) after the last widget leaves.
class _Clock extends ChangeNotifier {
  _Clock(Duration interval) {
    timer = Timer.periodic(interval, (_) => notifyListeners());
  }

  late final Timer timer;

  bool get empty => !hasListeners;
}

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
  bool _disposed = false;
  late bool _shown;
  static final _clocks = <Duration, _Clock>{};
  _Clock? _clock;

  @visibleForTesting
  static int get activeClocks => _clocks.length;

  bool get running => _clock != null;

  set shown(bool value) {
    if (_shown == value) return;
    _shown = value;
    _sync();
  }

  void _detach() {
    final clock = _clock;
    if (clock == null) return;
    _clock = null;
    clock.removeListener(_tick);
    if (clock.empty) {
      clock.timer.cancel();
      _clocks.remove(_interval);
    }
  }

  void _sync() {
    if (_disposed) return;
    if (_shown && _active.value) {
      if (_clock == null) {
        _clock = _clocks.putIfAbsent(_interval, () => _Clock(_interval));
        _clock!.addListener(_tick);
      }
      if (_paused) {
        _paused = false;
        if (refreshOnResume) _tick();
      }
    } else if (_clock != null) {
      _detach();
      _paused = true;
      onPause?.call();
    }
  }

  void dispose() {
    _disposed = true;
    _active.removeListener(_sync);
    _detach();
  }
}
