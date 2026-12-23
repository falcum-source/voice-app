import 'package:destinova/ui/cursors.dart';
import 'package:destinova/ui/window_active.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_screen.dart';

final _screen = FakeScreen();

// The website's own binding, drawing on the fake screen.
class _Binding extends CursorBinding {
  _Binding() : super.timedBy(_screen.watch);

  @override
  TestPlatformDispatcher get platformDispatcher => _screen.platformDispatcher;
}

final _list = ScrollController(initialScrollOffset: 1000);

void main() {
  late final _Binding binding;
  final at = <double>[]; // where the list stood in each frame
  final view = _screen.platformDispatcher.implicitView!..devicePixelRatio = 1;
  setUpAll(() {
    _screen.run(() {
      binding = _Binding();
      runApp(Directionality(
        textDirection: TextDirection.ltr,
        child: ListView(controller: _list, itemExtent: 100, children: [for (var i = 0; i < 100; i++) Text('$i')]),
      ));
      binding.addPersistentFrameCallback((_) => at.add(_list.offset));
    });
    _screen.pass(const Duration(seconds: 1));
  });
  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.windows);
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    _screen.pass(const Duration(seconds: 1));
  });

  void turn(double by, {PointerDeviceKind kind = PointerDeviceKind.mouse}) => _screen.run(
    () => binding.handlePointerEvent(PointerScrollEvent(position: const Offset(50, 50), scrollDelta: Offset(0, by), kind: kind)),
  );

  /// How far the list went in each frame of the next second.
  List<double> moved() {
    var before = _list.offset;
    at.clear();
    _screen.pass(const Duration(seconds: 1));
    return [
      for (final now in at)
        () {
          final by = now - before;
          before = now;
          return by;
        }(),
    ];
  }

  test('a notch of the mouse wheel glides through on the website, all of it', () {
    for (final (platform, by) in [(TargetPlatform.windows, 100.0), (TargetPlatform.linux, -120.0)]) {
      debugDefaultTargetPlatformOverride = platform;
      final from = _list.offset;
      turn(by);
      expect(_list.offset, from);
      final steps = moved();
      expect(steps.first.abs(), greaterThan(5), reason: 'it sets off in the very next frame');
      expect(steps.length, inInclusiveRange(12, 20));
      expect(steps.every((step) => step * by > 0 && step.abs() < 30), isTrue, reason: '$steps');
      expect(_list.offset, closeTo(from + by, .001));
      expect(_screen.pass(const Duration(seconds: 1)), 0, reason: 'nothing drawn once it stands still');
    }
  });

  test('notches that come while it glides add up', () {
    final from = _list.offset;
    for (var i = 0; i < 10; i++) {
      turn(100);
      _screen.pass(const Duration(milliseconds: 50));
    }
    _screen.pass(const Duration(seconds: 2));
    expect(_list.offset, closeTo(from + 1000, .001));
  });

  // At once, as Flutter does it: all of it in the event itself.
  void direct(double by, {PointerDeviceKind kind = PointerDeviceKind.mouse, required String reason}) {
    final from = _list.offset;
    turn(by, kind: kind);
    expect(_list.offset, from + by, reason: reason);
    expect(moved(), everyElement(0), reason: reason);
    expect(_list.offset, from + by, reason: reason);
  }

  test('touchpads, small steps, Ctrl and other computers and phones go as they did', () {
    direct(100, kind: PointerDeviceKind.trackpad, reason: 'a touchpad');
    direct(10, reason: 'a touchpad in Firefox');
    direct(-33, reason: 'a wheel without notches');
    direct(100, kind: PointerDeviceKind.unknown, reason: 'scrolling with the middle button');
    for (final platform in [TargetPlatform.macOS, TargetPlatform.android, TargetPlatform.iOS]) {
      debugDefaultTargetPlatformOverride = platform;
      direct(-100, reason: '$platform');
    }
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;

    void key(KeyEvent event) => _screen.run(() => HardwareKeyboard.instance.handleKeyEvent(event));
    key(const KeyDownEvent(
      physicalKey: PhysicalKeyboardKey.controlLeft,
      logicalKey: LogicalKeyboardKey.controlLeft,
      timeStamp: Duration.zero,
    ));
    direct(100, reason: 'with Ctrl');
    key(const KeyUpEvent(
      physicalKey: PhysicalKeyboardKey.controlLeft,
      logicalKey: LogicalKeyboardKey.controlLeft,
      timeStamp: Duration.zero,
    ));

    _screen.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(_screen.platformDispatcher.clearAccessibilityFeaturesTestValue);
    direct(100, reason: 'with animations turned off on the computer');
  });

  test("a quick swipe on a touchpad in Firefox, which calls it a mouse, stays with the fingers", () {
    for (final (what, swipe) in [
      ('faster and faster, then slower', [3, 12, 28, 45, 62, 80, 80, 74, 58, 44, 30, 18, 9, 4, 1]),
      ('fast at once', [48, 95, 130, 120, 88, 61, 42, 20, 6]),
    ]) {
      final from = _list.offset;
      var went = 0.0;
      for (final by in swipe) {
        turn(by.toDouble());
        went += by;
        _screen.pass(const Duration(milliseconds: 17));
        // (Its first step alone can't be told from a notch.)
        expect(from + went - _list.offset, lessThan(what == 'fast at once' ? 45 : 1), reason: '$what: after $by');
      }
      _screen.pass(const Duration(seconds: 1));
      expect(_list.offset, closeTo(from + went, .001));
    }
    // A wheel after it glides, also when more notches come at once.
    final from = _list.offset;
    for (final by in [-100.0, -200.0, -100.0]) {
      final before = _list.offset;
      turn(by);
      expect(_list.offset, before);
      _screen.pass(const Duration(milliseconds: 50));
    }
    _screen.pass(const Duration(seconds: 2));
    expect(_list.offset, closeTo(from - 400, .001));
  });

  test('a notch counts as the browser says it, also on a screen that shows everything larger', () {
    view.devicePixelRatio = 2;
    addTearDown(() => view.devicePixelRatio = 1);
    _screen.pass(const Duration(seconds: 1));
    final from = _list.offset;
    turn(25); // 50 of the screen's pixels
    expect(moved().length, greaterThan(5));
    expect(_list.offset, closeTo(from + 25, .001));
  });

  test("what's left of a glide is dropped when a message is sent", () {
    turn(100);
    _screen.pass(const Duration(milliseconds: 50));
    _screen.run(PacedBinding.stopWheels);
    final from = _list.offset;
    expect(moved(), everyElement(0));
    expect(_list.offset, from);
  });
}
