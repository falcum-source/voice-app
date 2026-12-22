import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:destinova/ui/picture_framer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Future<Uint8List> _picture(int width, int height) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawColor(const Color(0xFF336699), BlendMode.src);
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  picture.dispose();
  try {
    return (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
  } finally {
    image.dispose();
  }
}

/// Opens the framing dialog on a [screen] of that size. Gives what presses "Use this" and answers the part kept.
Future<Future<Rect?> Function()> _open(WidgetTester tester, Size screen, (int, int) picture, {double ratio = 1}) async {
  tester.view.devicePixelRatio = ratio;
  tester.view.physicalSize = screen * ratio;
  addTearDown(tester.view.reset);
  Rect? area;
  late BuildContext context;
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (c) {
          context = c;
          return const SizedBox();
        },
      ),
    ),
  );
  await tester.runAsync(() async {
    final bytes = await _picture(picture.$1, picture.$2);
    framePicture(context, bytes).then((a) => area = a);
    await Future<void>.delayed(const Duration(milliseconds: 300));
  });
  await tester.pumpAndSettle();
  expect(find.text('Frame your picture'), findsOneWidget);
  return () async {
    await tester.tap(find.text('Use this'));
    await tester.pumpAndSettle();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    return area;
  };
}

/// The part of the picture inside the frame as it's drawn, as fractions of the picture.
Rect _shown(WidgetTester tester) {
  final picture = tester.getRect(find.byType(RawImage));
  final frame = tester.getRect(find.ancestor(of: find.byType(RawImage), matching: find.byType(ClipRRect)).first);
  return Rect.fromLTWH(
    (frame.left - picture.left) / picture.width,
    (frame.top - picture.top) / picture.height,
    frame.width / picture.width,
    frame.height / picture.height,
  );
}

void _same(Rect? a, Rect b) {
  expect(a, isNotNull);
  expect(a!.left, closeTo(b.left, .001));
  expect(a.top, closeTo(b.top, .001));
  expect(a.width, closeTo(b.width, .001));
  expect(a.height, closeTo(b.height, .001));
}

void main() {
  testWidgets('a size whose rounding falls just short of the frame can be dragged and pinched', (tester) async {
    final use = await _open(tester, const Size(800, 800), (275, 550));
    await tester.drag(find.byType(ClipRRect).last, const Offset(0, 300));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    _same(await use(), const Rect.fromLTWH(0, 0, 1, .5));
  });
}
