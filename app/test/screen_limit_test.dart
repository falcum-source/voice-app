import 'dart:async';

import 'package:destinova/api.dart';
import 'package:destinova/main.dart' show AppScope;
import 'package:destinova/state.dart';
import 'package:destinova/ui/screen_share.dart';
import 'package:destinova/voice.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _ScreenApi extends Api {
  _ScreenApi() : super('https://test.invalid', token: 'first');

  final checks = <Completer<bool>>[];

  @override
  Future<bool> isAdmin() {
    final check = Completer<bool>();
    checks.add(check);
    return check.future;
  }
}

void main() {
  testWidgets('a fresh admin check unlocks Windows scaling and ignores stale grants', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('destinova/desktop'),
        (_) async => null,
      );
      SharedPreferences.setMockInitialValues({'highMotionScreen': true, 'screenKbps': 40000});
      final api = _ScreenApi();
      final state = AppState(await SharedPreferences.getInstance(), api)..user = User('me', 'me#0001');
      addTearDown(state.dispose);
      final voice = state.voice;
      expect(voice.canUpscaleScreen, isFalse);
      final refresh = state.refreshScreenAdmin();
      api.checks.last.complete(true);
      await refresh;
      expect(voice.canUpscaleScreen, isTrue);
      final old = state.refreshScreenAdmin();
      final revoke = state.refreshScreenAdmin();
      api.checks.last.complete(false);
      await revoke;
      api.checks[1].complete(true);
      await old;
      expect(voice.canUpscaleScreen, isFalse);
      final stale = state.refreshScreenAdmin();
      api.token = 'second';
      api.checks.last.complete(true);
      await stale;
      expect(voice.canUpscaleScreen, isFalse);
      await tester.pump(const Duration(seconds: 1));
      expect(state.prefs.containsKey('highMotionScreen'), isFalse);
      expect(state.prefs.containsKey('screenKbps'), isFalse);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('Go live enables 1440p on a 1080p screen when the admin check completes', (tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.display.size = const Size(1920, 1080);
    addTearDown(tester.view.display.resetSize);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/mic', 'destinova/desktop']) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(name), (call) async {
        if (call.method == 'getRtpSenderCapabilities') {
          return {'codecs': [], 'headerExtensions': [], 'fecMechanisms': []};
        }
        if (call.method == 'getSources' || call.method == 'getDesktopSources') return {'sources': <Object>[]};
        if (call.method == 'chain') return true;
        return null;
      });
    }
    SharedPreferences.setMockInitialValues({});
    final api = _ScreenApi();
    final state = AppState(await SharedPreferences.getInstance(), api)..user = User('me', 'me#0001');
    addTearDown(state.dispose);
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) =>
                  TextButton(onPressed: () => chooseAndShare(context, state.voice), child: const Text('Share')),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Share'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    SegmentedButton<ScreenQuality> picker() => tester.widget(find.byType(SegmentedButton<ScreenQuality>));
    expect(picker().segments.last.enabled, isFalse);
    api.checks.single.complete(true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(picker().segments.last.enabled, isTrue);
    await tester.tap(find.text('1440p, 60 fps'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(picker().selected, {ScreenQuality.p1440fps60});
    expect(find.textContaining('Upscaled from 1080p to 1440p'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  test('only confirmed Windows admins can upscale a screen or window to 1440p', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      const high = ScreenQuality.p1440fps60;
      expect(VoiceController.fitting(high, 1080), ScreenQuality.p1080fps60);
      expect(VoiceController.fitting(high, 1440), high);
      expect(VoiceController.mayUpscale(admin: false), isFalse);
      expect(VoiceController.mayUpscale(admin: true), isTrue);
      expect(VoiceController.mayUpscale(admin: true, camera: true), isFalse);
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      expect(VoiceController.mayUpscale(admin: true), isFalse);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  test('solo shares keep the original presets and room limits can only lower them', () {
    expect(ScreenQuality.p720fps30.kbps, 3000);
    expect(ScreenQuality.p1080fps60.kbps, 12000);
    expect(ScreenQuality.p1440fps60.kbps, 16000);
    expect(ScreenLimit.none.capKbps(40000), 16000);
    expect(ScreenLimit.forStreams(2).capKbps(30000), 10000);
    expect(ScreenLimit.p720fps60.capKbps(20000), 5000);
    expect(ScreenLimit.p720fps30.capKbps(2000), 2000);
  });

  test('one stream may be 1440p; 2–3 go to 1080p 60, 4–10 to 720p 60, more to 720p 30', () {
    expect(ScreenLimit.forStreams(0), ScreenLimit.none);
    expect(ScreenLimit.forStreams(1), ScreenLimit.none);
    expect(ScreenLimit.forStreams(2), ScreenLimit.p1080fps60);
    expect(ScreenLimit.forStreams(3), ScreenLimit.p1080fps60);
    expect(ScreenLimit.forStreams(4), ScreenLimit.p720fps60);
    expect(ScreenLimit.forStreams(10), ScreenLimit.p720fps60);
    expect(ScreenLimit.forStreams(11), ScreenLimit.p720fps30);
  });

  test('a limit lowers only what is above it', () {
    expect(ScreenLimit.p1080fps60.lowers(1440, 60), isTrue);
    expect(ScreenLimit.p1080fps60.lowers(1080, 60), isFalse);
    expect(ScreenLimit.p720fps60.lowers(720, 30), isFalse);
    expect(ScreenLimit.p720fps30.lowers(720, 60), isTrue);
    expect(ScreenLimit.none.lowers(1440, 60), isFalse);
  });
}
