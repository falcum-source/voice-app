import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:destinova/stream_overlay.dart';
import 'package:destinova/stream_out.dart';
import 'package:destinova/ui/scene_canvas.dart';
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
    expect(overlay.items.first.isScreen, isTrue);
    expect(overlay.items[1].isCamera, isTrue);
    await overlay.create('Break', duplicate: true);
    overlay.items.last.text = 'Away';
    overlay.items[1].visible = false;
    await overlay.save();

    final restored = StreamOverlay.forTest();
    await restored.load();
    expect(restored.active.name, 'Break');
    expect(restored.items.last.text, 'Away');
    expect(restored.items[1].visible, isFalse);
    await restored.deleteActive();
    await restored.deleteActive();
    expect(restored.scenes, hasLength(1));
    expect(restored.items.last.text, 'Original');
    expect(restored.items[1].visible, isTrue);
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
    overlay.items.singleWhere((i) => i.isImage).x = 0.5;
    expect((await overlay.output(1280, 720))['overlayRect'], [640, 36, 180, 180]);
    await overlay.deleteActive();
    expect(saved.existsSync(), isTrue);
    expect((await overlay.output(1280, 720))['overlayRect'], [64, 36, 180, 180]);
    final other = OverlayItem(id: 'copy', kind: 'image', file: image.file, x: .5, size: .25);
    overlay.items.add(other);
    expect((await overlay.output(1280, 720))['overlayRect'], [64, 36, 756, 180]);
    other.x = 2;
    expect((await overlay.output(1280, 720))['overlayRect'], [64, 36, 180, 180]);
    await overlay.remove(other);
    await overlay.remove(image);
    expect(saved.existsSync(), isFalse);
  });

  test('text and broadcast badge produce cropped PNGs', () async {
    final overlay = StreamOverlay.forTest();
    await overlay.load();
    overlay.addText('Live');
    final layer = await overlay.output(1280, 720);
    expect((layer['overlay'] as Uint8List).take(4), [137, 80, 78, 71]);
    final badge = await StreamOverlay.renderBadge(1280, 720);
    expect(badge!.png.take(4), [137, 80, 78, 71]);
    expect(badge.rect[2], lessThan(1280));
    expect(badge.rect[3], lessThan(720));
  });

  test('a delayed web snapshot uses the same scene as the screen and camera', () async {
    final dir = Directory.systemTemp.createTempSync();
    addTearDown(() => dir.deleteSync(recursive: true));
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const stream = MethodChannel('destinova/stream');
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    final started = Completer<void>(), finish = Completer<void>();
    messenger.setMockMethodCallHandler(paths, (_) async => dir.path);
    messenger.setMockMethodCallHandler(stream, (call) async {
      started.complete();
      await finish.future;
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(stream, null);
      messenger.setMockMethodCallHandler(paths, null);
    });
    final overlay = StreamOverlay.forTest();
    await overlay.load();
    overlay.source('screen')!.visible = false;
    overlay.addCamera(VdoNinjaLink.parse('vdo.ninja/?view=front')!);
    overlay.items.add(OverlayItem(id: 'web', kind: 'web', file: 'missing.png', url: 'https://example.test'));
    final output = overlay.output(1280, 720);
    await started.future;
    await overlay.create('Other');
    finish.complete();
    final frozen = await output;
    expect(frozen['screenRect'], [0, 0, 0, 0]);
    expect(frozen['cameras'], hasLength(1));
    expect(frozen.containsKey('overlay'), isFalse);
    expect((await overlay.output(1280, 720)).containsKey('screenRect'), isFalse);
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
    final sceneTitle = tester.widget(find.text('Scene 1'));
    final out = StreamOut.instance;
    final previous = out.voiceLevel;
    await out.setLevels(voice: .75);
    await tester.pump();
    expect(tester.widget(find.text('Scene 1')), same(sceneTitle));
    await out.setLevels(voice: previous);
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
    await tester.ensureVisible(find.byTooltip('Hide source').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Hide source').first);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Show source'), findsOneWidget);
    await tester.ensureVisible(find.byTooltip('New scene'));
    await tester.pumpAndSettle();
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

  testWidgets('streaming both shows the wide and vertical previews side by side, the same height', (tester) async {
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
    var switched = false;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: StreamLayoutPanel(
            scene: StreamOverlay.instance,
            beside: StreamOverlay.portrait,
            onBeside: () => switched = true,
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final canvases = find.byType(SceneCanvas);
    expect(canvases, findsNWidgets(2));
    final wide = tester.getRect(canvases.at(0)), vertical = tester.getRect(canvases.at(1));
    expect(wide.right, lessThan(vertical.left));
    expect(wide.height, closeTo(vertical.height, 1));
    expect(find.text('Vertical · tap to edit'), findsOneWidget);
    // The preview absorbs canvas gestures. Its wrapper handles switching layouts.
    await tester.tapAt(vertical.center);
    expect(switched, isTrue);
  });

  test('the screen is a source: always in the first scene, movable, hideable and stretched back', () async {
    final overlay = StreamOverlay.forTest();
    await overlay.load();
    final screen = overlay.source('screen')!;
    expect(overlay.items.first, screen);
    expect(overlay.screenLocked(screen), isTrue);
    expect(overlay.isFull(screen), isTrue);
    expect((await overlay.output(1280, 720)).containsKey('screenRect'), isFalse);
    await overlay.remove(screen);
    expect(overlay.items, contains(screen));

    screen
      ..x = .5
      ..y = .5
      ..size = .5;
    expect((await overlay.output(1280, 720))['screenRect'], [640, 360, 640, 360]);
    overlay.toggleFull(screen);
    expect((await overlay.output(1280, 720)).containsKey('screenRect'), isFalse);
    overlay.toggleFull(screen);
    expect((await overlay.output(1280, 720))['screenRect'], [640, 360, 640, 360]);
    screen.visible = false;
    expect((await overlay.output(1280, 720))['screenRect'], [0, 0, 0, 0]);

    // Webcams stay above the screen and can't move under it.
    final camera = overlay.addCamera(VdoNinjaLink.parse('vdo.ninja/?view=cam')!);
    expect(overlay.items.indexOf(camera), 1);
    expect(overlay.canMove(camera, -1), isFalse);
    expect(overlay.canMove(screen, 1), isFalse);

    // Other scenes start with the screen too, but it can be removed and added back there.
    await overlay.create('Break');
    final other = overlay.source('screen')!;
    expect(overlay.screenLocked(other), isFalse);
    await overlay.remove(other);
    expect(overlay.source('screen'), isNull);
    expect((await overlay.output(1280, 720)).containsKey('screenRect'), isFalse);
    expect(overlay.addScreen().isScreen, isTrue);

    final restored = StreamOverlay.forTest();
    await restored.load();
    await restored.select(restored.scenes.first);
    expect(restored.source('screen')!.x, .5);
    expect(restored.source('screen')!.visible, isFalse);
  });

  test('a picture stretched full screen goes back to where it was', () async {
    final overlay = StreamOverlay.forTest();
    await overlay.load();
    final item = OverlayItem(id: 'p', kind: 'image', file: 'p.png', aspect: 1, x: .1, y: .2, size: .3);
    overlay.items.add(item);
    overlay.toggleFull(item);
    expect([item.x, item.y, item.size, item.aspect], [0, 0, 1, overlay.aspect]);
    final copy = OverlayItem.fromJson(item.toJson())!;
    overlay.toggleFull(copy);
    expect([copy.x, copy.y, copy.size, copy.aspect], [.1, .2, .3, 1]);
    expect(copy.before, isNull);
  });
}
