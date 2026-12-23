import 'package:destinova/api.dart';
import 'package:destinova/main.dart' show AppScope;
import 'package:destinova/state.dart';
import 'package:destinova/ui/screen_share.dart';
import 'package:destinova/voice.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Voice extends VoiceController {
  @override
  ({String? sourceId, String? cameraId, String? label, bool window})? get liveSource => null;
}

var _shade = 0;
Uint8List _picture([int width = 1280, int height = 720]) {
  final picture = img.Image(width: width, height: height);
  img.fill(picture, color: img.ColorRgb8(_shade++ % 256, 80, 40));
  return img.encodeJpg(picture);
}

void main() {
  testWidgets('new previews of windows replace the old ones in the picture cache', (tester) async {
    const windows = 30;
    final cache = PaintingBinding.instance.imageCache;
    final messenger = tester.binding.defaultBinaryMessenger;
    for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/mic', 'destinova/desktop']) {
      messenger.setMockMethodCallHandler(MethodChannel(name), (call) async {
        if (call.method != 'getDesktopSources') return call.method == 'getSources' ? {'sources': []} : null;
        final window = (call.arguments['types'] as List).contains('window');
        return {
          'sources': [
            for (var i = 0; i < (window ? windows : 1); i++)
              {
                'id': window ? '$i' : 'desk',
                'type': window ? 'window' : 'screen',
                'name': 'Source $i',
                'thumbnailSize': {'width': 160, 'height': 90},
              },
          ],
        };
      });
    }
    Future<void> event(Map<String, Object> event) => messenger.handlePlatformMessage(
      'FlutterWebRTC.Event',
      const StandardMethodCodec().encodeSuccessEnvelope(event),
      (_) {},
    );
    Future<void> refresh([int from = 0, int to = windows]) async {
      for (var i = from; i < to; i++) {
        await event({'event': 'desktopSourceThumbnailChanged', 'id': '$i', 'thumbnail': _picture()});
      }
      await tester.pump();
    }

    Future<void> decoded() async {
      for (var i = 0; i == 0 || i < 200 && cache.pendingImageCount > 0; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
      }
    }

    final pictures = find.descendant(
      of: find.byType(GridView),
      matching: find.byType(RawImage, skipOffstage: false),
      skipOffstage: false,
    );
    int blank() => tester.widgetList<RawImage>(pictures).where((p) => p.image == null).length;

    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // Windows' own limit (see MemoryTrim), with a chat's pictures already in it.
    cache.clear();
    final limit = cache.maximumSizeBytes;
    cache.maximumSizeBytes = 24 << 20;
    addTearDown(() => cache.maximumSizeBytes = limit);
    final chat = [for (var i = 0; i < 20; i++) MemoryImage(_picture(640, 360))];
    for (final picture in chat) {
      picture.resolve(ImageConfiguration.empty).addListener(ImageStreamListener((image, _) => image.dispose()));
    }
    await decoded();
    int stillThere() => chat.where((picture) => cache.statusForKey(picture).keepAlive).length;
    expect(stillThere(), 20);
    SharedPreferences.setMockInitialValues({});
    final state = AppState(await SharedPreferences.getInstance(), Api('https://test.invalid'));
    addTearDown(state.dispose);
    final voice = _Voice();
    addTearDown(voice.dispose);
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showDialog<void>(context: context, builder: (_) => GoLiveDialog(voice)),
                child: const Text('Share'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Share'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Windows'));
    await tester.pumpAndSettle();
    await refresh();
    await decoded();
    final shown = pictures.evaluate().length;
    expect(shown, greaterThan(5));
    expect(shown, lessThan(windows));
    expect(blank(), 0);
    for (var round = 0; round < 10; round++) {
      await refresh();
      expect(blank(), 0, reason: 'the old preview stays until the new one is ready');
      await decoded();
    }
    expect(stillThere(), 20);
    expect(cache.currentSize, 20 + shown);

    // Scrolled away and back, with no change in between: they're there at once.
    await tester.drag(find.byType(GridView), const Offset(0, -600));
    await tester.pump();
    await decoded();
    await tester.drag(find.byType(GridView), const Offset(0, 600));
    await tester.pump();
    expect(blank(), 0);

    await event({'event': 'desktopSourceRemoved', 'id': '0'});
    await tester.pump();
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(cache.currentSize, stillThere(), reason: 'no preview is left once it has closed');
    await tester.pump(const Duration(seconds: 5));
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
