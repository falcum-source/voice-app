import 'dart:async';
import 'dart:ui' as ui;

import 'package:fake_async/fake_async.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

/// A screen that refreshes [hz] times a second in fake time, for tests of what the app's own bindings ask for: the
/// real engine's part of a frame. Make one in a test file's main, make the binding with [platformDispatcher] as its own
/// inside [run], and move the time with [pass].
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
    ),
  ));

  T run<T>(T Function() work) => _app.run(work);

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
  _Engine(this.screen) : super(platformDispatcher: ui.PlatformDispatcher.instance) {
    implicitView!.display.refreshRate = screen.hz.toDouble();
  }
  final FakeScreen screen;

  @override
  Iterable<TestFlutterView> get views => List.filled(screen.windows, implicitView!);

  @override
  void scheduleFrame() {
    if (screen._asked) return;
    screen._asked = true;
    final time = screen.time;
    final refresh = 1000000 ~/ screen.hz;
    final next = time.elapsed + Duration(microseconds: refresh - time.elapsed.inMicroseconds % refresh);
    // (The engine's own, so exact.)
    time.run((_) => Future<void>.delayed(next - time.elapsed + screen.late, () => screen.run(() {
      screen._asked = false;
      screen.drawn.add(time.elapsed);
      onBeginFrame?.call(next);
      time.flushMicrotasks();
      onDrawFrame?.call();
    })));
  }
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
