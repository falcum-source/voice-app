import 'package:destinova/api.dart' show Api;
import 'package:destinova/stream_out.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('2019 iPad starts with two 720p30 feeds and allows 1080p60', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('destinova/device'),
        (call) async => call.method == 'model' ? 'iPad7,11' : null);
    messenger.setMockMethodCallHandler(const MethodChannel('destinova/mic'), (_) async => null);
    Map<Object?, Object?>? config;
    messenger.setMockMethodCallHandler(const MethodChannel('destinova/stream'), (call) async {
      if (call.method != 'start') return null;
      config = call.arguments as Map<Object?, Object?>;
      return 'declined';
    });
    final api = Api('https://example.invalid');
    final out = StreamOut.instance;
    await out.load();
    expect(out.preferLightCapture, isTrue);
    expect(out.quality, StreamQuality.p720);
    out.localOnly = true;
    out.replayEnabled = true;
    await out.selectLayout(ReplayLayout.both);
    expect(out.portraitQuality, StreamQuality.p720);
    await tester.runAsync(() async {
      expect(await out.start(api: api), isNull);
    });
    expect(config?['width'], 1280);
    expect(config?['height'], 720);
    expect(config?['fps'], 30);
    expect(config?['bitrate'], 6000000);
    expect(config?['vertical1080'], false);
    expect(config?['limitCaptureBuffers'], true);
    await out.saveCaptureQuality(StreamQuality.p1080fps60);
    await out.saveCaptureQuality(StreamQuality.p1080fps60, secondary: true);
    expect(out.captureQuality, StreamQuality.p1080fps60);
    expect(out.portraitQuality, StreamQuality.p1080fps60);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}
