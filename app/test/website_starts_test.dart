import 'dart:async';

import 'package:destinova/ui/cursors.dart';
import 'package:destinova/ui/swipe_back.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_screen.dart';

final _screen = FakeScreen();

// The website's own binding, drawing on the fake screen.
class _Binding extends CursorBinding {
  @override
  TestPlatformDispatcher get platformDispatcher => _screen.platformDispatcher;
}

class _Page extends StatefulWidget {
  const _Page(this.ms, {super.key});
  final int ms;
  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> {
  @override
  void initState() {
    super.initState();
    _screen.time.elapseBlocking(Duration(milliseconds: widget.ms));
  }

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

void main() {
  // (Android's phones have the slide in their browser too.)
  test('a page of the website slides in from the edge however long it took to build', () {
    const second = Duration(seconds: 1);
    final navigator = GlobalKey<NavigatorState>();
    GlobalKey? page;
    final shown = <int>[];
    _screen.run(() {
      _Binding().addPersistentFrameCallback((_) {
        final box = page?.currentContext?.findRenderObject() as RenderBox?;
        if (box == null) return;
        final view = _screen.platformDispatcher.implicitView!;
        final width = view.physicalSize.width / view.devicePixelRatio;
        shown.add((100 - box.localToGlobal(Offset.zero).dx / width * 100).round());
      });
      runApp(MaterialApp(navigatorKey: navigator, home: const SizedBox()));
    });
    _screen.pass(second);

    // How much of the page the first pictures show, in percent. (The frame that builds it shows nothing of it yet.)
    List<int> open(int build) {
      shown.clear();
      _screen.run(() {
        page = GlobalKey();
        unawaited(navigator.currentState!.push(SwipeBackRoute<void>(builder: (_) => _Page(build, key: page))));
      });
      _screen.pass(second);
      _screen.run(navigator.currentState!.pop);
      _screen.pass(second);
      return shown.skip(1).take(5).toList();
    }

    final usual = open(0);
    expect(usual.first, lessThan(30));
    for (final build in [0, 18, 45, 90]) {
      expect(open(build), usual, reason: '$build ms');
    }
    // Browsers don't say how fast the screen is, and Flutter takes 60 Hz: it's seen once something moved.
    _screen.hz = 144;
    _screen.run(() => _screen.platformDispatcher.implicitView!.display.refreshRate = 60);
    open(0);
    final faster = open(0);
    expect(faster.first, lessThan(15));
    for (final build in [18, 45, 90]) {
      expect(open(build), faster, reason: '$build ms on a faster screen');
    }
  });
}
