// The background of the frosted glass look: the glows, kept as one picture on Android, and the faint noise over them.
import 'dart:ui' as ui;

import 'package:destinova/memory_trim.dart';
import 'package:destinova/ui/glow_picture.dart';
import 'package:destinova/ui/swipe_back.dart';
import 'package:destinova/ui/theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  final android = TargetPlatformVariant.only(TargetPlatform.android);
  final look = Appearance.instance;

  // The app's background with [home] on it, built again when the look changes, as main.dart does.
  Widget app({Widget home = const SizedBox(), GlobalKey<NavigatorState>? navigator}) => ListenableBuilder(
    listenable: look,
    builder: (_, _) => MaterialApp(
      navigatorKey: navigator,
      debugShowCheckedModeBanner: false,
      // ignore: prefer_const_constructors, a new one each time, or it isn't built again
      builder: (_, child) => AppBackground(child: child!),
      home: home,
    ),
  );

  // The engine draws the picture outside the test's own clock.
  Future<void> moment(WidgetTester tester) async {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pump();
  }

  // The background has stood still for long enough. On a busy machine the picture can take a while.
  Future<void> drawn(WidgetTester tester) async {
    await tester.pump(const Duration(milliseconds: 200));
    for (var i = 0; i < 100 && keptGlowPicture == null; i++) {
      await moment(tester);
    }
    await tester.pump();
  }

  Future<Uint8List> pixels(WidgetTester tester) async {
    final layer = tester.binding.renderViews.first.debugLayer! as OffsetLayer;
    final bytes = await tester.runAsync(() async {
      final image = await layer.toImage(Offset.zero & tester.view.physicalSize);
      final data = await image.toByteData();
      image.dispose();
      return data!.buffer.asUint8List();
    });
    return bytes!;
  }

  int difference(Uint8List a, Uint8List b) {
    expect(a.length, b.length);
    var most = 0;
    for (var i = 0; i < a.length; i++) {
      final d = (a[i] - b[i]).abs();
      if (d > most) most = d;
    }
    return most;
  }

  final asPicture = paints..drawImageRect();
  final oneByOne = paints..rect()..rect()..rect()..rect();

  void screen(WidgetTester tester, double width, double height, double ratio) {
    addTearDown(tester.view.reset);
    addTearDown(look.reset);
    tester.view.devicePixelRatio = ratio;
    tester.view.physicalSize = Size(width, height);
  }

  for (final (width, height, ratio) in [
    (411.0, 914.0, 1.0), (720.0, 1600.0, 2.0), (1080.0, 2400.0, 2.625), (1080.0, 2340.0, 3.0), (720.0, 1650.0, 1.7), (2340.0, 1080.0, 2.8125),
  ]) {
    testWidgets('the kept glows are the pixels they are drawn as, $width x $height at $ratio', (tester) async {
      screen(tester, width, height, ratio);
      look.setFrosted(true);
      // As every other platform draws them.
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      await tester.pumpWidget(app());
      await moment(tester);
      final plain = await pixels(tester);
      expect(find.byType(GlowPicture), findsNothing);
      debugDefaultTargetPlatformOverride = null;
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(app());
      await drawn(tester);
      final picture = keptGlowPicture!;
      expect((picture.width, picture.height), (width, height));
      expect(find.byType(GlowPicture), asPicture);
      expect(difference(await pixels(tester), plain), 0);
      await tester.pumpWidget(const SizedBox());
      expect(keptGlowPicture, isNull);
      expect(picture.debugDisposed, isTrue);
    });
  }

  testWidgets('a new colour or size is drawn at once, and kept again when it stands still', (tester) async {
    screen(tester, 540, 1170, 1.5);
    look.setFrosted(true);
    await tester.pumpWidget(app());
    await drawn(tester);
    var picture = keptGlowPicture!;
    final first = await pixels(tester);

    Future<void> changes(VoidCallback change, {bool still = true}) async {
      change();
      await tester.pump();
      expect(picture.debugDisposed, isTrue);
      expect(keptGlowPicture, isNull);
      expect(find.byType(GlowPicture), oneByOne);
      final now = await pixels(tester);
      await tester.pump(const Duration(milliseconds: 150));
      await moment(tester);
      expect(keptGlowPicture, isNull);
      if (!still) return;
      await tester.pump(const Duration(milliseconds: 60));
      await drawn(tester);
      expect(find.byType(GlowPicture), asPicture);
      picture = keptGlowPicture!;
      expect((picture.width, picture.height), (tester.view.physicalSize.width, tester.view.physicalSize.height));
      expect(difference(await pixels(tester), now), 0);
    }

    await changes(() => look.setAccent(const Color(0xFFFF3355)));
    // Dragging along the colours: none of them kept on the way.
    await changes(() => look.setAccent(const Color(0xFFFF5533)), still: false);
    await changes(() => look.setAccent(const Color(0xFFFF7711)), still: false);
    await changes(() => look.setSeason('christmas'));
    await changes(() => tester.view.physicalSize = const Size(1170, 540));
    await changes(() {
      tester.view.physicalSize = const Size(540, 1170);
      look.setSeason(null);
    });
    expect(difference(await pixels(tester), first), 0);

    // How see-through the panels are changes nothing behind them.
    look.setGlassLevel(1);
    await tester.pump();
    expect(keptGlowPicture, same(picture));
    expect(find.byType(GlowPicture), asPicture);

    look.setFrosted(false);
    await tester.pump();
    expect(find.byType(GlowPicture), findsNothing);
    expect(picture.debugDisposed, isTrue);
    expect(keptGlowPicture, isNull);
  }, variant: android);

  testWidgets('a chat sliding in shows the same picture and leaves it to the app', (tester) async {
    screen(tester, 540, 1170, 1.5);
    look.setFrosted(true);
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(app(navigator: navigator, home: const Scaffold(body: Text('home'))));
    await drawn(tester);
    final picture = keptGlowPicture!;
    navigator.currentState!.push(SwipeBackRoute<void>(builder: (_) => const Scaffold(body: Text('chat'))));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.byType(GlowPicture), findsNWidgets(2));
    expect(find.byType(GlowPicture).last, asPicture);
    await tester.pumpAndSettle();
    expect(find.byType(GlowPicture), findsOneWidget);
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(keptGlowPicture, same(picture));
    expect(find.byType(GlowPicture), asPicture);
  }, variant: android);

  testWidgets('a background that is not a whole number of pixels is drawn as it was', (tester) async {
    screen(tester, 540, 1170, 1.5);
    look.setFrosted(true);
    await tester.pumpWidget(MaterialApp(
      home: Center(child: SizedBox(width: 100.2, height: 200, child: AppBackground(child: Container()))),
    ));
    await tester.pump(const Duration(seconds: 1));
    await moment(tester);
    expect(keptGlowPicture, isNull);
    expect(find.byType(GlowPicture), oneByOne);
  }, variant: android);

  testWidgets('the kept glows go while the app is out of sight and come back with it', (tester) async {
    screen(tester, 540, 1170, 1.5);
    look.setFrosted(true);
    MemoryTrim.start();
    final lifecycle = tester.binding.handleAppLifecycleStateChanged;
    void away() => [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused].forEach(lifecycle);
    void back() => [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed].forEach(lifecycle);
    await tester.pumpWidget(app());
    await drawn(tester);
    var picture = keptGlowPicture!;

    // Short of memory with the app in front: it's on the screen, so it stays.
    tester.binding.handleMemoryPressure();
    await tester.pump();
    expect(keptGlowPicture, same(picture));

    away();
    await tester.pump(const Duration(seconds: 19));
    expect(keptGlowPicture, same(picture));
    await tester.pump(const Duration(seconds: 1));
    expect(picture.debugDisposed, isTrue);
    expect(keptGlowPicture, isNull);
    // Drawn once more, or the page as it was last drawn would still hold its memory.
    expect(find.byType(GlowPicture).evaluate().single.renderObject!.debugNeedsPaint, isFalse);
    expect(find.byType(GlowPicture), oneByOne);
    await tester.pump(const Duration(seconds: 1));
    await moment(tester);
    expect(keptGlowPicture, isNull);

    // Back, and left again before it was made: none is made out of sight.
    back();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    await moment(tester);
    expect(find.byType(GlowPicture), oneByOne);
    away();
    await tester.pump(const Duration(seconds: 1));
    await moment(tester);
    expect(keptGlowPicture, isNull);
    back();
    await tester.pump();
    await drawn(tester);
    expect(find.byType(GlowPicture), asPicture);
    picture = keptGlowPicture!;

    // Android says so each time the app is left.
    away();
    tester.binding.handleMemoryPressure();
    await tester.pump();
    expect(picture.debugDisposed, isTrue);
    expect(find.byType(GlowPicture).evaluate().single.renderObject!.debugNeedsPaint, isFalse);
    back();
    await tester.pump();
    await drawn(tester);
    expect(keptGlowPicture, isNotNull);
    await tester.pump(const Duration(minutes: 1)); // MemoryTrim's own minute after a warning
  }, variant: android);

  testWidgets('the grain lights a quarter, half and a quarter of the pixels by 0, 1 and 2 levels, without a pattern', (tester) async {
    await tester.runAsync(() async {
      final shader = (await ui.FragmentProgram.fromAsset('shaders/grain.frag')).fragmentShader();
      for (final (width, height, ratio) in [(1080, 2340, 2.8125), (720, 1600, 2.0)]) {
        final recorder = ui.PictureRecorder();
        Canvas(recorder)
          ..scale(ratio)
          ..drawRect(Offset.zero & Size(width / ratio, height / ratio), Paint()
            ..shader = shader
            ..blendMode = BlendMode.plus);
        final picture = recorder.endRecording();
        final image = await picture.toImage(width, height);
        picture.dispose();
        final pixels = (await image.toByteData())!.buffer.asUint8List();
        image.dispose();
        final levels = Uint8List(width * height);
        final counts = List.filled(256, 0);
        for (var i = 0; i < levels.length; i++) {
          counts[levels[i] = pixels[i * 4]]++;
        }
        expect(counts[0] + counts[1] + counts[2], levels.length);
        expect(counts[0] / levels.length, closeTo(.25, .005));
        expect(counts[1] / levels.length, closeTo(.5, .005));
        expect(counts[2] / levels.length, closeTo(.25, .005));
        // A pixel says nothing about the ones around it, or lines and blotches would show.
        for (final (dx, dy) in [(1, 0), (0, 1), (1, 1), (2, 0), (0, 2), (3, 1)]) {
          var sum = 0.0;
          var pairs = 0;
          for (var y = 0; y + dy < height; y++) {
            for (var x = 0; x + dx < width; x++) {
              sum += (levels[y * width + x] - 1) * (levels[(y + dy) * width + x + dx] - 1);
              pairs++;
            }
          }
          expect((sum / pairs / .5).abs(), lessThan(.01), reason: '$dx right and $dy down at $ratio');
        }
      }
      shader.dispose();
    });
  });
}
