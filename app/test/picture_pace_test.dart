import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:destinova/ui/picture_pace.dart';
import 'package:destinova/ui/window_active.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'fake_screen.dart';

const _second = Duration(seconds: 1);

final _screen = FakeScreen();

// The phones' own binding, drawing on the fake screen.
class _Binding extends PhoneBinding {
  @override
  TestPlatformDispatcher get platformDispatcher => _screen.platformDispatcher;
}

ShownPicture _shown(MovingPicture picture, {bool paced = true}) =>
    ShownPicture(_screen, picture, paced ? DueFrames(picture, WidgetsBinding.instance as PicturePaceBinding) : picture);

ShownPicture _show(int ms, {bool paced = true}) =>
    _shown(MovingPicture([Duration(milliseconds: ms)]), paced: paced);

/// The same with Flutter's own pace and with [DueFrames].
(T, T) _both<T>(T Function(bool paced) work) => (work(false), work(true));

void main() {
  late final _Binding binding;
  setUpAll(() {
    _screen.run(() {
      binding = _Binding();
      runApp(const SizedBox());
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
    _screen.pass(_second);
  });
  tearDown(() => _screen.hz = 60);

  for (final hz in [60, 120]) {
    test('one frame of the app for each of the picture on a $hz Hz screen, at the same speed', () {
      _screen.hz = hz;
      for (final ms in [20, 33, 40, 60, 70, 100, 250]) {
        final (before, now) = _both((paced) {
          final shown = _show(ms, paced: paced)..pass(_second);
          final counted = shown.pass(const Duration(seconds: 10));
          shown.close();
          return counted;
        });
        expect(before.$1, closeTo(2 * before.$2, 2), reason: '$ms ms');
        expect(now.$1, closeTo(now.$2, 1), reason: '$ms ms');
        expect(now.$2, closeTo(before.$2, 1), reason: '$ms ms');
      }
    });

    test('a picture as fast as the $hz Hz screen keeps its speed', () {
      _screen.hz = hz;
      for (final ms in [8, 10, 16]) {
        final (before, now) = _both((paced) {
          final shown = _show(ms, paced: paced)..pass(_second);
          final counted = shown.pass(const Duration(seconds: 10));
          shown.close();
          return counted;
        });
        expect([now.$1, now.$2], [closeTo(before.$1, 1), closeTo(before.$2, 1)], reason: '$ms ms');
      }
    });
  }

  test('a frame that takes long to decode comes as soon as it is ready', () {
    for (final (lasts, decoding) in [(20, 30), (40, 60), (100, 90), (100, 150)]) {
      final (before, now) = _both((paced) {
        final shown = _shown(
          MovingPicture([Duration(milliseconds: lasts)], decoding: Duration(milliseconds: decoding)),
          paced: paced,
        )..pass(_second);
        final counted = shown.pass(const Duration(seconds: 10));
        shown.close();
        return counted;
      });
      expect(now.$2, closeTo(before.$2, 1), reason: '$lasts ms, decoded in $decoding');
      expect(now.$1, lessThanOrEqualTo(before.$1));
    }
  });

  test('scrolled in and out of view again and again it still runs once, at its own speed', () {
    final shown = _show(100)..pass(_second);
    for (var i = 0; i < 20; i++) {
      shown.stop();
      _screen.pass(const Duration(milliseconds: 13));
      shown.listen();
      _screen.pass(const Duration(milliseconds: 29));
    }
    final decoded = shown.picture.images.length;
    final (frames, pictures) = shown.pass(const Duration(seconds: 10));
    expect(pictures, inInclusiveRange(84, 100));
    expect(frames, closeTo(pictures, 1));
    expect(shown.picture.images.length - decoded, closeTo(pictures, 1));
    shown.close();
    expect(shown.picture.kept, 0);
    expect(shown.picture.disposed, isTrue);
  });

  test('stopped for a moment while its next frame waits, it goes on when that is due', () {
    final shown = _shown(MovingPicture(const [Duration(milliseconds: 500)]))..pass(_second);
    while (shown.pass(const Duration(milliseconds: 10)).$2 == 0) {}
    final since = shown.changes.single;
    shown.stop();
    _screen.pass(const Duration(milliseconds: 100));
    shown.listen();
    shown.pass(_second);
    expect((shown.changes.first - since).inMilliseconds, inInclusiveRange(500, 520));
    shown.close();
  });

  test('still for longer, it moves at once when it is shown again', () {
    for (final still in [510, 700, 5000]) {
      final shown = _shown(MovingPicture(const [Duration(milliseconds: 500)]))..pass(_second);
      while (shown.pass(const Duration(milliseconds: 10)).$2 == 0) {}
      shown.stop();
      _screen.pass(Duration(milliseconds: still));
      shown.listen();
      expect(shown.pass(const Duration(milliseconds: 40)).$2, 1, reason: 'after $still ms');
      shown.close();
    }
  });

  test('closed while a frame waits or is being decoded, nothing of it is kept', () {
    for (final after in [1, 4, 60]) {
      final shown = _show(100);
      while (shown.pass(const Duration(milliseconds: 1)).$2 == 0) {}
      _screen.pass(Duration(milliseconds: after));
      final timers = _screen.time.nonPeriodicTimerCount;
      shown.stop();
      _screen.run(shown.keep.dispose);
      expect(shown.picture.disposed, isTrue);
      expect(_screen.time.nonPeriodicTimerCount, lessThanOrEqualTo(timers));
      final decoded = shown.picture.images.length;
      expect(_screen.pass(_second), lessThanOrEqualTo(1));
      expect(shown.picture.images, hasLength(decoded));
      expect(shown.picture.kept, 0, reason: '$after ms after the first');
    }
  });

  test('a picture that plays a number of times stops on the same frame', () {
    final (before, now) = _both((paced) {
      final shown = _shown(
        MovingPicture(const [Duration(milliseconds: 50)], frameCount: 4, repetitionCount: 2),
        paced: paced,
      );
      final (_, pictures) = shown.pass(const Duration(seconds: 5));
      final done = shown.picture.disposed;
      shown.close();
      return (pictures, done, shown.picture.images.length, shown.picture.kept);
    });
    expect(now, before);
    expect(now, (12, true, 12, 0));
  });

  test('a broken frame is told to whoever shows the picture', () {
    final shown = _show(50)..pass(_second);
    expect(shown.errors, 0);
    shown.picture.broken = true;
    shown.pass(_second);
    expect(shown.errors, 1);
    // Shown again, it is tried again.
    shown.picture.broken = false;
    shown.stop();
    shown.listen();
    expect(shown.pass(_second).$2, greaterThan(5));
    shown.close();
  });

  test('the app gives every moving picture this pace, and leaves still ones alone', () async {
    Future<ui.Codec> open(Uint8List bytes) async =>
        binding.instantiateImageCodecWithSize(await ui.ImmutableBuffer.fromUint8List(bytes));
    img.Image page(int red) => img.fill(img.Image(width: 4, height: 4), color: img.ColorRgb8(red, 0, 0))
      ..frameDuration = 100;
    final still = await open(img.encodePng(page(10)));
    expect(still, isNot(isA<DueFrames>()));
    expect(still.frameCount, 1);
    still.dispose();
    final moving = await open(img.encodeGif(page(10)..addFrame(page(200))));
    expect(moving, isA<DueFrames>());
    expect(moving.frameCount, 2);
    for (final red in [10, 200, 10]) {
      final frame = await moving.getNextFrame();
      expect(frame.duration, const Duration(milliseconds: 100));
      final pixels = (await frame.image.toByteData())!;
      expect(pixels.getUint8(0), closeTo(red, 4));
      frame.image.dispose();
    }
    moving.dispose();
  });
}
