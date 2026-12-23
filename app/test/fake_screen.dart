import 'dart:ui' as ui;

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

/// A screen that refreshes [hz] times a second in fake time, for tests of what the app's own bindings ask for: the
/// real engine's part of a frame. Make one in a test file's main, make the binding with [platformDispatcher] as its own
/// inside [run], and move the time with [pass].
class FakeScreen {
  FakeScreen({this.hz = 60});
  int hz;
  final time = FakeAsync();
  late final TestPlatformDispatcher platformDispatcher = _Engine(this);

  /// Counts with the fake time, like everything timed in here.
  late final Stopwatch watch = time.getClock(DateTime(2026)).stopwatch()..start();

  /// When each frame was drawn since the last [pass] began.
  final drawn = <Duration>[];

  T run<T>(T Function() work) => time.run((_) => work());

  /// Lets [duration] go by; how many frames were drawn in it.
  int pass(Duration duration) {
    drawn.clear();
    time.elapse(duration);
    return drawn.length;
  }

  bool _asked = false;

  /// How many windows the app has: with the in-game chat open, two.
  int get windows => _windows;
  int _windows = 1;
  set windows(int count) {
    _windows = count;
    run(() => platformDispatcher.onMetricsChanged?.call());
  }
}

class _Engine extends TestPlatformDispatcher {
  _Engine(this.screen) : super(platformDispatcher: ui.PlatformDispatcher.instance);
  final FakeScreen screen;

  @override
  Iterable<TestFlutterView> get views => List.filled(screen.windows, implicitView!);

  @override
  void scheduleFrame() {
    if (screen._asked) return;
    screen._asked = true;
    final time = screen.time;
    final refresh = 1000000 ~/ screen.hz;
    time.run((_) => Future<void>.delayed(Duration(microseconds: refresh - time.elapsed.inMicroseconds % refresh), () {
      screen._asked = false;
      final now = time.elapsed;
      screen.drawn.add(now);
      onBeginFrame?.call(now);
      time.flushMicrotasks();
      onDrawFrame?.call();
    }));
  }
}
