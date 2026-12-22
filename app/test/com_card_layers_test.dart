// The COM cards keep their still artwork as pictures: they must look the same as drawn directly, loop without a jump
// and give the memory back.
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:destinova/ui/card_styles.dart';

const _size = Size(170, 280);

Future<Uint8List> _shot(void Function(Canvas canvas) paint) async {
  final recorder = ui.PictureRecorder();
  paint(Canvas(recorder)..scale(2));
  final picture = recorder.endRecording();
  final image = await picture.toImage(340, 560);
  final bytes = await image.toByteData();
  picture.dispose();
  image.dispose();
  return bytes!.buffer.asUint8List();
}

double _difference(Uint8List a, Uint8List b) {
  var sum = 0;
  for (var i = 0; i < a.length; i++) {
    sum += (a[i] - b[i]).abs();
  }
  return sum / a.length;
}

void main() {
  tearDown(trimCardLayers);

  for (final clear in [false, true]) {
    testWidgets('kept artwork matches the scene drawn directly (banner in view: $clear)', (tester) async {
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await tester.runAsync(() async {
        for (final style in upcomingComCardStyles) {
          void paint(Canvas canvas) {
            paintComScene(canvas, _size, style, .3, banner: const Rect.fromLTWH(0, 0, 170, 80), clear: clear);
            paintCardRim(canvas, _size, style, .3);
          }

          trimCardLayers();
          final direct = await _shot(paint);
          await _shot(paint);
          if (!clear) expect(cardLayerBytes, greaterThan(0), reason: style.id);
          expect(_difference(direct, await _shot(paint)), lessThan(2), reason: style.id);
        }
      });
    });
  }

  testWidgets('every COM scene and rim starts again where it ended', (tester) async {
    await tester.runAsync(() async {
      for (final style in upcomingComCardStyles) {
        void Function(Canvas) at(double time) => (canvas) {
          // Stormwatch's lightning strikes as its loop starts: a jump on purpose.
          if (style.id != 'com-storm') paintComScene(canvas, _size, style, time, banner: const Rect.fromLTWH(0, 0, 170, 80));
          paintCardRim(canvas, _size, style, time);
        };
        for (var i = 0; i < 2; i++) {
          await _shot(at(0));
        }
        expect(_difference(await _shot(at(0)), await _shot(at(1 - 1e-7))), lessThan(.25), reason: style.id);
      }
    });
  });

  testWidgets('the kept artwork goes with the last card', (tester) async {
    Widget card() => MaterialApp(
      home: Center(
        child: SizedBox(
          width: 170,
          height: 280,
          child: StyledCard(style: cardStyleOf('com-frost'), banner: Colors.blue, blur: false, child: const SizedBox.expand()),
        ),
      ),
    );
    await tester.pumpWidget(card());
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(cardLayerBytes, inExclusiveRange(0, 48 << 20));
    await tester.pumpWidget(const SizedBox());
    expect(cardLayerBytes, 0);
  });
}
