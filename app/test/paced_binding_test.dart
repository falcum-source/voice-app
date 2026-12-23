import 'package:destinova/desktop.dart';
import 'package:destinova/ui/window_active.dart';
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
      ],
    ),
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
}
