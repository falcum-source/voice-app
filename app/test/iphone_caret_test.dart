import 'package:destinova/ui/picture_pace.dart';
import 'package:destinova/ui/window_active.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_screen.dart';

const _second = Duration(seconds: 1);

final _screen = FakeScreen();

// The phones' own binding, drawing on the fake screen.
class _Binding extends PhoneBinding {
  @override
  TestPlatformDispatcher get platformDispatcher => _screen.platformDispatcher;
}

class _Spinner extends StatefulWidget {
  const _Spinner();
  @override
  State<_Spinner> createState() => _SpinnerState();
}

class _SpinnerState extends State<_Spinner> with SingleTickerProviderStateMixin {
  late final _turn = AnimationController(vsync: this, duration: _second)..repeat();

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RotationTransition(turns: _turn, child: const SizedBox(width: 20, height: 20));
}

/// A chat, as far as this goes: a list, a message box, and something that moves above them or not.
class _Chat extends StatelessWidget {
  _Chat(this.platform) : super(key: UniqueKey());
  final TargetPlatform platform;
  final focus = FocusNode();
  final text = TextEditingController();
  final scroll = ScrollController();
  final navigator = GlobalKey<NavigatorState>();
  final spinner = ValueNotifier(false);
  final muted = ValueNotifier(false);
  final size = ValueNotifier(20.0);

  @override
  Widget build(BuildContext context) => MaterialApp(
    navigatorKey: navigator,
    theme: ThemeData(platform: platform),
    home: Scaffold(
      body: Column(
        children: [
          ValueListenableBuilder(
            valueListenable: spinner,
            builder: (_, on, _) => on ? const _Spinner() : const SizedBox(height: 20),
          ),
          ValueListenableBuilder(
            valueListenable: size,
            builder: (_, size, _) => AnimatedContainer(duration: const Duration(milliseconds: 500), height: size),
          ),
          Expanded(
            child: ListView.builder(
              controller: scroll,
              itemExtent: 40,
              itemCount: 5000,
              itemBuilder: (_, i) => Text('$i'),
            ),
          ),
          ValueListenableBuilder(
            valueListenable: muted,
            builder: (_, muted, child) => TickerMode(enabled: !muted, child: child!),
            child: TextField(focusNode: focus, controller: text),
          ),
        ],
      ),
    ),
  );
}

void main() {
  late final _Binding binding;
  late _Chat chat;
  setUpAll(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    _screen.run(() => binding = _Binding());
  });

  void act(VoidCallback work) => _screen.run(work);
  EditableTextState box() =>
      (find.byType(EditableText).evaluate().single as StatefulElement).state as EditableTextState;

  // The chat with the keyboard in its message box, a while after it was opened.
  void open({TargetPlatform platform = TargetPlatform.iOS, int hz = 60}) {
    _screen.hz = hz;
    debugDefaultTargetPlatformOverride = platform;
    act(() {
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      runApp(chat = _Chat(platform));
    });
    _screen.pass(_second);
    act(chat.focus.requestFocus);
    _screen.pass(const Duration(seconds: 2));
    expect(chat.focus.hasFocus, isTrue);
  }

  // A moment at which the caret's next frame is held back: just after one was drawn, with no other asked for yet.
  void hold() {
    for (var i = 0; i < 1000; i++) {
      if (_screen.pass(const Duration(milliseconds: 1)) > 0 && !binding.hasScheduledFrame) return;
    }
    fail('the next frame of the caret is never held back');
  }

  tearDown(() {
    act(() => runApp(const SizedBox()));
    _screen.pass(const Duration(seconds: 2));
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
  });
  tearDownAll(() => debugDefaultTargetPlatformOverride = null);

  /// Just over one refresh of the screen.
  Duration refresh() => Duration(microseconds: 1000000 ~/ _screen.hz + 10);

  for (final hz in [60, 120]) {
    test('an idle message box draws 30 frames a second on a $hz Hz iPhone, with every step of the fade', () {
      open(hz: hz);
      expect(_screen.pass(const Duration(seconds: 10)), inInclusiveRange(290, 310));
      // Each step of two seconds, looked at whenever a frame was drawn.
      final seen = <double>[];
      final full = box().widget.cursorColor.a;
      for (var i = 0; i < 2000; i++) {
        if (_screen.pass(const Duration(milliseconds: 1)) == 0) continue;
        final alpha = box().renderEditable.cursorColor!.a;
        if (seen.isEmpty || (seen.last - alpha).abs() > .01) seen.add(alpha);
      }
      expect({for (final alpha in seen) (alpha / full * 4).round()}, {0, 1, 2, 3, 4});
      expect(seen.length, inInclusiveRange(15, 17), reason: '8 steps a second');
    });
  }

  test('names that slide and someone typing move in the same frames as the caret', () {
    for (final hz in [60, 120]) {
      open(hz: hz);
      void paint() => binding.ensureVisualUpdate();
      final moving = [
        SlowClock(const Duration(seconds: 4), effect: true),
        SlowClock(const Duration(milliseconds: 1100)),
      ];
      for (final clock in moving) {
        hold();
        act(() => clock.addListener(paint));
      }
      _screen.pass(_second);
      expect(_screen.pass(const Duration(seconds: 10)), inInclusiveRange(290, 310), reason: '$hz Hz');
      for (final clock in moving) {
        act(() => clock.removeListener(paint));
      }
    }
  });

  test('other things that move while the box has the keyboard get every frame', () {
    for (final hz in [60, 120]) {
      open(hz: hz);
      act(() => chat.spinner.value = true);
      _screen.pass(refresh());
      expect(_screen.pass(_second), closeTo(hz, 1), reason: 'a spinner');
      // The other way round: the box gets the keyboard while it turns.
      act(chat.focus.unfocus);
      _screen.pass(_second);
      act(chat.focus.requestFocus);
      _screen.pass(refresh());
      expect(_screen.pass(const Duration(seconds: 3)), closeTo(3 * hz, 1), reason: 'a spinner, there first');
      act(() => chat.spinner.value = false);
      _screen.pass(_second);

      hold();
      act(() => (chat.scroll.position as ScrollPositionWithSingleContext).goBallistic(6000));
      expect(_screen.pass(_second), closeTo(hz, 1), reason: 'a fling');
      _screen.pass(const Duration(seconds: 5));

      // Started by a frame of its own rather than by a touch.
      hold();
      act(() => chat.size.value = chat.size.value == 20 ? 60 : 20);
      expect(_screen.pass(const Duration(milliseconds: 400)), closeTo(hz * .4, 1), reason: 'a box growing');
      _screen.pass(_second);

      hold();
      act(() => chat.navigator.currentState!.push(MaterialPageRoute<void>(builder: (_) => const Scaffold())));
      expect(_screen.pass(const Duration(milliseconds: 300)), closeTo(hz * .3, 1), reason: 'a page opening');
      _screen.pass(_second);
      act(() => chat.navigator.currentState!.pop());
      expect(_screen.pass(const Duration(milliseconds: 300)), closeTo(hz * .3, 1), reason: 'and closing');
      _screen.pass(_second);
    }
  });

  test('a frame held back comes at once for a touch, a key, a new size, another focus and coming back to the app', () {
    open();
    // The list dragged by a finger, one move between two frames.
    final finger = TestPointer();
    final list = _screen.platformDispatcher.implicitView!.physicalSize.center(Offset.zero) /
        _screen.platformDispatcher.implicitView!.devicePixelRatio;
    act(() => binding.handlePointerEvent(finger.down(list)));
    act(() => binding.handlePointerEvent(finger.move(list - const Offset(0, 40))));
    _screen.pass(refresh());
    for (var i = 1; i < 10; i++) {
      hold();
      final before = chat.scroll.offset;
      act(() => binding.handlePointerEvent(finger.move(list - Offset(0, 40 + 5.0 * i))));
      expect(chat.scroll.offset, greaterThan(before));
      expect(_screen.pass(refresh()), 1);
    }
    act(() => binding.handlePointerEvent(finger.up()));
    _screen.pass(const Duration(seconds: 2));
    expect(chat.focus.hasFocus, isTrue);

    hold();
    act(() => chat.text.value = const TextEditingValue(text: 'a', selection: TextSelection.collapsed(offset: 1)));
    expect(_screen.pass(refresh()), 1);
    expect(find.text('a').evaluate(), isNotEmpty);

    hold();
    act(() => _screen.platformDispatcher.implicitView!.physicalSize = const Size(900, 1800));
    expect(_screen.pass(refresh()), 1);
    act(_screen.platformDispatcher.implicitView!.resetPhysicalSize);

    hold();
    act(chat.focus.unfocus);
    expect(_screen.pass(refresh()), 1);
    expect(_screen.pass(_second), lessThan(60));
    expect(_screen.pass(_second), 0, reason: 'nothing moves without the keyboard');
    act(chat.focus.requestFocus);
    expect(_screen.pass(refresh()), 1);
    _screen.pass(_second);

    hold();
    act(() {
      for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
        binding.handleAppLifecycleStateChanged(state);
      }
    });
    expect(_screen.pass(const Duration(seconds: 3)), 0);
    act(() {
      for (final state in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
        binding.handleAppLifecycleStateChanged(state);
      }
    });
    expect(_screen.pass(refresh()), 1);
    expect(_screen.pass(const Duration(seconds: 2)), inInclusiveRange(55, 65), reason: 'and the caret blinks on');
  });

  test('typing shows each letter at the next refresh, whenever it is typed', () {
    for (final hz in [60, 120]) {
      open(hz: hz);
      for (var i = 0; i < 60; i++) {
        _screen.pass(Duration(milliseconds: 20 + 7 * i % 90, microseconds: 130 * i % 1000));
        final typed = 'a' * (i % 20 + 1);
        act(() => chat.text.value = TextEditingValue(
          text: typed,
          selection: TextSelection.collapsed(offset: typed.length),
        ));
        expect(_screen.pass(refresh()), inInclusiveRange(1, 2), reason: 'letter $i');
        expect(box().renderEditable.text!.toPlainText(), typed);
      }
    }
  });

  test('a GIF keeps its own speed beside the caret, and the caret its fade', () {
    int pictures() {
      final picture = MovingPicture(const [Duration(milliseconds: 100)]);
      final shown = ShownPicture(_screen, picture, DueFrames(picture, binding))..pass(_second);
      final (frames, pictures) = shown.pass(const Duration(seconds: 10));
      shown.close();
      expect(frames, lessThan(420));
      return pictures;
    }

    open();
    final beside = pictures();
    act(chat.focus.unfocus);
    _screen.pass(_second);
    expect(beside, closeTo(pictures(), 1));
  });

  test('with the caret standing still in the box, a lone animation gets every frame', () {
    open();
    act(() => chat.spinner.value = true);
    // Nothing of the box moves.
    act(() => chat.muted.value = true);
    _screen.pass(const Duration(milliseconds: 100));
    expect(chat.focus.hasFocus, isTrue);
    expect(_screen.pass(_second), closeTo(60, 1), reason: 'behind another page');
    act(() => chat.muted.value = false);

    act(() => chat.text.value = const TextEditingValue(
      text: 'hello',
      selection: TextSelection(baseOffset: 0, extentOffset: 5),
    ));
    _screen.pass(const Duration(milliseconds: 100));
    expect(_screen.pass(_second), closeTo(60, 1), reason: 'text selected');
    act(() => chat.text.selection = const TextSelection.collapsed(offset: 5));
    _screen.pass(const Duration(milliseconds: 100));

    act(() => box().updateFloatingCursor(
      RawFloatingCursorPoint(state: FloatingCursorDragState.Start, offset: Offset.zero),
    ));
    _screen.pass(const Duration(milliseconds: 100));
    expect(box().renderEditable.floatingCursorOn, isTrue);
    expect(_screen.pass(_second), closeTo(60, 1), reason: 'the caret being dragged');
    act(() => box().updateFloatingCursor(RawFloatingCursorPoint(state: FloatingCursorDragState.End)));
    expect(_screen.pass(_second), closeTo(60, 1));
  });

  test('Android draws as it did: its caret blinks without a fade', () {
    open(platform: TargetPlatform.android);
    expect(_screen.pass(const Duration(seconds: 10)), inInclusiveRange(19, 21));
    act(() => chat.spinner.value = true);
    _screen.pass(refresh());
    expect(_screen.pass(_second), closeTo(60, 1));
  });
}
