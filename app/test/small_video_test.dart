import 'package:destinova/state.dart';
import 'package:destinova/ui/mini_player.dart';
import 'package:destinova/ui/pc_pip.dart';
import 'package:destinova/voice.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show MediaStream, MediaStreamTrack, RTCVideoView;
import 'package:livekit_client/livekit_client.dart' show RemoteVideoTrack, TrackSource;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Stream extends Fake implements MediaStream {
  @override
  String get id => 'stream';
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
  @override
  String? get preferredScreen => null;
  @override
  bool isWatching(String id) => true;
  void stop() {
    screens.clear();
    notifyListeners();
  }
}

/// The Windows app makes half-size pictures of a big stream shown small: it has to hear how wide the mini player and
/// picture in picture show it, at every change, and when neither does any more (.github/lighter-video-drawing.ps1).
void main() {
  late List<(int, int)> told; // the screen's pixels, and Flutter's

  Future<_Call> open(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    told = [];
    final messenger = tester.binding.defaultBinaryMessenger;
    for (final name in ['FlutterWebRTC.Event', 'FlutterWebRTC/Texture1', 'FlutterWebRTC/Texture2',
        'FlutterWebRTC/Texture3', 'window_manager']) {
      messenger.setMockMethodCallHandler(MethodChannel(name), (_) async => null);
    }
    var textures = 0;
    messenger.setMockMethodCallHandler(const MethodChannel('FlutterWebRTC.Method'), (call) async {
      if (call.method == 'createVideoRenderer') return {'textureId': ++textures};
      if (call.method == 'destinovaSmallVideo') {
        told.add((call.arguments['pixels'] as int, call.arguments['box'] as int));
      }
      return null;
    });
    // 800 by 600 on a screen at 150%.
    tester.view.devicePixelRatio = 1.5;
    tester.view.physicalSize = const Size(1200, 900);
    addTearDown(tester.view.reset);
    final track = RemoteVideoTrack(TrackSource.screenShareVideo, _Stream(), _MediaTrack());
    addTearDown(track.dispose);
    final voice = _Call()..screens.add(SharedScreen(id: 'chosen', name: 'Someone', track: track, isYou: false));
    final app = _App(voice);
    await tester.pumpWidget(
      MaterialApp(
        home: PcPipHost(app, child: Stack(children: [MiniPlayer(app, onOpen: () {})])),
      ),
    );
    await tester.pump();
    return voice;
  }

  testWidgets('the mini player says how wide it is, also resized, and when it goes', (tester) async {
    final voice = await open(tester);
    if (defaultTargetPlatform != TargetPlatform.windows) {
      expect(told, isEmpty);
      return;
    }
    expect(told, [(480, 320)]);
    await tester.pump();
    expect(told, hasLength(1)); // nothing changed
    // The half-size picture only looks the same drawn like this (LiveKit's choice).
    expect(tester.widget<RTCVideoView>(find.byType(RTCVideoView)).filterQuality, FilterQuality.medium);

    // Its top left corner pulled out by 160.
    final corner = tester.getTopLeft(find.byType(Tooltip).first) + const Offset(6, 6);
    final pull = await tester.startGesture(corner, kind: PointerDeviceKind.mouse);
    await pull.moveBy(const Offset(-160, 0));
    await tester.pump();
    await pull.up();
    await tester.pump(const Duration(seconds: 1)); // not the start of a double click any more
    expect(told.last, (720, 480));

    // The window goes to a screen at 100%.
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 600);
    await tester.pump();
    expect(told.last, (480, 480));

    voice.stop();
    await tester.pump();
    expect(told.last, (0, 0));
  }, variant: const TargetPlatformVariant({TargetPlatform.windows, TargetPlatform.linux}));

  testWidgets('picture in picture takes over from the mini player and gives it back', (tester) async {
    final voice = await open(tester);
    addTearDown(() => PcPip.on.value = false);
    final before = told.last;
    PcPip.on.value = true;
    await tester.pump();
    await tester.pump();
    expect(told.last, (1200, 800)); // the whole window
    PcPip.on.value = false;
    await tester.pump();
    await tester.pump();
    expect(told.last, before);
    voice.stop();
    await tester.pump();
    expect(told.last, (0, 0));
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
