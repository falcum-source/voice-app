// "Updating Destinova…": the server says just before it stops for an update (the live updater signals it, see the
// server's app.mjs serverUpdating and vps/rolling-live.mjs), and the app says so until it reaches the server again.
// Only after that notice: an ordinary network drop shows nothing new.
import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

class ServerUpdateNotice extends ChangeNotifier {
  ServerUpdateNotice(
    this._ping, {
    this.every = const Duration(seconds: 2),
    this.longest = const Duration(seconds: 90),
    Random? random,
  }) : _random = random ?? Random();

  /// Asks the server something small; throws while it can't be reached.
  final Future<void> Function() _ping;

  /// How often the server is asked again while the notice shows (plus up to a second, so not every app asks at once).
  final Duration every;

  /// The notice never shows longer than this, whatever happens.
  final Duration longest;
  final Random _random;

  bool _showing = false;
  bool _disposed = false;
  int _run = 0;
  Timer? _limit;

  bool get showing => _showing;

  /// The server said an update is starting.
  void started() {
    if (_disposed || _showing) return;
    _showing = true;
    _limit = Timer(longest, _hide);
    notifyListeners();
    unawaited(_wait(++_run));
  }

  Future<void> _wait(int run) async {
    while (run == _run) {
      await Future<void>.delayed(every + Duration(milliseconds: _random.nextInt(1000)));
      if (run != _run) return;
      try {
        await _ping();
      } catch (_) {
        continue;
      }
      if (run == _run) _hide();
      return;
    }
  }

  void _hide() {
    _run++;
    _limit?.cancel();
    _limit = null;
    if (!_showing || _disposed) return;
    _showing = false;
    notifyListeners();
  }

  @override
  void dispose() {
    _run++;
    _limit?.cancel();
    _disposed = true;
    super.dispose();
  }
}
