import 'package:destinova/desktop.dart';
import 'package:destinova/memory_trim.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/pc_pip.dart';
import 'package:destinova/ui/screen_share.dart';
import 'package:destinova/ui/window_active.dart' show watchWindowActive;
import 'package:destinova/voice.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show MediaStream, MediaStreamTrack;
import 'package:livekit_client/livekit_client.dart' show RemoteVideoTrack, TrackSource, VideoTrack, VideoTrackRenderer;
import 'package:material_ui/material_ui.dart';

class _Track extends Fake implements VideoTrack {}

class _Stream extends Fake implements MediaStream {
  _Stream(this.id);
  @override
  final String id;
  @override
  String get ownerTag => 'remote';
}

class _MediaTrack extends Fake implements MediaStreamTrack {
  @override
  String get id => 'video';
}

class _App extends Fake implements AppState {
  _App(this.voice);
  @override
  final _Call voice;
}

class _Call extends Fake with ChangeNotifier implements VoiceController {
  @override
  bool connected = true;
  @override
  final screens = <SharedScreen>[];
  bool watching = true;
  @override
  StreamView streamViewOf(String userId) => StreamView.auto;
  @override
  bool isWatching(String id) => watching && (id == 'chosen' || id == 'other');
  void update() => notifyListeners();
}

void main() {
  testWidgets('Windows disposes each WebRTC texture once, including a replacement while covered', (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    const channel = MethodChannel('FlutterWebRTC.Method');
    final live = <int, String>{};
    final disposed = <int>[];
    var created = 0;
    messenger.setMockMethodCallHandler(const MethodChannel('FlutterWebRTC.Event'), (_) async => null);
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'createVideoRenderer':
          final id = ++created;
          messenger.setMockMethodCallHandler(MethodChannel('FlutterWebRTC/Texture$id'), (_) async => null);
          live[id] = '';
          return {'textureId': id};
        case 'videoRendererSetSrcObject':
          live[call.arguments['textureId'] as int] = call.arguments['streamId'] as String;
        case 'videoRendererDispose':
          final id = call.arguments['textureId'] as int;
          live.remove(id);
          disposed.add(id);
      }
      return null;
    });
    watchWindowActive();
    MemoryTrim.start();
    final voice = _Call();
    void publish(String id) {
      final track = RemoteVideoTrack(TrackSource.screenShareVideo, _Stream(id), _MediaTrack());
      addTearDown(track.dispose);
      voice.screens
        ..clear()
        ..add(SharedScreen(id: 'chosen', name: 'Same person', track: track, isYou: false));
      voice.update();
    }

    addTearDown(() => Desktop.covered.value = false);
    // flutter_webrtc waits for EventChannel cancellation before releasing
    // the native texture. That future can complete outside the frame loop.
    Future<void> settleTexture() async {
      await tester.pumpAndSettle();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
    }

    publish('first');
    await tester.pumpWidget(
      MaterialApp(
        home: WatchedScreenPage(
          voice: voice,
          userId: 'chosen',
          builder: (s) => AtChosenCopy(voice, s.id, VideoTrackRenderer(s.track)),
        ),
      ),
    );
    await settleTexture();
    expect(live, {1: 'first'});
    publish('second');
    await settleTexture();
    expect(live, {2: 'second'});
    Desktop.covered.value = true;
    await tester.pump(const Duration(seconds: 19));
    expect(live, {2: 'second'});
    await tester.pump(const Duration(seconds: 1));
    await settleTexture();
    expect(live, isEmpty);
    publish('third');
    await settleTexture();
    expect(created, 2);
    Desktop.covered.value = false;
    await settleTexture();
    expect(live, {3: 'third'});
    await tester.pumpWidget(const SizedBox());
    await settleTexture();
    expect(live, isEmpty);
    expect(disposed, [1, 2, 3]);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('a page transition never invites a mini player while the call is visible', (tester) async {
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: nav,
        home: ScreensOnView(
          child: Builder(builder: (context) => Text(ScreensOnView.hidden(context) ? 'Paused' : 'Playing')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(screensOnView.value, 1);
    nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => const Text('Settings')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.text('Playing'), findsOneWidget);
    expect(screensOnView.value, 1);
    await tester.pumpAndSettle();
    expect(find.text('Paused', skipOffstage: false), findsOneWidget);
    expect(screensOnView.value, 0);
    nav.currentState!.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.text('Playing'), findsOneWidget);
    expect(screensOnView.value, 1);
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    expect(screensOnView.value, 0);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('PiP waits for full-screen exit and keeps the selected stream through a track gap', (tester) async {
    final voice = _Call()..screens.add(SharedScreen(id: 'other', name: 'Other', track: _Track(), isYou: false));
    final app = _App(voice);
    final nav = GlobalKey<NavigatorState>();
    final messenger = tester.binding.defaultBinaryMessenger;
    const channel = MethodChannel('window_manager');
    final measurements = <bool>[];
    var exited = false;
    var width = 1210.0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'isMaximized') return false;
      if (call.method == 'setBounds') width = call.arguments['width'] as double;
      if (call.method == 'getBounds') {
        measurements.add(exited);
        return {'x': 70.0, 'y': 80.0, 'width': width, 'height': width * 9 / 16};
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: nav,
        builder: (_, child) => PcPipHost(app, child: child!),
        home: const Text('Call'),
      ),
    );
    final route = MaterialPageRoute<void>(builder: (_) => const Text('Full screen'));
    nav.currentState!.push(route);
    route.completed.then((_) => exited = true);
    await tester.pumpAndSettle();
    final entry = PcPip.fromFullScreen(tester.element(find.text('Full screen')), voice, 'chosen');
    await tester.pump();
    expect(measurements, isEmpty);
    for (var i = 0; i < 10 && !exited; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(exited, isTrue);
    await entry;
    await tester.pump();
    expect(measurements, [true, true]);
    expect(PcPip.on.value, isTrue);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    voice.watching = false;
    voice.update();
    await tester.pumpAndSettle();
    expect(PcPip.on.value, isFalse);
    expect(find.text('Call'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('a stream ending during PiP entry restores the normal Windows window', (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    const channel = MethodChannel('window_manager');
    final onTop = <bool>[];
    final widths = <double>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'getBounds':
          return {'x': 70.0, 'y': 80.0, 'width': 1210.0, 'height': 756.0};
        case 'isMaximized':
          return false;
        case 'setBounds':
          widths.add(call.arguments['width'] as double);
          if (widths.length == 1) await PcPip.leave();
        case 'setAlwaysOnTop':
          onTop.add(call.arguments['isAlwaysOnTop'] as bool);
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await PcPip.enter();
    expect(PcPip.on.value, isFalse);
    expect(onTop, [true, false]);
    expect(widths, [480, 1210]);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('full screen follows a replacement, releases hidden video and closes only its own route', (tester) async {
    final voice = _Call();
    final visible = ValueNotifier(true);
    final nav = GlobalKey<NavigatorState>();
    SharedScreen share(String id, String label) => SharedScreen(id: id, name: label, track: _Track(), isYou: false);
    voice.screens.addAll([share('other', 'Other'), share('chosen', 'AV1')]);
    var builds = 0;
    await tester.pumpWidget(MaterialApp(navigatorKey: nav, home: const Text('Call')));
    nav.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => ValueListenableBuilder<bool>(
          valueListenable: visible,
          builder: (_, on, child) => TickerMode(enabled: on, child: child!),
          child: WatchedScreenPage(
            voice: voice,
            userId: 'chosen',
            builder: (s) {
              builds++;
              return Text(s.name);
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('AV1'), findsOneWidget);
    final initial = builds;
    voice.update();
    await tester.pump();
    expect(builds, initial);
    voice.screens.removeLast();
    voice.update();
    await tester.pump();
    expect(find.text('AV1'), findsNothing);
    expect(find.text('Other'), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    voice.screens.insert(0, share('chosen', 'VP8'));
    voice.update();
    await tester.pumpAndSettle();
    expect(find.text('VP8'), findsOneWidget);
    visible.value = false;
    await tester.pump();
    expect(find.text('VP8', skipOffstage: false), findsNothing);
    voice.screens[0] = share('chosen', 'AV1 again');
    voice.update();
    visible.value = true;
    await tester.pump();
    expect(find.text('AV1 again'), findsOneWidget);
    voice.watching = false;
    voice.update();
    voice.update();
    await tester.pumpAndSettle();
    expect(find.text('Call'), findsOneWidget);
    expect(nav.currentState!.canPop(), isFalse);
    voice.dispose();
    visible.dispose();
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
