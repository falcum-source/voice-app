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
  var answered = false;
  // The picture is really decoded, however long that takes here.
  Future<void> until(bool Function() done) async {
    for (var i = 0; i < 500 && !done(); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  await tester.runAsync(() async {
    final bytes = await _picture(picture.$1, picture.$2);
    framePicture(context, bytes).then((a) => area = a).whenComplete(() => answered = true);
  });
  await until(() => find.byType(RawImage).evaluate().isNotEmpty);
  expect(find.text('Frame your picture'), findsOneWidget);
  return () async {
    await tester.tap(find.text('Use this'));
    await until(() => answered);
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
  for (final width in [320.0, 360.0, 393.0, 800.0]) {
    testWidgets('on a screen $width wide, the part kept is the part shown', (tester) async {
      final use = await _open(tester, Size(width, 800), (400, 200));
      final centre = tester.getCenter(find.byType(RawImage));
      final one = await tester.startGesture(centre - const Offset(30, 0));
      final two = await tester.startGesture(centre + const Offset(30, 0));
      await one.moveBy(const Offset(-30, 0));
      await two.moveBy(const Offset(30, 0));
      await one.up();
      await two.up();
      await tester.dragFrom(centre, const Offset(50, 40));
      await tester.pumpAndSettle();
      final shown = _shown(tester);
      expect(shown.height, lessThan(.9)); // zoomed in
      _same(await use(), shown);
    });
  }

  testWidgets('a size whose rounding falls just short of the frame can be dragged and pinched', (tester) async {
    final use = await _open(tester, const Size(800, 800), (275, 550));
    await tester.drag(find.byType(ClipRRect).last, const Offset(0, 300));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    _same(await use(), const Rect.fromLTWH(0, 0, 1, .5));
  });

  testWidgets('the frame, the slider and the buttons fit on a phone held sideways', (tester) async {
    final use = await _open(tester, const Size(800, 360), (400, 200));
    expect(tester.takeException(), isNull);
    final frame = tester.getRect(find.ancestor(of: find.byType(RawImage), matching: find.byType(ClipRRect)).first);
    expect(frame.width, frame.height);
    expect(tester.getRect(find.byType(Slider)).bottom, lessThanOrEqualTo(tester.getRect(find.text('Use this')).top));
    _same(await use(), const Rect.fromLTWH(.25, 0, .5, 1));
  });

  testWidgets('a big photo is not decoded in full to frame it', (tester) async {
    await _open(tester, const Size(360, 800), (6000, 4000), ratio: 2);
    final image = tester.widget<RawImage>(find.byType(RawImage)).image!;
    expect(image.height, 880); // 220 wide, twice as sharp, twice the zoom
    expect(image.width, 1320);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
  });

  testWidgets('a very long picture keeps its shape', (tester) async {
    await _open(tester, const Size(360, 800), (300, 9000), ratio: 3);
    final image = tester.widget<RawImage>(find.byType(RawImage)).image!;
    expect(image.height, 8192);
    expect(image.width / image.height, closeTo(1 / 30, .001));
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
  });
}
