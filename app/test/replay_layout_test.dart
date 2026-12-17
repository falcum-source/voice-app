import 'package:destinova/api.dart' show Api;
import 'package:destinova/stream_out.dart';
import 'package:destinova/stream_overlay.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('iOS sends separate wide and vertical scenes for one replay session', (tester) async {
    SharedPreferences.setMockInitialValues({
      'streamOut.overlay': '[{"id":"a","kind":"camera","url":"https://vdo.ninja/?view=wide"}]',
      'streamOut.overlay.vertical':
          '[{"id":"b","kind":"camera","url":"https://vdo.ninja/?view=tall",'
          '"x":0.1,"y":0.25,"size":0.2,"aspect":1.5}]',
    });
    final messenger = tester.binding.defaultBinaryMessenger;
    const channel = MethodChannel('destinova/stream');
    const mic = MethodChannel('destinova/mic');
    Map<Object?, Object?>? config;
    messenger.setMockMethodCallHandler(mic, (_) async => null);
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'start') return null;
      config = call.arguments as Map<Object?, Object?>;
      return 'declined';
    });
    messenger.setMockMethodCallHandler(const MethodChannel('destinova/device'), (_) async => 'iPad13,8');
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => '/tmp/replay-layout-test',
    );
    final api = Api('https://example.invalid');
    final out = StreamOut.instance;
    await out.load();
    out.localOnly = true;
    out.replayEnabled = true;
    expect(out.layout, ReplayLayout.wide);
    await out.selectLayout(ReplayLayout.vertical);
    expect(out.captureSize, (width: 1440, height: 2560));
    expect(out.fit, StreamFit.bars);
    expect(out.scene.aspect, 9 / 16);
    await out.save(fit: StreamFit.crop, portrait: true);
    await tester.runAsync(() async {
      expect(await out.start(api: api), isNull);
    });
    expect(config?['width'], 1440);
    expect(config?['height'], 2560);
    expect(config?['fit'], 'crop');
    expect((config?['cameras'] as List).single['view'], 'tall');
    expect(config?.containsKey('dualReplay'), isFalse);
    await out.selectLayout(ReplayLayout.both);
    expect(out.captureSize, (width: 2560, height: 1440));
    expect(out.scene, StreamOverlay.instance);
    expect(out.fit, StreamFit.stretch);
    await tester.runAsync(() async {
      expect(await out.start(api: api), isNull);
    });
    expect(config?['dualReplay'], true);
    expect(config?['width'], 2560);
    expect(config?['height'], 1440);
    expect(config?['verticalFit'], 'crop');
    expect((config?['cameras'] as List).single['view'], 'wide');
    final camera = (config?['verticalCameras'] as List).single;
    expect(camera['view'], 'tall');
    expect(config?['vertical1080'], true);
    expect(camera['rect'], [108, 480, 576, 384]);
    await out.saveCaptureQuality(StreamQuality.p1080fps60);
    await out.saveCaptureQuality(StreamQuality.p720, secondary: true);
    await tester.runAsync(() async {
      expect(await out.start(api: api), isNull);
    });
    expect(config?['width'], 1920);
    expect(config?['height'], 1080);
    expect(config?['fps'], 60);
    expect(config?['vertical1080'], false);
    expect((config?['verticalCameras'] as List).single['rect'], [72, 320, 384, 256]);
    out.localOnly = false;
    expect(out.layout, ReplayLayout.wide);
    out.localOnly = true;
    out.replayEnabled = false;
    expect(out.dual, isFalse);
    out.replayEnabled = true;
    expect(out.dual, isTrue);
    expect((await SharedPreferences.getInstance()).getString('streamOut.localLayout'), 'both');
    out.localOnly = false;
    await out.save(site: StreamSite.youtube, key: 'main-key', quality: StreamQuality.p1080fps60);
    await out.saveCaptureQuality(StreamQuality.p1080fps60, secondary: true);
    out.replayEnabled = false;
    await out.selectLayout(ReplayLayout.vertical);
    await tester.runAsync(() async {
      expect(await out.start(api: api), isNull);
    });
    expect(config?['url'], StreamSite.youtube.server);
    expect(config?['name'], 'main-key');
    expect(config?['width'], 1080);
    expect(config?['height'], 1920);
    expect(config?['fps'], 60);
    expect(config?['replaySeconds'], 0);
    expect(config?.containsKey('verticalKey'), false);

    await out.selectLayout(ReplayLayout.both);
    expect(await out.start(api: api), contains('vertical YouTube stream key'));
    expect(await out.start(api: api, verticalKey: 'main-key'), contains('different key'));
    await tester.runAsync(() async {
      expect(await out.start(api: api, verticalKey: 'portrait-key'), isNull);
    });
    expect(config?['dualReplay'], false);
    expect(config?['verticalKey'], 'portrait-key');
    out.replayEnabled = true;
    await tester.runAsync(() async {
      expect(await out.start(api: api, verticalKey: 'portrait-key'), isNull);
    });
    expect(config?['dualReplay'], true);
    expect(config?['vertical1080'], true);
    expect(config?['verticalKey'], 'portrait-key');
    expect(config?['name'], 'main-key');
    expect(config?['width'], 1920);
    expect(config?['height'], 1080);
    expect(config?['fps'], 60);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}
