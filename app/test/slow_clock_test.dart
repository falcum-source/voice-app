import 'package:destinova/device_heat.dart';
import 'package:destinova/ui/window_active.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_screen.dart';

// The app's slow, endless animations (SlowClock) as they reach the screen: with timers that only know whole
// milliseconds, as a phone's are.
final _screen = FakeScreen()..wholeMilliseconds = true;

final _panel = ValueNotifier<Widget>(const SizedBox());

/// Something that opens in 300 ms and takes [ms] to build the first time.
class _Opening extends StatefulWidget {
  const _Opening(this.ms);
  final int ms;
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
    duration: const Duration(milliseconds: 300),
    builder: (_, _, _) => const SizedBox(),
  );
}

class _Binding extends PhoneBinding {
  @override
  TestPlatformDispatcher get platformDispatcher => _screen.platformDispatcher;
}

const _long = Duration(seconds: 10);

/// Something painted by [clock], and how far it had come in each frame.
class _Moving {
  _Moving(this.clock) {
    _screen.run(() => clock.addListener(_paint));
  }
  final SlowClock clock;
  final seen = <(Duration, double)>[];
  bool _asked = false;
  void _paint() {
    if (_asked) return;
    _asked = true;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        _asked = false;
        seen.add((_screen.time.elapsed, clock.value));
      })
      ..ensureVisualUpdate();
  }

  void stop() => _screen.run(() => clock.removeListener(_paint));

  /// How fast it went from each frame to the next: 1 is as it should.
  Iterable<double> get speeds sync* {
    for (var i = 1; i < seen.length; i++) {
      final took = (seen[i].$1 - seen[i - 1].$1).inMicroseconds / clock.period.inMicroseconds;
      yield ((seen[i].$2 - seen[i - 1].$2) % 1) / took;
    }
  }
}

SlowClock _card({bool effect = false}) => SlowClock(const Duration(seconds: 6), effect: effect, displaySync: true);
SlowClock _name() => SlowClock(const Duration(seconds: 4), effect: true);

void main() {
  _screen.run(() {
    _Binding();
    runApp(ValueListenableBuilder(valueListenable: _panel, builder: (_, panel, _) => panel));
  });
  _screen.pass(const Duration(seconds: 1));

  tearDown(() {
    _screen.drawing = () => Duration.zero;
    _screen.run(() {
      DeviceHeat.state.value = 0;
      DeviceHeat.call.stop();
    });
    debugDefaultTargetPlatformOverride = null;
  });

  void real(TargetPlatform platform, int hz, {Duration late = Duration.zero}) {
    debugDefaultTargetPlatformOverride = platform;
    _screen
      ..hz = hz
      ..late = late;
  }

  test('a moving card takes even steps on every phone, each as long as it is on screen', () {
    for (final (platform, hz, step) in [
      (TargetPlatform.android, 60, 1),
      (TargetPlatform.android, 90, 2),
      (TargetPlatform.android, 120, 2),
      (TargetPlatform.android, 144, 3),
      (TargetPlatform.iOS, 60, 1),
      (TargetPlatform.iOS, 120, 1),
    ]) {
      for (final late in [Duration.zero, const Duration(microseconds: 1700)]) {
        real(platform, hz, late: late);
        final card = _Moving(_card());
        _screen.pass(const Duration(seconds: 1));
        card.seen.clear();
        _screen.pass(_long);
        final why = '$platform, $hz Hz, $late late';
        expect(_screen.steps.keys, [step], reason: why);
        expect(card.seen.length, closeTo(10 * hz / step, 1), reason: why);
        expect(card.speeds, everyElement(closeTo(1, .01)), reason: why);
        card.stop();
        _screen.pass(const Duration(seconds: 1));
      }
    }
  });

  test('a name, typing dots and a spinner that each started at their own moment move in the same frames', () {
    for (final (hz, step) in [(60, 2), (90, 3), (120, 4), (144, 5)]) {
      real(TargetPlatform.android, hz);
      final moving = <_Moving>[];
      for (final (ms, clock) in [
        (3, _name()),
        (11, SlowClock(const Duration(milliseconds: 1100))),
        (20, SlowClock(const Duration(milliseconds: 1800))),
      ]) {
        _screen.pass(Duration(milliseconds: ms));
        moving.add(_Moving(clock));
      }
      _screen.pass(const Duration(seconds: 1));
      _screen.pass(_long);
      expect(_screen.steps.keys, [step], reason: '$hz Hz');
      for (final one in moving) {
        one.stop();
      }
      expect(_screen.pass(_long), 0, reason: 'nothing left to move');
    }
  });

  test('beside a moving card a name takes even steps of its own', () {
    for (final (platform, hz, cards, names) in [
      (TargetPlatform.android, 120, 2, 4),
      (TargetPlatform.android, 90, 2, 3),
      (TargetPlatform.iOS, 120, 1, 4),
    ]) {
      real(platform, hz);
      final card = _Moving(_card()), name = _Moving(_name());
      _screen.pass(const Duration(seconds: 1));
      card.seen.clear();
      name.seen.clear();
      _screen.pass(_long);
      for (final (one, step) in [(card, cards), (name, names)]) {
        expect({
          for (var i = 1; i < one.seen.length; i++)
            ((one.seen[i].$1 - one.seen[i - 1].$1).inMicroseconds * hz / Duration.microsecondsPerSecond).round(),
        }, {step}, reason: '$platform, $hz Hz');
      }
      card.stop();
      name.stop();
    }
  });

  // A browser says 60 a second whatever the screen does. Chrome gives a frame at once while nothing else moves, with the
  // time of the refresh before; the others wait for the next refresh.
  group('in a browser', () {
    tearDown(() {
      _screen.atOnce = false;
      SlowClock.byClock(null);
    });

    void browser(int hz, {required bool atOnce, Duration late = Duration.zero}) {
      real(TargetPlatform.windows, hz, late: late);
      _screen
        ..atOnce = atOnce
        ..platformDispatcher.implicitView!.display.refreshRate = 60;
      SlowClock.byClock(_screen.watch);
    }

    for (final (hz, atOnce) in [(60, true), (120, true), (144, true), (60, false), (120, false)]) {
      test('$hz Hz, ${atOnce ? 'frames at once' : 'frames at the next refresh'}', () {
        for (final late in [const Duration(microseconds: 200), const Duration(milliseconds: 3)]) {
          final why = '$late late';
          browser(hz, atOnce: atOnce, late: late);
          // Nothing but what's slow: no frame is drawn for nothing.
          final moving = <_Moving>[];
          for (final (ms, clock) in [
            (3, _name()),
            (11, SlowClock(const Duration(milliseconds: 1100))),
            (20, SlowClock(const Duration(milliseconds: 1800))),
          ]) {
            _screen.pass(Duration(milliseconds: ms));
            moving.add(_Moving(clock));
          }
          _screen.pass(const Duration(seconds: 1));
          for (final one in moving) {
            one.seen.clear();
          }
          expect(_screen.pass(_long), closeTo(300, 4), reason: why);
          for (final one in moving) {
            expect(one.seen.length, closeTo(300, 4), reason: why);
            expect(one.speeds, everyElement(inInclusiveRange(.6, 1.4)), reason: why);
          }

          // Beside something that moves at every refresh: evenly, or as evenly as a screen of 144 allows.
          final other = _screen.run(() => Ticker((_) {})..start());
          _screen.pass(const Duration(seconds: 1));
          moving.first.seen.clear();
          _screen.pass(_long);
          final seen = moving.first.seen;
          expect({
            for (var i = 1; i < seen.length; i++)
              ((seen[i].$1 - seen[i - 1].$1).inMicroseconds * hz / Duration.microsecondsPerSecond).round(),
          }, everyElement(hz % 30 == 0 ? hz ~/ 30 : closeTo(hz / 30, 1)), reason: why);
          _screen.run(other.dispose);
          for (final one in moving) {
            one.stop();
          }
          expect(_screen.pass(_long), lessThan(2), reason: 'nothing left to move');
        }
      });
    }
  });

  // How many refreshes a moving card and a name stay in place, each on its own.
  (int, int) steps() {
    int step(SlowClock clock) {
      final moving = _Moving(clock);
      _screen.pass(const Duration(seconds: 2));
      moving.seen.clear();
      _screen.pass(_long);
      final steps = _screen.steps.keys;
      expect(moving.speeds, everyElement(inInclusiveRange(.6, 1.4)));
      moving.stop();
      return steps.single;
    }

    return (step(_card(effect: true)), step(_name()));
  }

  test('on a warm phone a card still glides, at every second refresh, and on a hot one it saves', () {
    for (final (platform, hz, warm, hot) in [
      (TargetPlatform.iOS, 60, (2, 2), (6, 6)),
      (TargetPlatform.iOS, 120, (2, 4), (12, 12)),
      (TargetPlatform.android, 60, (2, 2), null),
      (TargetPlatform.android, 90, (2, 3), null),
      (TargetPlatform.android, 120, (2, 4), null),
      (TargetPlatform.android, 144, (3, 5), null),
    ]) {
      real(platform, hz);
      _screen.run(() => DeviceHeat.state.value = 1);
      expect(steps(), warm, reason: '$platform, $hz Hz, warm');
      if (hot == null) continue; // it stops
      _screen.run(() => DeviceHeat.state.value = 2);
      expect(steps(), hot, reason: '$platform, $hz Hz, hot');
    }
  });

  test('a phone that takes long for its frames gets fewer, as many as a name needs, and a computer fewer still', () {
    for (final (platform, hz, step) in [
      (TargetPlatform.iOS, 60, 2),
      (TargetPlatform.iOS, 120, 4),
      (TargetPlatform.android, 60, 2),
      (TargetPlatform.android, 90, 3),
      (TargetPlatform.android, 120, 4),
      (TargetPlatform.windows, 60, 3),
    ]) {
      real(platform, hz);
      _screen.drawing = () => const Duration(milliseconds: 18);
      expect(steps(), (step, step), reason: '$platform, $hz Hz');
    }
  });

  test('in a call they take even steps too', () {
    for (final (hz, heat, step) in [(60, 0, 4), (120, 0, 8), (120, 1, 12), (60, 1, 6)]) {
      real(TargetPlatform.iOS, hz);
      _screen.run(() {
        DeviceHeat.state.value = heat;
        DeviceHeat.call.start();
      });
      final card = _Moving(_card(effect: true)), name = _Moving(_name());
      _screen.pass(const Duration(seconds: 1));
      _screen.pass(_long);
      expect(_screen.steps.keys, [step], reason: '$hz Hz, heat $heat');
      card.stop();
      name.stop();
      _screen.run(DeviceHeat.call.stop);
    }
  });

  test('one that stood still goes on from where it was', () {
    real(TargetPlatform.android, 120);
    final clock = _name(), name = _Moving(clock);
    _screen.pass(const Duration(seconds: 1));
    name.stop();
    final at = clock.value;
    _screen.pass(const Duration(milliseconds: 2345));
    expect(clock.value, at);
    final again = _Moving(clock);
    _screen.pass(const Duration(milliseconds: 100));
    expect(again.seen.first.$2 - at, inInclusiveRange(0, .02));
    again.stop();
  });

  test('a rate that changes while it moves makes no jump', () {
    real(TargetPlatform.iOS, 120);
    final name = _Moving(_name());
    _screen.pass(const Duration(seconds: 1));
    for (final heat in [1, 2, 0]) {
      _screen.run(() => DeviceHeat.state.value = heat);
      _screen.pass(const Duration(seconds: 1));
    }
    expect(name.speeds, everyElement(inInclusiveRange(.6, 1.4)));
    name.stop();
  });

  test('beside a page that takes long to open they make no jump once it is there', () {
    // Its first frames are held back (steady_starts.dart), and with them the time these go by.
    for (final (platform, clock) in [
      (TargetPlatform.android, _card()),
      (TargetPlatform.android, _name()),
      (TargetPlatform.iOS, _name()),
      (TargetPlatform.iOS, SlowClock(const Duration(milliseconds: 1100))),
    ]) {
      real(platform, 120);
      final one = _Moving(clock);
      _screen.pass(const Duration(seconds: 1));
      _screen.run(() => _panel.value = const _Opening(90));
      _screen.pass(const Duration(milliseconds: 100));
      one.seen.clear();
      _screen.pass(const Duration(seconds: 2));
      expect(one.speeds, everyElement(lessThan(1.4)), reason: '$platform, ${clock.period}');
      one.stop();
      _screen.run(() => _panel.value = const SizedBox());
      _screen.pass(const Duration(seconds: 1));
    }
  });

  test('they go on when the screen is not known for a moment', () {
    real(TargetPlatform.android, 60);
    final card = _Moving(_card()), dots = _Moving(SlowClock(const Duration(milliseconds: 1100)));
    _screen.pass(const Duration(seconds: 1));
    _screen.unknown = true;
    _screen.pass(const Duration(milliseconds: 500));
    _screen.unknown = false;
    _screen.pass(const Duration(seconds: 1));
    for (final one in [card, dots]) {
      one.seen.clear();
    }
    _screen.pass(const Duration(seconds: 1));
    expect(card.seen.length, closeTo(60, 1));
    expect(dots.seen.length, closeTo(30, 1));
    for (final one in [card, dots]) {
      one.stop();
    }
  });
}
