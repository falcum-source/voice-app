import 'dart:async';
import 'dart:ui' as ui;

import 'package:fake_async/fake_async.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

/// A screen that refreshes [hz] times a second in fake time, for tests of what the app's own bindings ask for: the
/// real engine's part of a frame, and what it says about each afterwards. Make one in a test file's main, make the
/// binding with [platformDispatcher] as its own inside [run], and move the time with [pass].
class FakeScreen {
  FakeScreen({this._hz = 60});

  /// The app can read it too, as it can from a real screen.
  int get hz => _hz;
  int _hz;
  set hz(int hz) {
    _hz = hz;
    run(() => platformDispatcher.implicitView!.display.refreshRate = hz.toDouble());
  }

  /// How long after a refresh the app gets to draw its frame.
  Duration late = Duration.zero;

  /// The time a frame is given when the app was busy at the refresh it's for (elapse the time with elapseBlocking for
  /// that): the newest refresh, as on Android, or with this the one it was due at. Which of the two an iPhone does
  /// isn't known.
  bool stampsDue = false;

  /// As Chrome does: a frame asked for while nothing moves (none was drawn since the last refresh) comes at once, with the
  /// time of that refresh, instead of at the next.
  bool atOnce = false;
  int _last = -1; // the refresh the last frame was for

  /// How long the screen's own thread takes to draw a frame the app has made. Two at most are on their way there: the
  /// app gets to make the next at the first refresh after one is done.
  Duration Function() drawing = () => Duration.zero;
  final _onWay = <Duration>[]; // when each is done
  final time = FakeAsync();
  late final TestPlatformDispatcher platformDispatcher = _Engine(this);

  /// Counts with the fake time, like everything timed in here.
  late final Stopwatch watch = time.getClock(DateTime(2026)).stopwatch()..start();

  /// When each frame was drawn since the last [pass] began.
  final drawn = <Duration>[];

  /// Timers as in the app: in whole milliseconds, up to one late. (Here they are exact otherwise.)
  bool wholeMilliseconds = false;

  late final Zone _app = time.run((_) => Zone.current.fork(
    specification: ZoneSpecification(
      createTimer: (_, parent, zone, wait, work) {
        if (!wholeMilliseconds || wait <= Duration.zero) return parent.createTimer(zone, wait, work);
        final now = time.elapsed;
        final at = Duration(milliseconds: now.inMilliseconds + 1 + wait.inMilliseconds);
        return parent.createTimer(zone, at - now, work);
      },
      createPeriodicTimer: (_, parent, zone, every, work) => parent.createPeriodicTimer(
        zone,
        wholeMilliseconds ? Duration(milliseconds: every.inMilliseconds) : every,
        work,
      ),
    ),
  ));

  T run<T>(T Function() work) => _app.run(work);

  /// Lets [duration] go by; how many frames were drawn in it.
  int pass(Duration duration) {
    drawn.clear();
    time.elapse(duration);
    return drawn.length;
  }

  /// How many refreshes there were from each frame to the next since the last [pass] began, and how often.
  Map<int, int> get steps {
    final steps = <int, int>{};
    for (var i = 1; i < drawn.length; i++) {
      final step = ((drawn[i] - drawn[i - 1]).inMicroseconds * hz / Duration.microsecondsPerSecond).round();
      steps[step] = (steps[step] ?? 0) + 1;
    }
    return steps;
  }

  bool _asked = false;

  /// How many windows the app has: with the in-game chat open, two.
  int get windows => _windows;
  int _windows = 1;
  set windows(int count) {
    _windows = count;
    run(() => platformDispatcher.onMetricsChanged?.call());
  }

  /// The engine doesn't know the screen the window is on: on Windows for a moment, when one is unplugged or turned off.
  bool unknown = false;
}

class _Nowhere extends Fake implements TestFlutterView {
  @override
  TestDisplay get display => throw StateError('no such display');
}

class _Engine extends TestPlatformDispatcher {
  _Engine(this.screen) : super(platformDispatcher: ui.PlatformDispatcher.instance) {
    implicitView!.display.refreshRate = screen.hz.toDouble();
  }
  final FakeScreen screen;

  int _frame = 0;
  @override
  ui.FrameData get frameData => _FrameData(_frame);

  @override
  Iterable<TestFlutterView> get views => List.filled(screen.windows, screen.unknown ? _Nowhere() : implicitView!);

  @override
  void scheduleFrame() {
    if (screen._asked) return;
    screen._asked = true;
    _nextRefresh();
  }

  void _nextRefresh() {
    final time = screen.time;
    final refresh = 1000000 ~/ screen.hz;
    final atOnce = screen.atOnce && time.elapsed.inMicroseconds ~/ refresh > screen._last;
    final next = time.elapsed + Duration(microseconds: atOnce ? 0 : refresh - time.elapsed.inMicroseconds % refresh);
    // (The engine's own, so exact.)
    time.run((_) => Future<void>.delayed(next - time.elapsed + screen.late, () => screen.run(() {
      final now = time.elapsed;
      screen._last = now.inMicroseconds ~/ refresh;
      screen._onWay.removeWhere((done) => done <= now);
      if (screen._onWay.length > 1) return _nextRefresh();
      screen._asked = false;
      screen.drawn.add(now);
      _frame++;
      final stamp = screen.stampsDue ? next : now - Duration(microseconds: now.inMicroseconds % refresh);
      onBeginFrame?.call(stamp);
      time.flushMicrotasks();
      onDrawFrame?.call();
      final made = time.elapsed, before = screen._onWay.lastOrNull ?? Duration.zero;
      final start = before > made ? before : made, done = start + screen.drawing();
      if (done > made) screen._onWay.add(done);
      onReportTimings?.call([
        ui.FrameTiming(
          vsyncStart: stamp.inMicroseconds,
          buildStart: now.inMicroseconds,
          buildFinish: made.inMicroseconds,
          rasterStart: start.inMicroseconds,
          rasterFinish: done.inMicroseconds,
          rasterFinishWallTime: done.inMicroseconds,
          frameNumber: _frame,
        ),
      ]);
    })));
  }
}

class _FrameData implements ui.FrameData {
  const _FrameData(this.frameNumber);
  @override
  final int frameNumber;
}

class _Frame implements ui.FrameInfo {
  _Frame(this.duration, this.image);
  @override
  final Duration duration;
  @override
  final ui.Image image;
}

/// A picture whose frames stay [lasts] each, and take [decoding] to decode.
class MovingPicture implements ui.Codec {
  MovingPicture(this.lasts, {this.frameCount = 10, this.repetitionCount = -1, this.decoding = const Duration(milliseconds: 2)});
  final List<Duration> lasts;
  final Duration decoding;
  @override
  final int frameCount;
  @override
  final int repetitionCount;
  final images = <ui.Image>[];
  bool disposed = false;
  bool broken = false;

  /// Pictures nobody let go of.
  int get kept => images.where((image) => !image.debugDisposed).length;

  @override
  Future<ui.FrameInfo> getNextFrame() async {
    final number = images.length;
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawColor(const ui.Color(0xffff0000), ui.BlendMode.src);
    final picture = recorder.endRecording();
    final image = picture.toImageSync(1, 1);
    picture.dispose();
    images.add(image);
    await Future<void>.delayed(decoding);
    if (broken) {
      image.dispose();
      throw StateError('broken picture');
    }
    return _Frame(lasts[number % lasts.length], image);
  }

  @override
  void dispose() => disposed = true;
}

/// Shows a [MovingPicture] as an Image would, its frames given by [codec], and notes when it changed.
class ShownPicture {
  ShownPicture(this.screen, this.picture, ui.Codec codec) {
    screen.run(() {
      stream = MultiFrameImageStreamCompleter(codec: Future.value(codec), scale: 1);
      keep = stream.keepAlive();
    });
    listen();
  }
  final FakeScreen screen;
  final MovingPicture picture;
  late final ImageStreamCompleter stream;
  late final ImageStreamCompleterHandle keep;
  final changes = <Duration>[];
  late final _listener = ImageStreamListener((info, sync) {
    if (!sync) changes.add(screen.time.elapsed);
    info.dispose();
  }, onError: (_, _) => errors++);
  int errors = 0;

  void listen() => screen.run(() => stream.addListener(_listener));
  void stop() => screen.run(() => stream.removeListener(_listener));

  void close() {
    stop();
    screen.run(keep.dispose);
    screen.pass(const Duration(seconds: 1));
  }

  /// Over [time]: the app's frames and the picture's.
  (int, int) pass(Duration time) {
    changes.clear();
    return (screen.pass(time), changes.length);
  }
}
