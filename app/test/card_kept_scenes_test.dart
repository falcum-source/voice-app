// A few heavy scenes keep the parts of them that don't move as pictures (_C1.still): the whole loop must look the same
// as drawn directly, on a card anywhere on the screen, and the pictures must go with the last card.
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:destinova/ui/card_styles.dart';

const _scenes = ['claude1-carbon', 'claude1-gold-vault', 'claude1-dragon-hoard', 'claude1-neon-city'];
const _size = Size(236, 360);

CardStyle _style(String id) => allCardStyles.firstWhere((s) => s.id == id);

/// The scene at [time], on a card [at] this many pixels into the picture.
Future<Uint8List> _shot(CardStyle style, double time, double ratio, {Rect? banner, Offset at = Offset.zero}) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)
    ..translate(at.dx, at.dy)
    ..scale(ratio);
  paintCardScene(canvas, _size, style, time, banner: banner);
  final picture = recorder.endRecording();
  final image = await picture.toImage((_size.width * ratio).ceil() + 1, (_size.height * ratio).ceil() + 1);
  final bytes = await image.toByteData();
  picture.dispose();
  image.dispose();
  return bytes!.buffer.asUint8List();
}

/// How far two pictures are apart: on average, and how many colours by a lot. Without the card's rounded corners,
/// where many shapes on top of each other make the soft edge harder than one picture does.
({double mean, int far}) _difference(Uint8List a, Uint8List b, double ratio) {
  final width = (_size.width * ratio).ceil() + 1, height = (_size.height * ratio).ceil() + 1, corner = (19 * ratio).ceil();
  var sum = 0, far = 0;
  for (var i = 0; i < a.length; i++) {
    final d = (a[i] - b[i]).abs();
    if (d == 0) continue;
    final x = i ~/ 4 % width, y = i ~/ 4 ~/ width;
    if ((x < corner || x >= width - corner) && (y < corner || y >= height - corner)) continue;
    sum += d;
    if (d > 24) far++;
  }
  return (mean: sum / a.length, far: far);
}

void main() {
  tearDown(trimCardLayers);

  for (final ratio in [1.0, 1.5, 3.0]) {
    testWidgets('kept parts look the same all through the loop, at scale $ratio', (tester) async {
      tester.view.devicePixelRatio = ratio;
      addTearDown(tester.view.reset);
      await tester.runAsync(() async {
        for (final id in _scenes) {
          final style = _style(id);
          for (final banner in [null, Rect.fromLTWH(0, 0, _size.width, 94)]) {
            for (var n = 0; n < 8; n++) {
              final time = (n + .37) / 8;
              // The first time it's asked for, everything is drawn directly.
              trimCardLayers();
              final direct = await _shot(style, time, ratio, banner: banner);
              expect(cardLayerBytes, 0);
              // Made at another moment than it's shown at: nothing in it may move.
              await _shot(style, .11, ratio, banner: banner);
              expect(cardLayerBytes, greaterThan(0), reason: id);
              final apart = _difference(direct, await _shot(style, time, ratio, banner: banner), ratio);
              expect(apart.mean, lessThan(.05), reason: '$id at $time');
              expect(apart.far, lessThan(40), reason: '$id at $time');
            }
          }
        }
      });
    });
  }

  testWidgets('scenes shown at the same time each keep their own parts', (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      final kept = <Uint8List>[];
      for (var round = 0; round < 3; round++) {
        kept.clear();
        for (final id in _scenes) {
          kept.add(await _shot(_style(id), .3, 1));
        }
      }
      for (final (i, id) in _scenes.indexed) {
        trimCardLayers();
        expect(_difference(await _shot(_style(id), .3, 1), kept[i], 1).mean, lessThan(.05), reason: id);
      }
    });
  });

  testWidgets('the carbon weave stays sharp on a card between two pixels', (tester) async {
    addTearDown(tester.view.reset);
    // How hard the edges are: a softened one has a pixel between its two sides, so two small steps for one big one.
    double edges(Uint8List shot, double ratio) {
      final width = (_size.width * ratio).ceil() + 1;
      var sum = 0.0;
      for (var y = (20 * ratio).ceil(); y < (_size.height - 20) * ratio; y++) {
        for (var x = 3; x < width - 4; x++) {
          final i = (y * width + x) * 4;
          sum += pow(shot[i] - shot[i + 4], 2) + pow(shot[i] - shot[i + width * 4], 2);
        }
      }
      return sum;
    }

    await tester.runAsync(() async {
      final style = _style('claude1-carbon');
      for (final ratio in [1.0, 1.5]) {
        tester.view.devicePixelRatio = ratio;
        for (final at in const [Offset(.5, 0), Offset(.5, .5), Offset(.25, .75), Offset(.625, .375)]) {
          trimCardLayers();
          final direct = edges(await _shot(style, .3, ratio, at: at), ratio);
          await _shot(style, .3, ratio, at: at);
          expect(edges(await _shot(style, .3, ratio, at: at), ratio) / direct, closeTo(1, .05), reason: '$ratio $at');
        }
      }
    });
  });

  testWidgets('a kept scene starts again where it ended, as drawn directly', (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      for (final id in _scenes) {
        final style = _style(id);
        Future<Uint8List> directly(double time) {
          trimCardLayers();
          return _shot(style, time, 1);
        }

        final jump = _difference(await directly(0), await directly(1 - 1e-7), 1);
        await _shot(style, 0, 1);
        final kept = _difference(await _shot(style, 0, 1), await _shot(style, 1 - 1e-7, 1), 1);
        expect(cardLayerBytes, greaterThan(0), reason: id);
        expect(kept.mean, lessThan(jump.mean + .01), reason: id);
      }
    });
  });

  testWidgets('the kept parts take little memory and go with the last card', (tester) async {
    tester.view
      ..devicePixelRatio = 3
      ..physicalSize = const Size(1200, 2400);
    addTearDown(tester.view.reset);
    for (final id in _scenes) {
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox(
              width: 340,
              height: 520,
              child: StyledCard(style: _style(id), banner: Colors.blue, blur: false, child: const SizedBox.expand()),
            ),
          ),
        ),
      );
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 40));
      }
      // At most the whole card once (and a little for its glow).
      expect(cardLayerBytes, inExclusiveRange(0, 8 << 20), reason: id);
      await tester.pumpWidget(const SizedBox());
      expect(cardLayerBytes, 0, reason: id);
    }
  });
}
