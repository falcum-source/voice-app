// The frames whose glow turns in a gradient (Neon, Holo, Ember...) draw it from a kept picture instead of blurring the
// whole edge for every frame. It has to look the same as the blur, everywhere round the card.
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:destinova/ui/card_styles.dart';

final _styles = [
  for (final s in allCardStyles)
    if (s.glow && s.turning && s.edge == FrameKind.line) s,
];

const _sizes = [Size(340, 520), Size(380, 611.3), Size(170, 280), Size(218, 128), Size(128, 420)];

Future<Uint8List> _shot(CardStyle style, Size size, double time, double scale, Offset at) async {
  final recorder = ui.PictureRecorder();
  paintCardRim(
    Canvas(recorder)
      ..scale(scale)
      ..translate(at.dx, at.dy),
    size,
    style,
    time,
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(((size.width + 97) * scale).ceil(), ((size.height + 97) * scale).ceil());
  final bytes = await image.toByteData();
  picture.dispose();
  image.dispose();
  return bytes!.buffer.asUint8List();
}

int _most(Uint8List a, Uint8List b) {
  var most = 0;
  for (var i = 0; i < a.length; i++) {
    most = max(most, (a[i] - b[i]).abs());
  }
  return most;
}

/// Whether the glow is drawn from its kept picture now (or else blurred).
bool _kept(CardStyle style, Size size, double time) {
  final canvas = TestRecordingCanvas();
  paintCardRim(canvas, size, style, time);
  return canvas.invocations.any((c) => c.invocation.memberName == #drawVertices);
}

void main() {
  tearDown(trimCardLayers);

  test('they are all here', () => expect(_styles.length, greaterThanOrEqualTo(10)));

  for (final (n, scale) in const [1.0, 1.25, 1.5, 2.0, 2.75, 3.0].indexed) {
    testWidgets('the kept glow looks like the blurred one at ${scale}x', (tester) async {
      tester.view.devicePixelRatio = scale;
      addTearDown(tester.view.reset);
      await tester.runAsync(() async {
        // Every style at each scale, on cards of all sizes, on a whole pixel and part of one.
        for (final (i, style) in _styles.indexed) {
          final size = _sizes[(i + n) % _sizes.length], time = (i * .37 + n * .11) % 1;
          final at = Offset(48 + (i % 4) * .25, 48 + (i % 3) * .5);
          trimCardLayers();
          expect(_kept(style, size, time), isFalse);
          final blurred = await _shot(style, size, time, scale, at);
          _kept(style, size, time);
          expect(_kept(style, size, time), isTrue, reason: '${style.id} $size');
          // Of 255. A single pixel lit twice would be far over it.
          expect(_most(blurred, await _shot(style, size, time, scale, at)), lessThan(12), reason: '${style.id} $size at $at');
        }
      });
    });
  }

  testWidgets('the glow starts again where it ended', (tester) async {
    await tester.runAsync(() async {
      for (final style in _styles) {
        for (var i = 0; i < 3; i++) {
          _kept(style, _sizes.first, 0);
        }
        final first = await _shot(style, _sizes.first, 0, 1, const Offset(48, 48));
        expect(_most(first, await _shot(style, _sizes.first, 1 - 1e-7, 1, const Offset(48, 48))), lessThan(3), reason: style.id);
      }
    });
  });

  testWidgets('a card whose size is changing makes none, and settles on one', (tester) async {
    final style = cardStyleOf('neon');
    for (var height = 400.0; height < 440; height++) {
      expect(_kept(style, Size(340, height), .2), isFalse);
    }
    _kept(style, const Size(340, 440), .2);
    for (var i = 0; i < 3; i++) {
      expect(_kept(style, const Size(340, 440), .2 + i * .1), isTrue);
    }
    // Too small for its corners: blurred, as before.
    for (var i = 0; i < 4; i++) {
      expect(_kept(style, const Size(30, 30), .2), isFalse);
    }
  });

  testWidgets('it goes with the last card', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 340,
            height: 520,
            child: StyledCard(style: cardStyleOf('neon'), banner: Colors.blue, blur: false, child: const SizedBox.expand()),
          ),
        ),
      ),
    );
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 40));
    }
    expect(cardLayerBytes, greaterThan(0));
    await tester.pumpWidget(const SizedBox());
    expect(cardLayerBytes, 0);
  });
}
