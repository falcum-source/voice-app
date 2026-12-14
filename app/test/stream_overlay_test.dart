import 'dart:convert';
import 'dart:io';

import 'package:destinova/stream_overlay.dart';
import 'package:destinova/ui/stream_overlay_editor.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('legacy layout becomes first scene, copies are independent and selection persists', () async {
    SharedPreferences.setMockInitialValues({
      'streamOut.overlay': jsonEncode([
        {'kind': 'text', 'text': 'Original'},
        {'kind': 'camera', 'url': 'https://vdo.ninja/?view=abc'},
      ]),
    });
    final overlay = StreamOverlay.forTest();
    await overlay.load();
    expect(overlay.items.first.isCamera, isTrue);
    await overlay.create('Break', duplicate: true);
    overlay.items.last.text = 'Away';
    overlay.items.first.visible = false;
    await overlay.save();

    final restored = StreamOverlay.forTest();
    await restored.load();
    expect(restored.active.name, 'Break');
    expect(restored.items.last.text, 'Away');
    expect(restored.items.first.visible, isFalse);
    await restored.deleteActive();
    await restored.deleteActive();
    expect(restored.scenes, hasLength(1));
    expect(restored.items.last.text, 'Original');
    expect(restored.items.first.visible, isTrue);
  });

  test('only visible sources in the active scene reach the broadcast in layer order', () async {
    final overlay = StreamOverlay.forTest();
    await overlay.load();
    final a = overlay.addCamera(VdoNinjaLink.parse('vdo.ninja/?view=front&password=false')!);
    overlay.addCamera(VdoNinjaLink.parse('https://vdo.ninja/?push=back&pw=secret')!);
    final text = overlay.addText('Hidden')..visible = false;
    overlay.move(a, 1);
    expect(overlay.canMove(text, -1), isFalse);
    final output = await overlay.output(1280, 720);
    expect(output.containsKey('overlay'), isFalse);
    final cameras = output['cameras'] as List;
    expect(cameras.first['view'], 'back');
    expect(cameras.first['password'], 'secret');
    expect(cameras.last['password'], '');
    expect(cameras.last['rect'], [26, 511, 346, 194]);
    a.visible = false;
    expect((await overlay.output(1280, 720))['cameras'], hasLength(1));
    await overlay.create('Blank');
    expect((await overlay.output(1280, 720))['cameras'], isEmpty);
  });

  test('duplicated pictures render independently and survive until the last reference is removed', () async {
    final dir = Directory.systemTemp.createTempSync();
    addTearDown(() => dir.deleteSync(recursive: true));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => dir.path,
    );
    final overlay = StreamOverlay.forTest();
    await overlay.load();
    final file = File('${dir.path}/square.png');
    await file.writeAsBytes(
      base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII='),
    );
    final image = (await overlay.addImage(file.path))!;
    final saved = File('${(await overlay.folder()).path}/${image.file}');
    await overlay.create('Copy', duplicate: true);
    overlay.items.single.x = 0.5;
    expect((await overlay.output(1280, 720))['overlayRect'], [640, 36, 180, 180]);
    await overlay.deleteActive();
    expect(saved.existsSync(), isTrue);
    expect((await overlay.output(1280, 720))['overlayRect'], [64, 36, 180, 180]);
    await overlay.remove(image);
    expect(saved.existsSync(), isFalse);
  });

  testWidgets('webcam guide validates the link and creates a selectable source on a narrow phone', (tester) async {
    tester.view.physicalSize = const Size(320, 680);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final dir = Directory.systemTemp.createTempSync();
    addTearDown(() => dir.deleteSync(recursive: true));
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => dir.path,
    );
    await tester.runAsync(() async {
      await StreamOverlay.instance.folder();
    });
    await tester.pumpWidget(const MaterialApp(home: StreamOverlayEditor()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Webcam'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Add your Camera to OBS'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), 'https://vdo.ninja.example/?view=invalid');
    await tester.tap(find.text('Add webcam'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Paste a VDO.Ninja'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), 'https://vdo.ninja/?view=desk');
    await tester.tap(find.text('Add webcam'));
    await tester.pumpAndSettle();
    expect(find.text('Edit link'), findsOneWidget);
    await tester.tap(find.byTooltip('Hide source'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Show source'), findsOneWidget);
    await tester.tap(find.byTooltip('New scene'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'Break');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Show source'), findsNothing);
    await tester.tap(find.text('Scene 1'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Show source'), findsOneWidget);
  });
}
