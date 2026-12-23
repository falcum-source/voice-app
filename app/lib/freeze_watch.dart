// The Windows app tells windows/runner/crash_windows.cpp every second that its code runs and how long ago its window
// was last drawn. When either stops for 8 seconds, it writes down where every thread was stuck, and the report is sent
// at the next start like a crash (crash_reports.dart).
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

class FreezeWatch {
  FreezeWatch._();

  static const _channel = MethodChannel('destinova/crashes');
  static Timer? _timer;
  static DateTime _drawn = DateTime.now();
  static bool _asked = false;
  static int _ticks = 0;

  static void start() {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.windows || _timer != null) return;
    // Frame timings come once a frame has been drawn (in batches, about every second).
    SchedulerBinding.instance.addTimingsCallback((_) => _drawn = DateTime.now());
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  @visibleForTesting
  static void stop() {
    _timer?.cancel();
    _timer = null;
  }

  static void _tick() {
    final state = SchedulerBinding.instance.lifecycleState;
    // Only in front: crash_windows.cpp judges the drawing of the window in use alone, so behind another window each
    // frame asked for here redrew everything for an answer nobody used.
    final inFront = state == null || state == AppLifecycleState.resumed;
    int? drawnAgo;
    if (inFront) {
      // Nothing is drawn while nothing changes, so a frame is asked for every 3 seconds (well within the 8 a freeze
      // takes; each one costs a whole redraw); counted from the first one.
      if (_asked) {
        drawnAgo = DateTime.now().difference(_drawn).inMilliseconds;
      } else {
        _drawn = DateTime.now();
      }
      _asked = true;
      if (_ticks++ % 3 == 0) SchedulerBinding.instance.scheduleFrame();
    } else {
      _asked = false;
      _ticks = 0; // back in front, a frame is asked for at once
    }
    unawaited(_channel.invokeMethod<void>('alive', {'drawnAgo': drawnAgo}).catchError((Object _) {}));
  }
}
