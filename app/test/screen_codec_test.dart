import 'dart:async';

import 'package:destinova/api.dart';
import 'package:destinova/main.dart' show AppScope;
import 'package:destinova/screen_sender_stats.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/screen_share.dart';
import 'package:destinova/ui/theme.dart' show DropdownBox, isTestApp;
import 'package:destinova/ui/voice_view.dart' show showStreamHealth;
import 'package:destinova/voice.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show StatsReport;
import 'package:livekit_client/livekit_client.dart' show MediaDevice;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Voice extends VoiceController {
  bool live = true;
  int starts = 0, qualityChanges = 0;
  String? sharedId;
  bool? sharedWindow;
  final cameraList = Completer<List<MediaDevice>>();

  @override
  Future<List<MediaDevice>> cameras() => cameraList.future;

  @override
  bool get sharingScreen => live;

  @override
  ({String? sourceId, String? cameraId, String? label, bool window})? get liveSource =>
      live ? (sourceId: 'desk', cameraId: null, label: 'Display 1', window: false) : null;

  @override
  Future<void> setScreenShare(
    bool on, {
    String? sourceId,
    bool window = false,
    String? cameraId,
    String? label,
    ScreenQuality? quality,
    bool? withSound,
    bool fresh = false,
  }) async {
    expect(on, isTrue);
    expect(fresh, isTrue);
    sharedId = sourceId;
    sharedWindow = window;
    starts++;
  }

  @override
  Future<void> setLiveScreenQuality(ScreenQuality quality) async => qualityChanges++;
}

Future<_Voice> _mount(
  WidgetTester tester, {
  Size size = const Size(1280, 800),
  double scale = 1,
  bool failFirst = false,
  String screenId = 'desk',
  Completer<List<Object>>? windowSize,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/mic', 'destinova/desktop']) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(name), (call) async {
      switch (call.method) {
        case 'getRtpSenderCapabilities':
          return {
            'codecs': [
              for (final codec in ['AV1', 'H265', 'H264']) {'mimeType': 'video/$codec', 'clockRate': 90000},
            ],
            'headerExtensions': [],
            'fecMechanisms': [],
          };
        case 'getDesktopSources':
          if (failFirst) {
            failFirst = false;
            throw PlatformException(code: 'not_ready');
          }
          final window = (call.arguments['types'] as List).contains('window');
          return {
            'sources': [
              {
                'id': window ? '42' : screenId,
                'type': window ? 'window' : 'screen',
                'name': window ? 'Game window' : 'Display 1',
                'thumbnailSize': {'width': 160, 'height': 90},
              },
            ],
          };
        case 'windowSize':
          return windowSize?.future;
        case 'getSources':
          return {'sources': []};
        case 'chain':
          return true;
        default:
          return null;
      }
    });
  }
  final state = AppState(await SharedPreferences.getInstance(), Api('https://test.invalid'));
  addTearDown(state.dispose);
  final voice = _Voice();
  addTearDown(voice.dispose);
  await tester.pumpWidget(
    AppScope(
      state: state,
      child: MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => Column(
              children: [
                TextButton(onPressed: () => chooseAndShare(context, voice), child: const Text('Share')),
                TextButton(onPressed: () => showStreamHealth(context, voice), child: const Text('Stats')),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump(const Duration(seconds: 1));
  return voice;
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump();
}

void main() {
  const key = isTestApp ? 'testScreenCodec' : 'screenCodec';
  final windows = TargetPlatformVariant.only(TargetPlatform.windows);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('Automatic keeps AV1 first, manual choices leave the compatibility fallback available', () {
    expect(ScreenCodec.auto.preferred, ['av1', 'h265']);
    expect(ScreenCodec.h265.preferred, ['h265']);
    expect(ScreenCodec.av1.preferred, ['av1']);
    expect(ScreenCodec.h264.preferred, isEmpty);
  });

  test('Each layer uses its own codec and receiver when several codecs are in the same report', () {
    final layers = ScreenSenderStats.read([
      StatsReport('other', 'codec', 0, {'mimeType': 'video/H264'}),
      StatsReport('audio', 'outbound-rtp', 0, {'kind': 'audio', 'bytesSent': 60000}),
      StatsReport('p', 'outbound-rtp', 3000, {
        'codecId': 'main',
        'remoteId': 'remote-screen',
        'kind': 'video',
        'rid': 'f',
        'bytesSent': '4100000',
        'targetBitrate': '10800000',
        'packetsSent': 1800,
        'framesPerSecond': '60',
        'frameWidth': '1920',
        'frameHeight': '1080',
        'qualityLimitationReason': 'none',
        'encoderImplementation': 'WMF_AV1 (driver)',
      }),
      StatsReport('main', 'codec', 0, {'mimeType': 'video/AV1'}),
      StatsReport('rtx', 'codec', 0, {'mimeType': 'video/rtx'}),
      StatsReport('resend', 'outbound-rtp', 3000, {'codecId': 'rtx', 'bytesSent': 90000}),
      StatsReport('remote-other', 'remote-inbound-rtp', 3000, {'packetsLost': '10'}),
      StatsReport('remote-screen', 'remote-inbound-rtp', 3000, {'packetsLost': '0'}),
      StatsReport('v', 'outbound-rtp', 3000, {
        'codecId': 'other',
        'mediaType': 'video',
        'rid': 'q',
        'bytesSent': 'NaN',
        'targetBitrate': 'Infinity',
        'framesPerSecond': 'Infinity',
      }),
    ]);
    expect(layers, hasLength(2));
    final main = layers.first;
    expect(StreamHealth.sentCodec(main.mimeType, main.encoderImplementation), 'AV1');
    expect(main.timestamp, 3000);
    expect(main.rid, 'f');
    expect(main.qualityLimitationReason, 'none');
    expect(main.packetsLost, 0);
    expect(main.packetsSent, 1800);
    expect(main.bytesSent, 4100000);
    expect(main.requestedKbps, 10800);
    expect((main.frameWidth, main.frameHeight, main.framesPerSecond), (1920, 1080, 60));
    expect(layers.last.mimeType, 'video/H264');
    expect(layers.last.bytesSent, isNull);
    expect(layers.last.requestedKbps, isNull);
    expect(layers.last.framesPerSecond, isNull);
    expect(layers.last.packetsLost, isNull);
  });

  test('a temporarily scaled screen keeps its real size without counting the camera or an old share', () {
    final layers = ScreenSenderStats.read([
      StatsReport('camera', 'media-source', 0, {'kind': 'video', 'trackIdentifier': 'webcam'}),
      StatsReport('display', 'media-source', 0, {
        'kind': 'video',
        'trackIdentifier': 'screen',
        'width': '1920',
        'height': '1080',
        'framesPerSecond': '60',
      }),
      StatsReport('camera-out', 'outbound-rtp', 0, {
        'mediaSourceId': 'camera', 'encoderImplementation': 'libvpx', 'framesEncoded': 800,
      }),
      StatsReport('old', 'outbound-rtp', 0, {'framesEncoded': 250}),
      StatsReport('screen-out', 'outbound-rtp', 0, {
        'mediaSourceId': 'display',
        'encoderImplementation': 'WMF_AV1 (driver)',
        'framesEncoded': '90',
        'framesPerSecond': '30',
        'frameWidth': '1280',
        'frameHeight': '720',
      }),
    ], trackId: 'screen');
    final screen = layers.single;
    expect(screen.id, 'screen-out');
    expect((screen.capturedFps, screen.framesPerSecond, screen.framesEncoded), (60, 30, 90));
    expect(screen.sourceSize(1, desktopHeight: 1080), (short: 1080, long: 1920));
    expect(screen.sourceSize(1, desktopHeight: 720), (short: 720, long: 1280));
    expect(screen.sourceSize(1), (short: 720, long: 1280));
    expect(screen.sourceSize(2, desktopHeight: 1080), (short: 1440, long: 2560));
    expect(screen.sourceSize(1, desktopHeight: 1440), (short: 1080, long: 1920));
    expect(StreamHealth.sentCodec(screen.mimeType, screen.encoderImplementation), 'AV1');
  });

  test('a sender without source details uses its own frame size and never blames capture without evidence', () {
    final screen = ScreenSenderStats.read([
      StatsReport('out', 'outbound-rtp', 10, {'frameWidth': '540', 'frameHeight': '960'}),
    ], trackId: 'screen').single;
    expect(screen.sourceSize(1, desktopHeight: 1080), (short: 540, long: 960));
    expect(screen.capturedFps, isNull);
    const sent = StreamHealth(level: StreamLevel.poor, targetFps: 60, fps: 24);
    const captured = StreamHealth(level: StreamLevel.poor, targetFps: 60, fps: 24, capturedFps: 28);
    expect(sent.advice, contains('sending 24 of 60 fps'));
    expect(captured.advice, contains('Capture is running at 28 of 60 fps'));
  });

  test('a stream is judged by the pictures there were to send, not by a rate the game never reached', () {
    expect(VoiceController.reachableFps(60, 45), 45);
    expect(VoiceController.reachableFps(60, 61), 60);
    expect(VoiceController.reachableFps(30, 60), 30);
    expect(VoiceController.reachableFps(60, null), 60);
    expect(VoiceController.reachableFps(60, 0), 60); // capture tells nothing yet
  });

  test('first-minute readings start when sending, stay bounded, and reset for the next stream', () {
    final startup = StreamStartup();
    const waiting = StreamHealth(level: StreamLevel.waiting, targetFps: 60);
    const good = StreamHealth(level: StreamLevel.good, targetFps: 60, kbps: 11000);
    startup.add(Duration.zero, waiting);
    expect(startup.samples, isEmpty);
    for (var t = 100; t < 300; t += 5) {
      startup.add(Duration(seconds: t), good);
      startup.add(Duration(seconds: t + 1), good); // extra check from a room event
    }
    expect(startup.samples.map((s) => s.seconds), [for (var i = 0; i < 60; i += 5) i]);
    startup.clear();
    expect(startup.samples, isEmpty);
    startup.add(const Duration(seconds: 301), good);
    startup.add(const Duration(seconds: 361), good);
    expect(startup.samples.single.seconds, 0);
  });

  testWidgets('a sharer can review an early drop after the stream has recovered', (tester) async {
    final voice = await _mount(tester, size: const Size(360, 540), scale: 1.35);
    String? copied;
    var denied = true;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method != 'Clipboard.setData') return null;
      if (denied) throw PlatformException(code: 'denied');
      copied = call.arguments['text'] as String;
      return null;
    });
    const slow = StreamHealth(
      level: StreamLevel.fair, heldBack: 'upload', codec: 'AV1',
      width: 1920, height: 1080, fps: 45, targetFps: 60, kbps: 1600,
      requestedKbps: 2000, targetKbps: 12000,
    );
    const normal = StreamHealth(
      level: StreamLevel.good, codec: 'AV1', width: 1920, height: 1080,
      fps: 60, capturedFps: 61, targetFps: 60, kbps: 11000, requestedKbps: 11400, targetKbps: 12000,
    );
    voice.screenStartup.add(const Duration(seconds: 10), slow);
    voice.screenStartup.add(const Duration(seconds: 15), normal);
    voice.screenHealth.value = normal;
    await _tap(tester, find.text('Stats'));
    expect(find.text('WebRTC target'), findsOneWidget);
    expect(find.text('Capture'), findsOneWidget);
    expect(find.text('11.4 Mbit/s'), findsOneWidget);
    await tester.ensureVisible(find.text('First minute'));
    await _tap(tester, find.text('First minute'));
    final readings = find.textContaining('Start · AV1');
    final text = tester.widget<Text>(readings).data!;
    expect(text, contains('1.6 Mbit/s sent · 2.0 Mbit/s target · 12.0 Mbit/s limit · Upload limited'));
    expect(text, contains('+5s · AV1 · 1920 × 1080 · 60 fps · 61 fps captured'));
    expect(text, isNot(contains('Display 1')));
    expect(find.ancestor(of: readings, matching: find.byType(SelectionArea)), findsOneWidget);
    await _tap(tester, find.text('Copy readings'));
    expect(find.textContaining('Couldn’t copy'), findsOneWidget);
    expect(copied, isNull);
    denied = false;
    await _tap(tester, find.text('Copy readings'));
    expect(copied, text);
    expect(find.text('Copied'), findsOneWidget);
    voice.screenStartup.add(const Duration(seconds: 20), normal);
    voice.screenHealth.value = slow;
    await tester.pumpAndSettle();
    expect(find.text('Copy readings'), findsOneWidget);
    expect(find.textContaining('+10s · AV1'), findsOneWidget);
    expect(tester.takeException(), isNull);
    voice.screenStartup.clear();
    voice.screenHealth.value = null;
    await tester.pumpAndSettle();
    expect(find.text('First minute'), findsNothing);
    expect(readings, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: windows);

  test('health reads the actual codec and skips unknown or malformed counters', () {
    expect(StreamHealth.sentCodec('video/H265;profile-id=1', 'WMF_AV1'), 'H.265');
    expect(StreamHealth.sentCodec('video/VP8', null), 'VP8');
    expect(StreamHealth.sentCodec(null, 'WMF_AV1 (encoder)'), 'AV1');
    expect(StreamHealth.sentCodec('video/rtx', null), isNull);
    expect(StreamHealth.rateCounts('WMF_H264'), isNull);
    expect(StreamHealth.rateCounts('turned down x times, 10 frames left out'), isNull);
    expect(StreamHealth.rateCounts('WMF_AV1 (driver; held to 12.0 Mbit/s: turned down 2 times, 14 frames left out)'), (
      reductions: 2,
      skipped: 14,
    ));
  });

  testWidgets('Cancel discards a codec choice. Apply switches the same source just once', (tester) async {
    final voice = await _mount(tester);
    final prefs = await SharedPreferences.getInstance();
    final picker = find.byType(DropdownBox<ScreenCodec>);
    for (final cancel in [true, false]) {
      await _tap(tester, find.text('Share'));
      expect(tester.widget<DropdownBox<ScreenCodec>>(picker).value, ScreenCodec.auto);
      await _tap(tester, picker);
      await _tap(tester, find.text('H.265').last);
      expect(tester.widget<DropdownBox<ScreenCodec>>(picker).value, ScreenCodec.h265);
      expect(voice.screenCodec, ScreenCodec.auto);
      await _tap(tester, find.text(cancel ? 'Cancel' : 'Apply'));
      if (cancel) {
        expect(voice.starts, 0);
        expect(prefs.containsKey(key), isFalse);
      }
    }
    expect(prefs.getString(key), 'h265');
    expect(voice.screenCodec, ScreenCodec.h265);
    expect(voice.starts, 1);
    expect(voice.sharedId, 'desk');
    expect(voice.sharedWindow, isFalse);
    expect(voice.qualityChanges, 0);
    await _tap(tester, find.text('Share'));
    await _tap(tester, find.text('Apply'));
    expect(voice.starts, 1);
    expect(voice.qualityChanges, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: windows);

  testWidgets('Stopping while the picker is open never restarts sharing', (tester) async {
    final voice = await _mount(tester);
    await _tap(tester, find.text('Share'));
    await _tap(tester, find.byType(DropdownBox<ScreenCodec>));
    await _tap(tester, find.text('H.264').last);
    voice.live = false;
    await _tap(tester, find.text('Apply'));
    expect(voice.starts, 0);
    expect(voice.screenCodec, ScreenCodec.auto);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: windows);

  testWidgets('An old picker cannot start sharing after switching calls', (tester) async {
    final voice = await _mount(tester);
    voice.live = false;
    await _tap(tester, find.text('Share'));
    await voice.leave(switching: true);
    await _tap(tester, find.text('Go live').last);
    expect(voice.starts, 0);
    expect(voice.qualityChanges, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: windows);

  testWidgets('An unavailable source list can be retried without leaving the dialog', (tester) async {
    final voice = await _mount(tester, failFirst: true);
    await _tap(tester, find.text('Share'));
    expect(find.text('Display 1'), findsNothing);
    await _tap(tester, find.text('Refresh list'));
    expect(find.text('Display 1'), findsOneWidget);
    expect(find.text('Refresh list'), findsNothing);
    expect(voice.starts, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: windows);

  testWidgets('A disconnected live display is never replaced without a new selection', (tester) async {
    final voice = await _mount(tester, screenId: 'other');
    await _tap(tester, find.text('Share'));
    expect(find.text('Display 1'), findsOneWidget);
    final apply = find.widgetWithText(FilledButton, 'Apply');
    expect(tester.widget<FilledButton>(apply).onPressed, isNull);
    await _tap(tester, find.text('Display 1'));
    await _tap(tester, apply);
    expect(voice.starts, 1);
    expect(voice.sharedId, 'other');
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: windows);

  testWidgets('A late camera result never changes the selected screen', (tester) async {
    final voice = await _mount(tester);
    voice.live = false;
    await _tap(tester, find.text('Share'));
    await _tap(tester, find.text('Camera'));
    await _tap(tester, find.text('Screens'));
    voice.cameraList.complete([const MediaDevice('cam', 'Camera 1', 'videoinput', null)]);
    await tester.pump();
    expect(find.text('Display 1'), findsOneWidget);
    await _tap(tester, find.text('Go live').last);
    expect(voice.starts, 1);
    expect(voice.sharedId, 'desk');
    expect(voice.sharedWindow, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: windows);

  testWidgets('A pending window check cannot start sharing the whole desktop', (tester) async {
    final size = Completer<List<int>>();
    final voice = await _mount(tester, windowSize: size);
    voice.live = false;
    await _tap(tester, find.text('Share'));
    await _tap(tester, find.text('Windows'));
    await _tap(tester, find.text('Game window'));
    await _tap(tester, find.text('Go live').last);
    await _tap(tester, find.text('Screens'));
    size.complete([1920, 1080]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(voice.starts, 0);
    expect(find.text('Display 1'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: windows);

  testWidgets('Slow permission checks keep the selected window and warn before sharing elevated apps', (tester) async {
    final size = Completer<List<Object>>();
    final voice = await _mount(tester, windowSize: size);
    voice.live = false;
    await _tap(tester, find.text('Share'));
    await _tap(tester, find.text('Windows'));
    await _tap(tester, find.text('Game window'));
    await _tap(tester, find.text('Go live').last);
    size.complete([1920, 1080, true]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(voice.starts, 0);
    expect(find.textContaining('runs as administrator'), findsOneWidget);
    await _tap(tester, find.text('Go live').last);
    expect(voice.starts, 1);
    expect(voice.sharedWindow, isTrue);
    expect(voice.sharedId, '42');
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: windows);

  testWidgets('Small Windows settings and sender statistics support larger text', (tester) async {
    SharedPreferences.setMockInitialValues({key: 'h265'});
    final voice = await _mount(tester, size: const Size(660, 480), scale: 1.35);
    await _tap(tester, find.text('Share'));
    expect(voice.screenCodec, ScreenCodec.h265);
    expect(voice.uploadHint(ScreenQuality.p1080fps60), contains('12 Mbit/s for the full picture'));
    expect(voice.uploadHint(ScreenQuality.p1080fps60), contains('4.5 Mbit/s'));
    expect(voice.uploadHint(ScreenQuality.p1080fps60, limit: ScreenLimit.p1080fps60), contains('10 Mbit/s'));
    expect(find.text('Display 1'), findsOneWidget);
    await _tap(tester, find.text('Cancel'));
    voice.screenHealth.value = const StreamHealth(
      level: StreamLevel.good,
      width: 1920,
      height: 1080,
      fps: 60,
      targetFps: 60,
      kbps: 11000,
      targetKbps: 12000,
      codec: 'AV1',
      onGraphicsCard: true,
      encoderTotals: (reductions: 2, skipped: 14),
    );
    await _tap(tester, find.text('Stats'));
    expect(find.text('AV1'), findsOneWidget);
    expect(find.text('2 rate reductions, 14 frames skipped'), findsOneWidget);
    expect(find.text('11.0 Mbit/s now, limit 12.0 Mbit/s'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: windows);
}
