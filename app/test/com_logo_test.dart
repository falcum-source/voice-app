import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:destinova/ui/app_logo.dart';
import 'package:destinova/ui/custom_emoji.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('only the stock COM picture gets the themed logo', () {
    final stock = File('web/icons/com.webp').readAsBytesSync();
    expect(isComArtwork(stock), isTrue);
    expect(isComArtwork(Uint8List.fromList(stock)..[100] ^= 1), isFalse);
    expect(isComArtwork(Uint8List(1)), isFalse);
  });

  test('COM uses contrasting ink on solid and the accent on glass', () async {
    const accent = ui.Color(0xff77ccff);
    const ink = ui.Color(0xff101010);
    for (final look in LogoLook.values) {
      final recorder = ui.PictureRecorder();
      paintAppLogo(ui.Canvas(recorder), 128, accent: accent, ink: ink, look: look, com: true);
      final picture = recorder.endRecording();
      final image = await picture.toImage(128, 128);
      final bytes = (await image.toByteData())!;
      // Left side of the mask, then the transparent corner.
      expect(bytes.getUint32((60 * 128 + 40) * 4), look == LogoLook.solid ? 0x101010ff : 0x77ccffff);
      expect(bytes.getUint32(0), 0);
      image.dispose();
      picture.dispose();
    }
  });
}
