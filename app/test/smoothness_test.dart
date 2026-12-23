import 'dart:async';
import 'dart:io' show sleep;
import 'dart:math';
import 'dart:ui' show FrameTiming;

import 'package:destinova/frame_pace.dart';
import 'package:destinova/perf_context.dart';
import 'package:destinova/ui/swipe_back.dart';
import 'package:destinova/ui/window_active.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_screen.dart';

/// Something that moves for [ms] on a screen of [hz], as Flutter tells of it afterwards: [work] says how long the app's
/// thread was busy with something else before frame i, how long the app worked on it and how long it was drawn.
class _Moving {
  _Moving(this.pace);
  final FramePace pace;
  int _number = 0;
  double _at = 0; // ms

  void play(int hz, double ms, [FrameWork Function(int i) work = _quick, Object? what]) {
    final refresh = 1000 / hz, until = _at + ms;
    for (var i = 0; _at < until; i++) {
      final cost = work(i);
      _frame(cost, goesOn: true, what: what);
      // The next one starts at the first refresh after the thread is free.
      _at = max(_at + refresh, ((_at + cost.wait + cost.app) / refresh).ceil() * refresh);
    }
    _frame(_quick(0), goesOn: false);
    _at += 1000;
  }

  static FrameWork _quick(int i) => (wait: 0, app: 1.2, drawing: 1.8);

  void _frame(FrameWork cost, {required bool goesOn, Object? what}) {
    final number = _number += 1;
    int us(double ms) => (ms * 1000).round();
    final start = _at + cost.wait, made = start + cost.app;
    pace
      ..note(number, goesOn: goesOn, at: DateTime(2026).add(Duration(microseconds: us(_at))), what: what)
      ..add(
        FrameTiming(
          vsyncStart: us(_at),
          buildStart: us(start),
          buildFinish: us(made),
          rasterStart: us(made),
          rasterFinish: us(made + cost.drawing),
          rasterFinishWallTime: us(made + cost.drawing),
          frameNumber: number,
        ),
      );
  }
}

class ProfileView extends StatefulWidget {
  const ProfileView(this.ms, {super.key});
  final int ms;
  @override
  State<ProfileView> createState() => _ProfileViewState();
}

class _ProfileViewState extends State<ProfileView> {
  @override
  void initState() {
    super.initState();
    _screen.time.elapseBlocking(Duration(milliseconds: widget.ms));
  }

  @override
  Widget build(BuildContext context) => const Scaffold(body: Text('profile'));
}

final _screen = FakeScreen(hz: 120);

class _Binding extends PhoneBinding {
  @override
  TestPlatformDispatcher get platformDispatcher => _screen.platformDispatcher;
}

void main() {
  group('counting', () {
    final pace = FramePace();
    late _Moving moving;
    setUp(() {
      pace.reset();
      moving = _Moving(pace);
    });

    test('a page that slides at every refresh missed nothing', () {
      moving.play(120, 265);
      final s = pace.take(says: 120)!;
      expect(s.hz, closeTo(120, .1));
      expect((s.missed, s.stoodMs), (0, 0));
      expect(s.movedMs, closeTo(265, 9));
      expect(s.longestMs, closeTo(8.3, .1));
      expect(pace.longest, isEmpty);
      expect(pace.take(says: 120), isNull, reason: 'nothing moved since');
    });

    test('a page that took 45 ms to build missed five pictures, and it says what for', () {
      moving.play(120, 265, (i) => (wait: 0, app: i == 0 ? 45 : 1.2, drawing: 1.8), 'opening ProfileView (page)');
      final s = pace.take(says: 120)!;
      expect(s.missed, 5);
      expect(s.longestMs, closeTo(50, .1));
      expect(s.stoodMs, closeTo(41.7, .1));
      final still = pace.longest.single;
      expect((still.missed, still.what), (5, 'opening ProfileView (page)'));
      expect(still.before.app, 45, reason: 'the frame before the late one took the time');
      expect(still.frame.app, 1.2);
    });

    test('other work before every sixth frame counts, though each frame itself is quick', () {
      moving.play(120, 265, (i) => (wait: i % 6 == 5 ? 12 : 0, app: 1.2, drawing: 1.8));
      expect(pace.longestWait, 12);
      final s = pace.take(says: 120)!;
      expect(s.missed, 4);
      expect(s.stoodPerSecond, closeTo(125, 5));
      expect(pace.longestWait, 0);
    });

    test('a screen that runs at 60 while the phone says 120 missed nothing', () {
      moving.play(60, 265, (_) => (wait: 0, app: 9, drawing: 1.8));
      final s = pace.take(says: 120)!;
      expect(s.hz, closeTo(60, .1));
      expect(s.missed, 0);
      // Too little moved to see it again: what was seen before counts, not what the phone says.
      moving.play(60, 60);
      expect(pace.take(says: 120)!.missed, 0);
    });

    test('a frame that nobody asked for at once is not late, nor one after a frame that was never drawn', () {
      moving
        ..play(120, 100)
        ..play(120, 100); // a second later
      expect(pace.take(says: 120)!.missed, 0);
      moving.play(120, 50);
      pace.note(1000, goesOn: true, at: DateTime(2026));
      moving
        .._number = 1000
        ..play(120, 50);
      expect(pace.take(says: 120)!.missed, 0);
    });

    test('the ten longest are kept, the longest first', () {
      for (var i = 0; i < 25; i++) {
        moving.play(120, 265, (frame) => (wait: 0, app: frame == 3 ? 10.0 + (i * 7) % 25 * 8.4 : 1, drawing: 1));
        pace.take(says: 120);
      }
      final ms = [for (final still in pace.longest) still.ms.round()];
      expect(ms, hasLength(FramePace.kept));
      expect(ms.first, greaterThan(200));
      expect(ms, [...ms]..sort((a, b) => b.compareTo(a)));
      expect(ms.last, greaterThan(120));
    });
  });

  group('while the app runs', () {
    final collector = PerfContextCollector.instance;
    final navigator = GlobalKey<NavigatorState>();
    const second = Duration(seconds: 1);

    setUpAll(() {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      PerfContextCollector.where = () => 'server Home, #general';
      _screen.run(() {
        _Binding().handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        runApp(MaterialApp(
          navigatorKey: navigator,
          navigatorObservers: [OpeningsObserver()],
          home: const Scaffold(body: Text('home')),
        ));
      });
      _screen.pass(second);
    });
    tearDownAll(() {
      debugDefaultTargetPlatformOverride = null;
      PerfContextCollector.where = null;
    });
    setUp(() => _screen.run(collector.start));
    tearDown(() {
      collector
        ..recording = false
        ..stop();
      _screen.run(() => navigator.currentState!.popUntil((route) => route.isFirst));
      _screen.pass(second);
    });

    void open(int ms) => _screen.run(() {
      unawaited(navigator.currentState!.push(SwipeBackRoute<void>(builder: (_) => ProfileView(ms))));
    });

    test('a recording says which page opened late, and which closed', () {
      collector.recording = true;
      open(45);
      _screen.pass(second);
      final c = collector.take();
      expect(c.smoothness!.missed, 4, reason: 'the next frame starts once the thread is free, for the refresh before');
      expect(c.smoothness!.hz, closeTo(120, 1));
      expect(collector.pace.longest.single.what, 'opening ProfileView (page)');
      expect(collector.pace.longest.single.before.app, 45);
      expect(c.stall, startsWith('Slow frame: 45 ms (app 45 ms'));
      expect(c.longStall, isFalse);

      var frames = 0;
      _screen.drawing = () => Duration(milliseconds: frames++ == 0 ? 60 : 1);
      addTearDown(() => _screen.drawing = () => Duration.zero);
      _screen.run(navigator.currentState!.pop);
      _screen.pass(second);
      expect(collector.take().smoothness!.missed, greaterThan(4));
      expect(collector.pace.longest.first.what, 'closing ProfileView (page)');
    });

    test('one that froze the app for longer than a second is named, too', () {
      collector.recording = true;
      _screen.run(() {
        unawaited(navigator.currentState!.push(SwipeBackRoute<void>(builder: (_) {
          sleep(const Duration(milliseconds: 1100)); // (how long ago it was is counted in real time)
          return const ProfileView(1100);
        })));
      });
      _screen.pass(const Duration(seconds: 3));
      collector.take();
      expect(collector.pace.longest.first.ms, greaterThan(1000));
      expect(collector.pace.longest.first.what, 'opening ProfileView (page)');
    });

    test('sheets, dialogs and menus have a name, or else their kind', () {
      collector.recording = true;
      final context = navigator.currentContext!;
      for (final (show, name) in <(void Function(), String)>[
        (
          () => showModalBottomSheet<void>(context: context, builder: (_) => const ProfileView(45)),
          'opening ProfileView (sheet)',
        ),
        (
          () => showDialog<void>(context: context, builder: (_) => const ProfileView(55)),
          'opening ProfileView (dialog)',
        ),
        (
          () => showMenu<int>(
            context: context,
            position: RelativeRect.fill,
            items: [
              PopupMenuItem(
                child: Builder(
                  builder: (_) {
                    _screen.time.elapseBlocking(const Duration(milliseconds: 70));
                    return const Text('Copy');
                  },
                ),
              ),
            ],
          ),
          'opening a menu',
        ),
      ]) {
        _screen.run(show);
        _screen.pass(second);
        collector.take();
        expect(collector.pace.longest.first.what, name);
        _screen.run(navigator.currentState!.pop);
        _screen.pass(second);
      }
    });

    test('without a recording no frame is noted, and one that stopped notes no more', () {
      int frames() {
        open(45);
        return _screen.pass(second);
      }

      final kept = [...collector.pace.longest];
      final usual = frames();
      final c = collector.take();
      expect((c.smoothness, c.longestWaitMs), (null, null));
      expect(c.worstFrameMs, 45, reason: 'what the page shows without one is as it was');
      expect(collector.pace.longest, kept);

      collector.recording = true;
      expect(frames(), usual, reason: 'it asks for no frame of its own');
      expect(collector.take().smoothness, isNotNull);
      collector.recording = false;
      frames();
      expect(collector.take().smoothness, isNull);
      expect(collector.pace.longest, hasLength(1), reason: 'kept for the report');
    });

    test('while something moves the screen is not looked through, but never twice in a row', () {
      collector
        ..recording = true
        ..take();
      open(0);
      _screen.pass(const Duration(milliseconds: 100));
      final moving = collector.take();
      expect(moving.walkMs, isNull);
      expect(moving.onScreen, isNot(contains('ProfileView')), reason: 'as it was before');
      expect(moving.elements, greaterThan(10));
      _screen.pass(const Duration(milliseconds: 20));
      final next = collector.take();
      expect(next.walkMs, isNotNull);
      expect(next.onScreen, contains('ProfileView'));
    });

    test('on a phone that is slow at every frame, short stops are nothing special', () {
      collector.recording = true;
      _screen.drawing = () => const Duration(milliseconds: 34);
      addTearDown(() => _screen.drawing = () => Duration.zero);
      open(0);
      _screen.pass(second);
      final c = collector.take();
      expect(c.worstFrameMs, greaterThan(PerfContextCollector.stallMs));
      expect(c.stall, isNull);
    });
  });
}
