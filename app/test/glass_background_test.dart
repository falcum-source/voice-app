// The background of the frosted glass look: the faint noise over it.
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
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
