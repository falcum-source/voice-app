import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:destinova/desktop.dart';
import 'package:destinova/ui/picture_pace.dart';
import 'package:destinova/ui/window_active.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_screen.dart';

const _second = Duration(seconds: 1);
const _refresh = Duration(milliseconds: 7); // one of the screen's, just over

final _screen = FakeScreen(hz: 144);

// The Windows app's own binding, drawing on the fake screen.
class _Binding extends PacedBinding {
  _Binding() : super.timedBy(_screen.watch);

  @override
  TestPlatformDispatcher get platformDispatcher => _screen.platformDispatcher;
}

final _moving = ValueNotifier(false);
final _count = ValueNotifier(0);
final _panel = ValueNotifier<Widget>(const SizedBox());

class _Page extends StatefulWidget {
  const _Page();
  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> with SingleTickerProviderStateMixin {
  late final _turn = AnimationController(vsync: this, duration: _second);

  @override
  void initState() {
    super.initState();
    _moving.addListener(_sync);
  }

  void _sync() => _moving.value ? _turn.repeat() : _turn.stop();

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: Column(
      children: [
        RotationTransition(turns: _turn, child: const SizedBox(width: 20, height: 20)),
        ValueListenableBuilder(valueListenable: _count, builder: (_, count, _) => Text('$count')),
        ValueListenableBuilder(valueListenable: _panel, builder: (_, panel, _) => panel),
      ],
    ),
  );
}

/// Something that opens in a fifth of a second, evenly, and takes [ms] to build the first time.
class _Opening extends StatefulWidget {
  const _Opening(this.ms, this.shown);
  final int ms;
  final ValueChanged<double> shown;
  @override
  State<_Opening> createState() => _OpeningState();
}

class _OpeningState extends State<_Opening> {
  @override
  void initState() {
    super.initState();
    _screen.time.elapseBlocking(Duration(milliseconds: widget.ms));
  }

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder(
    tween: Tween(begin: 0.0, end: 1.0),
    duration: const Duration(milliseconds: 200),
    builder: (_, value, _) {
      widget.shown(value);
      return const SizedBox();
    },
  );
}

void main() {
  late final _Binding binding;
  setUpAll(() {
    _screen.run(() {
      binding = _Binding();
      runApp(const _Page());
    });
    _screen.pass(_second);
  });

  void state(AppLifecycleState state) => _screen.run(() => binding.handleAppLifecycleStateChanged(state));
  void covered(bool yes) => _screen.run(() => Desktop.covered.value = yes);
  void moving(bool yes) => _screen.run(() => _moving.value = yes);
  void change() => _screen.run(() => _count.value++);

  setUp(() => state(AppLifecycleState.inactive));
  tearDown(() {
    moving(false);
    covered(false);
    _screen.windows = 1;
    state(AppLifecycleState.resumed);
    _screen.pass(const Duration(seconds: 5));
  });

  test('a fully covered window is drawn about twice a second while something moves', () {
    moving(true);
    final before = _screen.pass(const Duration(seconds: 10));
    expect(before, greaterThan(400));
    covered(true);
    expect(_screen.pass(const Duration(seconds: 10)), inInclusiveRange(18, 21));
    // Any of it shows again: at once, and at full rate.
    covered(false);
    expect(_screen.pass(_refresh), 1);
    expect(_screen.pass(const Duration(seconds: 10)), closeTo(before, 1));
  });

  test('nothing that changes in a covered window is lost', () {
    covered(true);
    _screen.pass(const Duration(seconds: 3));
    change();
    expect(_screen.pass(_refresh), 1, reason: 'nothing drawn lately: at once');
    expect(find.text('${_count.value}').evaluate(), hasLength(1));
    change();
    expect(_screen.pass(const Duration(milliseconds: 400)), 0);
    expect(_screen.pass(const Duration(milliseconds: 120)), 1);
    expect(find.text('${_count.value}').evaluate(), hasLength(1));
    expect(_screen.pass(const Duration(seconds: 5)), 0);
  });

  test('a held frame comes at once when the app is back in front, whatever says so first', () {
    for (final back in [() => covered(false), () => state(AppLifecycleState.resumed)]) {
      covered(true);
      _screen.pass(const Duration(seconds: 3));
      change();
      _screen.pass(_refresh);
      change();
      expect(_screen.pass(const Duration(milliseconds: 100)), 0);
      back();
      expect(_screen.pass(_refresh), 1);
      expect(find.text('${_count.value}').evaluate(), hasLength(1));
      covered(false);
      state(AppLifecycleState.inactive);
    }
  });

  test('minimised with a frame held back: drawn at once when it is opened again', () {
    covered(true);
    _screen.pass(const Duration(seconds: 3));
    change();
    _screen.pass(_refresh);
    change();
    covered(false);
    covered(true);
    state(AppLifecycleState.hidden);
    _screen.pass(const Duration(seconds: 3));
    change();
    expect(_screen.pass(const Duration(seconds: 3)), 0);
    state(AppLifecycleState.inactive);
    expect(_screen.pass(_refresh), 1);
    expect(find.text('${_count.value}').evaluate(), hasLength(1));
  });

  test('the in-game chat, over a game that covers the window, is drawn as usual', () {
    moving(true);
    final usual = _screen.pass(const Duration(seconds: 2));
    covered(true);
    _screen.pass(const Duration(seconds: 2, milliseconds: 100));
    // Opened while a frame is held back.
    _screen.windows = 2;
    expect(_screen.pass(_refresh), 1);
    expect(_screen.pass(const Duration(seconds: 2)), closeTo(usual, 1));
    _screen.windows = 1;
    _screen.pass(_refresh);
    expect(_screen.pass(const Duration(seconds: 10)), inInclusiveRange(18, 21));
  });

  // What the pictures of something that opens show, in percent.
  List<int> open({required int build, required bool clicked}) {
    final shown = <int>[];
    _screen.run(() {
      if (clicked) {
        binding.handlePointerEvent(const PointerDownEvent());
        binding.handlePointerEvent(const PointerUpEvent());
      }
      _panel.value = _Opening(build, (value) => shown.add((value * 100).round()));
    });
    _screen.pass(_second);
    expect(shown.last, 100);
    _screen.run(() => _panel.value = const SizedBox());
    _screen.pass(const Duration(seconds: 5));
    return shown;
  }

  test('what a click opens starts from its beginning, however long it took to build', () {
    state(AppLifecycleState.resumed);
    final usual = open(build: 0, clicked: true);
    expect(usual.take(5), [0, 3, 7, 10, 14], reason: 'a step at every refresh of the screen');
    for (final ms in [10, 45, 90]) {
      expect(open(build: ms, clicked: true).take(20), usual.take(20), reason: '$ms ms');
    }
    // What comes by itself has its longer, even steps.
    expect(open(build: 0, clicked: false).take(5), [0, 10, 21, 31, 42]);
  });

  test('a turn of the wheel glides on by the time that passed, also when frames take long', () {
    state(AppLifecycleState.resumed);
    for (final slow in [0, 12, 40]) {
      final glide = <(int, double)>[];
      var gone = 0.0;
      void wheel(PointerEvent event) {
        if (event is! PointerScrollEvent) return;
        // The refresh this frame is for.
        final at = _screen.drawn.last.inMicroseconds;
        glide.add((at - at % (Duration.microsecondsPerSecond ~/ _screen.hz), gone += event.scrollDelta.dy));
        _screen.time.elapseBlocking(Duration(milliseconds: slow));
      }

      _screen.run(() {
        binding.pointerRouter.addGlobalRoute(wheel);
        binding.handlePointerEvent(const PointerScrollEvent(scrollDelta: Offset(0, 100)));
      });
      _screen.pass(_second);
      binding.pointerRouter.removeGlobalRoute(wheel);
      expect(gone, closeTo(100, .001));
      final (from, first) = glide.first;
      for (final (at, now) in glide.skip(1).take(glide.length - 2)) {
        final seconds = (at - from) / Duration.microsecondsPerSecond;
        final left = (100 - first) * math.exp(-seconds / .055);
        expect(now, closeTo(100 - left, .1), reason: '$slow ms a frame, $seconds s');
      }
      _screen.pass(const Duration(seconds: 5));
    }
  });

  test('with animations turned off on the computer a turn of the wheel goes at once', () {
    state(AppLifecycleState.resumed);
    final steps = <double>[];
    void wheel(PointerEvent event) {
      if (event is PointerScrollEvent) steps.add(event.scrollDelta.dy);
    }

    _screen.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(_screen.platformDispatcher.clearAccessibilityFeaturesTestValue);
    binding.pointerRouter.addGlobalRoute(wheel);
    addTearDown(() => binding.pointerRouter.removeGlobalRoute(wheel));
    _screen.run(() => binding.handlePointerEvent(const PointerScrollEvent(scrollDelta: Offset(0, 100))));
    expect(steps, [100]);
    _screen.pass(_second);
    expect(steps, [100]);
  });

  // As on a real computer: frames begin a little after each refresh, and timers go off up to a millisecond early or late.
  void real({required int hz}) {
    addTearDown(() => _screen
      ..hz = 144
      ..late = Duration.zero
      ..wholeMilliseconds = false);
    _screen
      ..hz = hz
      ..late = const Duration(microseconds: 700)
      ..wholeMilliseconds = true;
  }

  test('a list that scrolls and what moves under the mouse take even steps, on every screen', () {
    state(AppLifecycleState.resumed);
    // A frame at every one of the screen's refreshes, or every second or third.
    for (final (hz, step) in [(60, 1), (120, 1), (144, 1), (165, 1), (180, 2), (240, 2), (360, 3)]) {
      real(hz: hz);
      Timer every(int ms, PointerEvent event) => _screen.run(
        () => Timer.periodic(Duration(milliseconds: ms), (_) => binding.handlePointerEvent(event)),
      );
      final wheel = every(100, const PointerScrollEvent(scrollDelta: Offset(0, 100)));
      _screen.pass(_second);
      _screen.pass(const Duration(seconds: 5));
      expect(_screen.steps.keys, [step], reason: 'the wheel at $hz Hz: ${_screen.steps}');
      wheel.cancel();
      _screen.pass(const Duration(seconds: 5));

      final mouse = every(1, const PointerHoverEvent(kind: PointerDeviceKind.mouse));
      _screen.pass(_second);
      expect(_screen.pass(_second), 0, reason: 'nothing moves under it');
      moving(true);
      _screen.pass(_second);
      _screen.pass(const Duration(seconds: 5));
      expect(_screen.steps.keys, [step], reason: 'the mouse at $hz Hz: ${_screen.steps}');
      mouse.cancel();
      moving(false);
      _screen.pass(const Duration(seconds: 5));
    }
  });

  test('what a click opens while a list still glides moves at full rate', () {
    state(AppLifecycleState.resumed);
    for (final hz in [144, 165, 240]) {
      real(hz: hz);
      _screen.run(() => binding.handlePointerEvent(const PointerScrollEvent(scrollDelta: Offset(0, 100))));
      _screen.pass(_second);
      _screen.run(() {
        binding.handlePointerEvent(const PointerDownEvent());
        binding.handlePointerEvent(const PointerUpEvent());
      });
      moving(true);
      _screen.pass(const Duration(milliseconds: 500));
      expect(_screen.steps.keys, [1], reason: '$hz Hz: ${_screen.steps}');
      moving(false);
      _screen.pass(const Duration(seconds: 5));
    }
  });

  test('an animation takes even steps when nothing is touched, on every screen', () {
    state(AppLifecycleState.resumed);
    addTearDown(() => windowActive.value = true);
    for (final (hz, step) in [(60, 1), (75, 1), (100, 2), (120, 2), (144, 3), (165, 3), (180, 3), (240, 4)]) {
      real(hz: hz);
      _screen.pass(_second);
      moving(true);
      // From its first frame on.
      expect(_screen.pass(const Duration(seconds: 10)), closeTo(10 * hz / step, 2), reason: '$hz Hz');
      expect(_screen.steps.keys, [step], reason: '$hz Hz: ${_screen.steps}');

      // Behind another window, where a game may be running, no more frames than ever.
      windowActive.value = false;
      _screen.pass(_second);
      expect(_screen.pass(const Duration(seconds: 10)), lessThan(560), reason: '$hz Hz');
      if (hz == 60) expect(_screen.drawn.length, lessThan(420));
      windowActive.value = true;
      moving(false);
      _screen.pass(const Duration(seconds: 5));
    }
  });

  test('something that opens by itself moves evenly from its beginning on a 60 Hz screen', () {
    state(AppLifecycleState.resumed);
    real(hz: 60);
    for (final ms in [0, 45]) {
      expect(open(build: ms, clicked: false).take(6), [0, 8, 17, 25, 33, 42], reason: '$ms ms to build');
    }
  });

  test('clocks and GIFs draw no more frames for that', () {
    state(AppLifecycleState.resumed);
    real(hz: 60);
    final timers = <Timer>[];
    for (final ms in [3, 11, 20]) {
      _screen.pass(Duration(milliseconds: ms));
      timers.add(_screen.run(() => Timer.periodic(const Duration(milliseconds: 33), (_) => binding.scheduleFrame())));
    }
    final pictures = [
      for (final ms in [33, 50, 100])
        () {
          final picture = MovingPicture([Duration(milliseconds: ms)]);
          return ShownPicture(_screen, picture, DueFrames(picture, binding));
        }(),
    ];
    _screen.pass(_second);
    expect(_screen.pass(const Duration(seconds: 10)), inInclusiveRange(300, 330));
    for (final picture in pictures) {
      picture.close();
    }
    for (final timer in timers) {
      timer.cancel();
    }
  });

  test('names that slide, typing dots and a spinner share their frames, on every screen', () {
    state(AppLifecycleState.resumed);
    for (final (hz, step) in [(60, 2), (120, 4), (144, 5), (165, 6), (240, 8)]) {
      real(hz: hz);
      void paint() => binding.ensureVisualUpdate();
      final clocks = [
        SlowClock(const Duration(seconds: 4), effect: true),
        SlowClock(const Duration(milliseconds: 1100)),
        SlowClock(const Duration(milliseconds: 1800)),
      ];
      for (final clock in clocks) {
        _screen.pass(const Duration(milliseconds: 11));
        _screen.run(() => clock.addListener(paint));
      }
      _screen.pass(_second);
      expect(_screen.pass(const Duration(seconds: 10)), closeTo(10 * hz / step, 1), reason: '$hz Hz');
      expect(_screen.steps.keys, [step], reason: '$hz Hz');
      for (final clock in clocks) {
        _screen.run(() => clock.removeListener(paint));
      }
      _screen.pass(_second);
      expect(_screen.pass(_second), 0, reason: 'nothing left to move');
    }
  });

  test('a GIF draws one frame of the window for each of its own, at the same speed or closer to its own', () {
    // The frames of a real computer start a little after each refresh.
    _screen.late = const Duration(milliseconds: 1);
    for (final hz in [60, 75, 120, 144, 240]) {
      _screen.hz = hz;
      for (final ms in [20, 30, 33, 40, 60, 100, 250]) {
        (int, int) count(ui.Codec Function(MovingPicture picture) pace) {
          final picture = MovingPicture([Duration(milliseconds: ms)]);
          final shown = ShownPicture(_screen, picture, pace(picture))..pass(_second);
          final counted = shown.pass(const Duration(seconds: 10));
          shown.close();
          return counted;
        }

        final before = count((picture) => picture), now = count((picture) => DueFrames(picture, binding));
        if (ms >= 40) expect(before.$1, closeTo(2 * before.$2, 2), reason: '$ms ms at $hz Hz');
        expect(now.$1, closeTo(now.$2, 1), reason: '$ms ms at $hz Hz');
        expect(now.$2, inInclusiveRange(before.$2 - 1, 10000 / ms + 1), reason: '$ms ms at $hz Hz');
      }
    }
    _screen
      ..hz = 144
      ..late = Duration.zero;
  });

  test('GIFs run at their own speed there too, and several draw the window no more often than one animation', () {
    addTearDown(() => _screen
      ..hz = 144
      ..late = Duration.zero);
    _screen.late = const Duration(milliseconds: 1);
    ShownPicture show(int ms) {
      final picture = MovingPicture([Duration(milliseconds: ms)]);
      return ShownPicture(_screen, picture, DueFrames(picture, binding));
    }

    for (final hz in [60, 144, 240]) {
      _screen.hz = hz;
      moving(true);
      _screen.pass(_second);
      final calm = _screen.pass(const Duration(seconds: 10));
      moving(false);
      _screen.pass(_second);
      for (final ms in [40, 50, 70, 100]) {
        final shown = show(ms)..pass(_second);
        expect(shown.pass(const Duration(seconds: 10)).$2, inInclusiveRange(9500 / ms, 10000 / ms + 1), reason: '$ms ms at $hz Hz');
        shown.close();
      }
      final several = [
        for (final ms in [30, 33, 40, 50, 60, 100])
          () {
            _screen.pass(const Duration(milliseconds: 13));
            return show(ms);
          }(),
      ];
      _screen.pass(_second);
      expect(_screen.pass(const Duration(seconds: 10)), lessThanOrEqualTo(calm + 1), reason: '$hz Hz');
      for (final shown in several) {
        shown.close();
      }
    }
  });
}
