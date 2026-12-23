import 'dart:math';

import 'package:destinova/avatars.dart';
import 'package:destinova/ui/chat_preview.dart';
import 'package:destinova/ui/small_picture.dart';
import 'package:destinova/ui/theme.dart';
import 'package:destinova/ui/window_active.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart' show MaterialApp;

/// Twelve frames of 100 ms, frame n in red n * 20. [size]: padded to this many bytes, as a big clip is.
Uint8List _gif(int seed, {int size = 0}) {
  final clip = img.Image(width: 64, height: 64)..frameDuration = 100;
  img.fill(clip, color: img.ColorRgb8(0, seed, 0));
  for (var i = 1; i < 12; i++) {
    clip.addFrame(img.Image(width: 64, height: 64)..frameDuration = 100);
    img.fill(clip.frames.last, color: img.ColorRgb8(i * 20, seed, 0));
  }
  final gif = img.encodeGif(clip);
  return Uint8List(max(size, gif.length))..setAll(0, gif);
}

void main() {
  final cache = TestWidgetsFlutterBinding.ensureInitialized().imageCache;
  final apps = const TargetPlatformVariant({TargetPlatform.windows, TargetPlatform.android, TargetPlatform.iOS});
  final phones = const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS});
  setUp(cache.clear);

  Future<void> run(WidgetTester tester, int ms) async {
    for (var t = 0; t < ms; t += 20) {
      await tester.pump(const Duration(milliseconds: 20));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 3)));
    }
  }

  Widget list(List<Uint8List> gifs, [ScrollController? controller]) => Directionality(
    textDirection: TextDirection.ltr,
    child: ListView(
      controller: controller,
      children: [for (final gif in gifs) SizedBox(height: 100, child: chatPreviewImage(gif, 64, fit: BoxFit.cover))],
    ),
  );

  Future<void> gone(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('a GIF on screen carries on where it was after a chat scroll', (tester) async {
    await tester.pumpWidget(list([for (var i = 0; i < 3; i++) _gif(i * 60, size: 7 << 20)]));
    Future<List<int>> frames() async => [
      for (final shown in tester.widgetList<RawImage>(find.byType(RawImage)))
        ((await tester.runAsync(shown.image!.clone().toByteData))!.getUint8(0) / 20).round(),
    ];
    await run(tester, 600);
    final before = await frames();
    expect(before, everyElement(greaterThan(1)));
    noteChatScrolled();
    await run(tester, 200);
    noteChatScrolled();
    final held = await frames();
    expect(held, [for (final frame in before) greaterThanOrEqualTo(frame)]);
    // Moving again, from there and not from its first frame.
    await run(tester, 450);
    expect(await frames(), [for (final frame in held) greaterThan(frame)]);
    expect(cache.liveImageCount, 3);
    await gone(tester);
  }, variant: apps);

  testWidgets('GIFs scrolled past are let go, also when they were holding still', (tester) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(list([for (var i = 0; i < 24; i++) _gif(i * 6, size: 2 << 20)], controller));
    await run(tester, 200);
    for (var y = 0.0; y < controller.position.maxScrollExtent; y += 100) {
      noteChatScrolled();
      controller.jumpTo(y);
      await run(tester, 60);
    }
    await run(tester, 300);
    await gone(tester);
    // Each counts for its file twice (4 MB), and phones keep 16 MB of hidden ones.
    expect(cache.currentSize, defaultTargetPlatform == TargetPlatform.windows ? 0 : 3);
    expect(cache.liveImageCount, 0);
  }, variant: apps);

  testWidgets('with animations off the GIFs scrolled past are let go too', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final controller = ScrollController();
    addTearDown(controller.dispose);
    final gifs = [for (var i = 0; i < 24; i++) _gif(i * 6, size: 2 << 20)];
    await tester.pumpWidget(MediaQuery.fromView(view: tester.view, child: list(gifs, controller)));
    await run(tester, 200);
    for (var y = 0.0; y < controller.position.maxScrollExtent; y += 100) {
      noteChatScrolled();
      controller.jumpTo(y);
      await run(tester, 300);
    }
    await gone(tester);
    final kept = defaultTargetPlatform == TargetPlatform.windows ? 0 : 3;
    expect(cache.currentSize, kept);
    // Flutter counts a picture that holds still for good as in use.
    expect(cache.liveImageCount, lessThanOrEqualTo(kept));
    cache.clear();
  }, variant: apps);

  testWidgets('phones show the GIFs just scrolled past at once, and only keep those', (tester) async {
    Future<void> show(Uint8List gif) async {
      await tester.pumpWidget(list([gif]));
      await run(tester, 100);
    }

    RawImage shown() => tester.widget<RawImage>(find.byType(RawImage));
    final gifs = [for (var i = 0; i < 20; i++) _gif(i * 6, size: 2 << 20)];
    for (final gif in gifs) {
      await show(gif);
      expect(shown().image, isNotNull);
      await gone(tester);
      expect(cache.currentSize, lessThanOrEqualTo(3));
    }
    expect(cache.currentSize, 3);
    // Back to one of the last: there in the first frame. An early one is decoded again.
    await tester.pumpWidget(list([gifs[17]]));
    expect(shown().image, isNotNull);
    await gone(tester);
    await tester.pumpWidget(list([gifs[0]]));
    expect(shown().image, isNull);
    await run(tester, 100);
    await gone(tester);

    // Emptying the cache (the app was away) gives the whole room back.
    cache.clear();
    await tester.pump(const Duration(seconds: 1));
    for (final gif in gifs.take(3)) {
      await show(gif);
      await gone(tester);
    }
    expect(cache.currentSize, 3);
  }, variant: phones);

  testWidgets('one GIF shown at several sizes is decoded once', (tester) async {
    final gif = _gif(90);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: const MediaQueryData(),
          child: Builder(
            builder: (context) => Column(
              children: [
                for (final size in [20.0, 32.0, 40.0, 96.0]) Image(image: smallPicture(context, gif, size), width: size),
              ],
            ),
          ),
        ),
      ),
    );
    await run(tester, 200);
    expect(cache.liveImageCount, 1);
    for (final shown in tester.widgetList<RawImage>(find.byType(RawImage))) {
      expect((shown.image!.width, shown.image!.height), (64, 64));
    }
    await gone(tester);
  }, variant: apps);

  testWidgets('a GIF with one frame is still decoded small', (tester) async {
    final whole = img.encodeGif(img.Image(width: 1200, height: 1200));
    // Cut off in its second frame (at 934), or with something unknown in it: as before too.
    final cut = Uint8List.sublistView(_gif(30), 0, 1700);
    final broken = _gif(40);
    broken[13] = 0x55; // where its first extension starts
    for (final gif in [cut, broken, Uint8List.sublistView(whole, 0, 5)]) {
      final preview = sizedPreview(gif, width: 64, height: 64, animated: true);
      expect((preview.width, preview.height), (64, 64));
    }
    final small = Image(image: sizedPreview(whole, width: 64, height: 64));
    await tester.pumpWidget(Directionality(textDirection: TextDirection.ltr, child: small));
    await run(tester, 200);
    expect(tester.widget<RawImage>(find.byType(RawImage)).image!.width, 64);
    await gone(tester);
  }, variant: apps);

  Future<int> cardFrame(WidgetTester tester) async {
    final shown = find.descendant(of: find.byKey(const Key('card')), matching: find.byType(RawImage));
    return ((await tester.runAsync(tester.widget<RawImage>(shown).image!.clone().toByteData))!.getUint8(0) / 20).round();
  }

  testWidgets('an avatar that holds still leaves the same one playing elsewhere alone', (tester) async {
    Avatars.instance.put('sam', _gif(120, size: 7 << 20));
    addTearDown(Avatars.instance.clear);
    Future<void> show(double size) => tester.pumpWidget(
      MaterialApp(
        home: Column(
          children: [
            const GifsPlay(playing: true, child: Avatar('sam', key: Key('card'), size: 96)),
            Avatar('sam', size: size),
          ],
        ),
      ),
    );
    await show(32);
    await run(tester, 600);
    final before = await cardFrame(tester);
    expect(before, greaterThan(1));
    for (var size = 33.0; size < 38; size++) {
      await show(size);
      await run(tester, 60);
    }
    // Another window in front for a moment: it looks its picture up again.
    addTearDown(() => windowActive.value = true);
    for (final active in [false, true]) {
      windowActive.value = active;
      await run(tester, 60);
    }
    expect(await cardFrame(tester), greaterThan(before));
    expect(find.byType(RawImage), findsNWidgets(2));
    await gone(tester);
  }, variant: apps);

  testWidgets('a GIF avatar starts from its first frame each time it plays', (tester) async {
    Avatars.instance.put('sam', _gif(150));
    addTearDown(Avatars.instance.clear);
    Future<void> play(bool playing) async {
      await tester.pumpWidget(
        MaterialApp(home: GifsPlay(playing: playing, child: const Avatar('sam', key: Key('card'), size: 96))),
      );
    }

    for (var i = 0; i < 3; i++) {
      await play(true);
      await run(tester, 100);
      expect(await cardFrame(tester), lessThan(2));
      await run(tester, 500);
      expect(await cardFrame(tester), greaterThan(3));
      await play(false);
      await run(tester, 100);
      expect(await cardFrame(tester), 0);
    }
    await gone(tester);
  }, variant: apps);
}
