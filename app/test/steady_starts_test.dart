import 'dart:async';

import 'package:destinova/ui/picture_pace.dart';
import 'package:destinova/ui/swipe_back.dart';
import 'package:destinova/ui/theme.dart';
import 'package:destinova/ui/window_active.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_screen.dart';

const _second = Duration(seconds: 1);

final _screen = FakeScreen(hz: 120);

// The phones' own binding, drawing on the fake screen.
class _Binding extends PhoneBinding {
  @override
  TestPlatformDispatcher get platformDispatcher => _screen.platformDispatcher;
}

/// A page as wide as the screen, or a panel, that takes a while to build the first time.
class _Slow extends StatefulWidget {
  const _Slow({super.key, this.ms = 0});
  final int ms;
  @override
  State<_Slow> createState() => _SlowState();
}

class _SlowState extends State<_Slow> {
  @override
  void initState() {
    super.initState();
    _screen.time.elapseBlocking(Duration(milliseconds: widget.ms));
  }

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

/// What each picture on the way showed (in percent of it), when the first came and when it was there, in ms.
typedef _Way = ({List<int> steps, int first, int there});

void main() {
  late final _Binding binding;
  final navigator = GlobalKey<NavigatorState>();
  final panel = ValueNotifier<Widget>(const SizedBox());
  final moving = ValueNotifier(false);
  var each = Duration.zero; // what every frame costs
  double Function()? look;
  final seen = <(Duration, double)>[];

  void act(VoidCallback work) => _screen.run(work);

  setUpAll(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    act(() {
      binding = _Binding();
      binding.addPersistentFrameCallback((_) {
        _screen.time.elapseBlocking(each);
        if (look case final look?) seen.add((_screen.time.elapsed, look()));
      });
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      runApp(MaterialApp(
        navigatorKey: navigator,
        scrollBehavior: const AppScrollBehavior(),
        home: Scaffold(
          body: Stack(
            children: [
              ValueListenableBuilder(
                valueListenable: moving,
                builder: (_, on, _) => on ? const CircularProgressIndicator() : const SizedBox(),
              ),
              ValueListenableBuilder(valueListenable: panel, builder: (_, panel, _) => panel),
            ],
          ),
        ),
      ));
    });
    _screen.pass(_second);
  });
  tearDown(() {
    each = Duration.zero;
    look = null;
    _screen.stampsDue = false;
    _screen.drawing = () => Duration.zero;
    act(() {
      Appearance.instance.frosted = false;
      moving.value = false;
      panel.value = const SizedBox();
      navigator.currentState!.popUntil((route) => route.isFirst);
    });
    _screen.pass(const Duration(seconds: 2));
  });
  tearDownAll(() => debugDefaultTargetPlatformOverride = null);

  double left(GlobalKey page) {
    final box = page.currentContext?.findRenderObject() as RenderBox?;
    final view = _screen.platformDispatcher.implicitView!;
    if (box == null || !box.hasSize) return 0;
    return 1 - box.localToGlobal(Offset.zero).dx * view.devicePixelRatio / view.physicalSize.width;
  }

  /// Does [start] and follows what [shown] says (0 to 1) until it's there.
  _Way follow(VoidCallback start, double Function() shown) {
    seen.clear();
    look = shown;
    final from = _screen.time.elapsed;
    act(start);
    _screen.pass(const Duration(seconds: 3));
    look = null;
    // The first frame only builds a page: Flutter doesn't show it before the next.
    final way = seen.skip(1).toList();
    final end = way.indexWhere((frame) => frame.$2 > .9999);
    expect(end, isNonNegative);
    return (
      steps: [for (final (_, at) in way.take(end + 1)) (at * 100).round()],
      first: (way.first.$1 - from).inMilliseconds,
      there: (way[end].$1 - from).inMilliseconds,
    );
  }

  _Way open({int build = 0, int draw = 0}) {
    final page = GlobalKey();
    var drawn = false;
    _screen.drawing = () {
      if (drawn || left(page) <= 0) return Duration.zero;
      drawn = true;
      return Duration(milliseconds: draw);
    };
    final way = follow(
      () => unawaited(navigator.currentState!.push(SwipeBackRoute<void>(builder: (_) => _Slow(key: page, ms: build)))),
      () => left(page),
    );
    return way;
  }

  /// Closes a page; the frame that starts it (which can have the page under it to make again) takes [ms].
  _Way close(int ms) {
    final page = GlobalKey();
    act(() => unawaited(navigator.currentState!.push(SwipeBackRoute<void>(builder: (_) => _Slow(key: page)))));
    _screen.pass(_second);
    var frames = 0;
    return follow(navigator.currentState!.pop, () {
      if (frames++ == 0) _screen.time.elapseBlocking(Duration(milliseconds: ms));
      return page.currentContext == null ? 1 : 1 - left(page);
    });
  }

  // How long the slide lasts by itself.
  final length = SwipeBackRoute<void>(builder: (_) => const SizedBox()).transitionDuration.inMilliseconds;

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    for (final hz in [120, 60]) {
      test('a page slides in from the edge however long it took to build or to draw ($hz Hz, ${platform.name})', () {
        debugDefaultTargetPlatformOverride = platform;
        addTearDown(() => debugDefaultTargetPlatformOverride = TargetPlatform.android);
        _screen.hz = hz;
        final step = Duration.millisecondsPerSecond / hz;
        final usual = open();
        act(navigator.currentState!.pop);
        _screen.pass(_second);
        expect(usual.steps.first, lessThan(hz == 120 ? 15 : 30));
        expect(usual.there, inInclusiveRange(length, length + 3 * step));
        for (final due in [false, true]) {
          _screen.stampsDue = due;
          for (final (other, glass) in [(false, false), (true, false), (false, true)]) {
            act(() {
              Appearance.instance.frosted = glass;
              moving.value = other;
            });
            _screen.pass(_second);
            for (final (build, draw) in [(0, 0), (18, 0), (25, 0), (45, 0), (90, 0), (18, 30), (45, 30)]) {
              // (With the time it was due at, a frame that waited for the drawing isn't told that it's late.)
              if (due && draw > 0) continue;
              final way = open(build: build, draw: draw);
              final reason = 'build $build, draw $draw, due $due, something else moving $other, glass $glass';
              expect(way.steps, usual.steps, reason: reason);
              // At the first refresh after it was built, and there as much later as its first frames were late.
              expect(way.first, lessThanOrEqualTo(build + 2 * step + 1), reason: reason);
              expect(way.there, inInclusiveRange(length - step, usual.there + build + draw + step), reason: reason);
              act(navigator.currentState!.pop);
              _screen.pass(_second);
            }
          }
        }
      });
    }
  }

  test('closing one starts from where it is, too', () {
    for (final hz in [120, 60]) {
      _screen.hz = hz;
      final usual = close(0).steps;
      expect(usual.first, lessThan(20));
      for (final ms in [18, 45, 90]) {
        expect(close(ms).steps, usual, reason: '$hz Hz, $ms ms');
      }
    }
  });

  test('a panel that starts to move in the frame that builds it does so from its beginning', () {
    for (final hz in [120, 60]) {
      _screen.hz = hz;
      _Way show(int build) {
        final key = GlobalKey();
        final way = follow(
          () => panel.value = SizedBox(
            width: 100,
            height: 100,
            child: PanelEntrance(key: UniqueKey(), child: _Slow(key: key, ms: build)),
          ),
          () => switch (key.currentContext?.findAncestorWidgetOfExactType<Opacity>()) {
            final Opacity fade => fade.opacity,
            null => 0,
          },
        );
        act(() => panel.value = const SizedBox());
        _screen.pass(_second);
        return way;
      }

      final usual = show(0).steps;
      expect(usual.first, lessThan(40));
      expect(show(45).steps, usual);
      expect(show(90).steps, usual);
    }
  });

  test('sheets, dialogs and menus open from their beginning', () {
    BuildContext context() => navigator.currentState!.overlay!.context;
    // How far one is in: a sheet from the bottom, the others by how much they've faded in.
    double up(GlobalKey key) {
      final box = key.currentContext?.findRenderObject() as RenderBox?;
      final view = _screen.platformDispatcher.implicitView!;
      if (box == null || !box.hasSize) return 0;
      return (view.physicalSize.height / view.devicePixelRatio - box.localToGlobal(Offset.zero).dy) / 300;
    }

    double faded(GlobalKey key) =>
        key.currentContext?.findAncestorWidgetOfExactType<FadeTransition>()?.opacity.value ?? 0;
    for (final hz in [120, 60]) {
      _screen.hz = hz;
      for (final (name, shown, show) in <(String, double Function(GlobalKey), void Function(Widget))>[
        (
          'sheet',
          up,
          (child) => showModalBottomSheet<void>(
            context: context(),
            sheetAnimationStyle: sheetMotion(navigator.currentContext!),
            builder: (_) => SizedBox(height: 300, child: child),
          ),
        ),
        ('dialog', faded, (child) => showAppDialog<void>(context: navigator.currentContext!, builder: (_) => child)),
        (
          'menu',
          faded,
          (child) => showMenu<int>(
            context: navigator.currentContext!,
            popUpAnimationStyle: popupMotion(navigator.currentContext!),
            position: RelativeRect.fill,
            items: [PopupMenuItem(child: SizedBox(width: 100, height: 100, child: child))],
          ),
        ),
      ]) {
        List<int> steps(int build) {
          final key = GlobalKey();
          final way = follow(() => show(_Slow(key: key, ms: build)), () => shown(key));
          act(navigator.currentState!.pop);
          _screen.pass(_second);
          return way.steps;
        }

        final usual = steps(0);
        expect(usual.where((step) => step > 0).first, lessThan(45), reason: name);
        expect(usual.length, greaterThan(5), reason: name);
        for (final build in [25, 45, 90]) {
          expect(steps(build), usual, reason: '$name, $hz Hz, build $build');
        }
      }
    }
  });

  test('a very long wait holds an animation back by 200 ms at most', () {
    _screen.hz = 120;
    final usual = open().there;
    act(navigator.currentState!.pop);
    _screen.pass(_second);
    final way = open(build: 230);
    expect(way.there, inInclusiveRange(usual + 190, usual + 210));
    act(navigator.currentState!.pop);
    _screen.pass(_second);
    // Longer than the slide and those together: it's there at once, as always.
    expect(open(build: 600).there, lessThan(620));
  });

  test('a late frame further on moves the page on by the time that passed', () {
    _screen.hz = 120;
    final usual = open();
    act(navigator.currentState!.pop);
    _screen.pass(_second);
    final page = GlobalKey();
    var frame = 0;
    final way = follow(
      () => unawaited(navigator.currentState!.push(SwipeBackRoute<void>(builder: (_) => _Slow(key: page)))),
      () {
        if (++frame == 8) _screen.time.elapseBlocking(const Duration(milliseconds: 40));
        return left(page);
      },
    );
    expect(way.steps.take(7), usual.steps.take(7));
    expect(way.steps[7], usual.steps[10], reason: 'three refreshes went by without a frame');
    expect(way.there, closeTo(usual.there, 9));
  });

  test('a list let go of glides as far in the same time, however long its rows take to make', () {
    // Where the list is at each refresh of the screen after a finger let go of it; null where none was drawn.
    List<double?> glide(int ms) {
      final list = ScrollController();
      act(() => panel.value = ListView.builder(
        key: UniqueKey(),
        controller: list,
        itemCount: 2000,
        itemBuilder: (_, i) => SizedBox(height: 40.0 + i * 37 % 160, child: _Slow(ms: ms)),
      ));
      _screen.pass(_second);
      final refresh = Duration.microsecondsPerSecond ~/ _screen.hz;
      final at = <double?>[];
      int? first;
      list.addListener(() {
        final now = _screen.time.elapsed.inMicroseconds ~/ refresh, n = now - (first ??= now);
        while (at.length < n) {
          at.add(null);
        }
        at.add(list.offset);
      });
      act(() {
        list.position.drag(DragStartDetails(), () {}).end(DragEndDetails(
          velocity: const Velocity(pixelsPerSecond: Offset(0, -3000)),
          primaryVelocity: -3000,
        ));
      });
      _screen.pass(const Duration(seconds: 4));
      act(() => panel.value = const SizedBox());
      _screen.pass(_second);
      act(list.dispose);
      return at;
    }

    for (final hz in [120, 60]) {
      _screen.hz = hz;
      final usual = glide(0), slow = glide(35);
      expect(usual, everyElement(isNotNull));
      expect(slow.take(hz ~/ 2).where((at) => at == null).length, greaterThan(5), reason: 'frames came late');
      for (final (n, at) in slow.indexed) {
        if (at != null && n < usual.length) expect(at, closeTo(usual[n]!, 2), reason: '$hz Hz, refresh $n');
      }
    }
  });

  test('a phone that is slow at every frame keeps the length of its animations, with GIFs moving beside them', () {
    for (final (hz, ms) in [(60, 20), (60, 29), (120, 10), (120, 17)]) {
      for (final gif in [0, 33, 50, 100]) {
        _screen.hz = hz;
        each = Duration(milliseconds: ms);
        ShownPicture? shown;
        if (gif > 0) {
          final picture = MovingPicture([Duration(milliseconds: gif)]);
          shown = ShownPicture(_screen, picture, DueFrames(picture, binding));
          _screen.pass(_second);
        }
        for (var i = 0; i < 4; i++) {
          final way = open();
          // Its length and the frames around it, as without any of this. Only the first time it can't know yet.
          final usual = length + 2 * ms + 1000 ~/ hz;
          expect(
            way.there,
            lessThanOrEqualTo(usual + (i == 0 ? 40 : 0)),
            reason: '$hz Hz, $ms ms a frame, a GIF of $gif ms, page $i',
          );
          act(navigator.currentState!.pop);
          _screen.pass(_second);
        }
        shown?.close();
      }
    }
  });

  test('a screen that isn’t as fast as Flutter was told, or faster, shows every step of its own', () {
    for (final (told, hz) in [(120, 60), (60, 120)]) {
      _screen.hz = hz;
      final usual = open().steps;
      act(navigator.currentState!.pop);
      _screen.pass(_second);
      act(() => _screen.platformDispatcher.implicitView!.display.refreshRate = told.toDouble());
      // Seen once things move.
      open();
      act(navigator.currentState!.pop);
      _screen.pass(_second);
      for (final build in [0, 45, 90]) {
        expect(open(build: build).steps, usual, reason: 'told $told, really $hz, build $build');
        act(navigator.currentState!.pop);
        _screen.pass(_second);
      }
    }
  });

  test('with animations turned off on the phone nothing is held back', () {
    _screen.hz = 120;
    act(() => _screen.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
      disableAnimations: true,
    ));
    addTearDown(() => act(_screen.platformDispatcher.clearAccessibilityFeaturesTestValue));
    expect(open(build: 45).steps, [100]);
  });
}
