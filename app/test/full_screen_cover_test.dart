// A stream or camera watched full screen on a phone: the app's background, which nothing shows of then, isn't drawn,
// and is there again the moment anything else shows.
import 'dart:async';
import 'dart:ui' as ui;

import 'package:destinova/api.dart';
import 'package:destinova/main.dart' show AppScope;
import 'package:destinova/state.dart';
import 'package:destinova/ui/glow_picture.dart';
import 'package:destinova/ui/screen_share.dart';
import 'package:destinova/ui/theme.dart';
import 'package:destinova/voice.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show MediaStream, MediaStreamTrack;
import 'package:livekit_client/livekit_client.dart' show RemoteVideoTrack, TrackSource;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Stream extends Fake implements MediaStream {
  @override
  String get id => 'one';
  @override
  String get ownerTag => 'remote';
}

class _Media extends Fake implements MediaStreamTrack {
  @override
  String get id => 'one';
  @override
  bool enabled = true;
  @override
  Future<void> stop() async {}
}

class _Voice extends VoiceController {}

void main() {
  const phones = TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS});
  final look = Appearance.instance;
  final navigator = GlobalKey<NavigatorState>();

  /// What the background draws under and over the pages, of how many things.
  int drawn(WidgetTester tester) {
    var count = 0;
    final page = find.byType(Navigator);
    // Everything, less the page itself.
    expect(find.byType(AppBackground), paints..everything((_, _) => ++count > 0));
    var pages = 0;
    expect(page, paints..everything((_, _) => ++pages > 0));
    return count - pages;
  }

  Future<Uint8List> pixels(WidgetTester tester) async {
    final layer = tester.binding.renderViews.first.debugLayer! as OffsetLayer;
    final bytes = await tester.runAsync(() async {
      final image = await layer.toImage(Offset.zero & tester.view.physicalSize);
      final data = await image.toByteData();
      image.dispose();
      return data!.buffer.asUint8List();
    });
    return bytes!;
  }

  int difference(Uint8List a, Uint8List b) {
    var most = 0;
    for (var i = 0; i < a.length; i++) {
      final d = (a[i] - b[i]).abs();
      if (d > most) most = d;
    }
    return most;
  }

  Future<void> frames(WidgetTester tester, [int count = 6]) async {
    for (var i = 0; i < count; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// The app's home with a page on it, in the frosted look, and [watch] to open a camera full screen.
  Future<void> withApp(WidgetTester tester, Future<void> Function(VoidCallback watch) test, {bool glass = true}) async {
    tester.view
      ..devicePixelRatio = 1.5
      ..physicalSize = const Size(540, 1170);
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final messenger = tester.binding.defaultBinaryMessenger;
    for (final name in ['FlutterWebRTC.Event', 'destinova/audioRoutes', 'destinova/desktop', 'destinova/screenPlayer', 'FlutterWebRTC/Texture1']) {
      messenger.setMockMethodCallHandler(MethodChannel(name), (_) async => null);
    }
    messenger.setMockMethodCallHandler(const MethodChannel('FlutterWebRTC.Method'), (call) async => switch (call.method) {
      'getSources' => {'sources': <Object>[]},
      'createVideoRenderer' => {'textureId': 1},
      _ => null,
    });
    await tester.runAsync(() => ui.FragmentProgram.fromAsset('shaders/grain.frag'));
    look.setFrosted(glass);
    addTearDown(look.reset);
    final voice = _Voice();
    addTearDown(voice.dispose);
    final track = RemoteVideoTrack(TrackSource.camera, _Stream(), _Media());
    final state = AppState(await SharedPreferences.getInstance(), Api('http://localhost:1'))..user = User('me', 'me#0001');
    addTearDown(state.dispose);
    await tester.pumpWidget(AppScope(
      state: state,
      child: ListenableBuilder(
        listenable: look,
        builder: (_, _) => MaterialApp(
          navigatorKey: navigator,
          debugShowCheckedModeBanner: false,
          theme: buildTheme(),
          // ignore: prefer_const_constructors, a new one each time, or it isn't built again
          builder: (_, child) => AppBackground(child: child!),
          home: const Scaffold(body: Center(child: Text('home'))),
        ),
      ),
    ));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20))); // the grain's shader
    await frames(tester);
    await test(() => openVideo(navigator.currentContext!, voice, track, 'Bea', stillShown: () => true));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
    expect(AppBackground.covers.value, 0);
    await tester.runAsync(() => track.dispose().timeout(const Duration(seconds: 2), onTimeout: () => true));
  }

  testWidgets('nothing of it is drawn while watching, and all of it before and after', (tester) async {
    await withApp(tester, (watch) async {
      final before = drawn(tester);
      expect(before, greaterThan(1));
      final home = await pixels(tester);
      watch();
      await frames(tester);
      expect(AppBackground.covers.value, 1);
      expect(drawn(tester), 0);
      // Closing: there before the first frame without the video.
      navigator.currentState!.pop();
      expect(AppBackground.covers.value, 0);
      await tester.pump();
      expect(drawn(tester), before);
      expect(find.text('home'), findsOneWidget);
      await frames(tester);
      expect(difference(await pixels(tester), home), 0);
    });
  }, variant: phones);

  testWidgets('it’s back in the first frame of whatever opens over the video', (tester) async {
    await withApp(tester, (watch) async {
      final before = drawn(tester);
      final kept = keptGlowPicture;
      if (defaultTargetPlatform == TargetPlatform.android) expect(kept, isNotNull);
      watch();
      await frames(tester);
      final video = await pixels(tester);

      /// What's on screen now is all there is to draw now.
      Future<void> complete(String what) async {
        final seen = await pixels(tester);
        void again(RenderObject o) {
          o.markNeedsPaint();
          o.visitChildren(again);
        }

        again(tester.binding.renderViews.first);
        await tester.pump(Duration.zero);
        expect(difference(seen, await pixels(tester)), 0, reason: what);
      }

      final opened = <String, void Function(BuildContext)>{
        'a menu': (context) => unawaited(showDialog<void>(context: context, builder: (_) => const Center(child: Text('over')))),
        'a page': (context) => unawaited(
          Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Center(child: Text('over'))))),
        ),
      };
      for (final MapEntry(key: what, value: open) in opened.entries) {
        open(tester.element(find.byType(InteractiveViewer).first));
        await tester.pump();
        expect(AppBackground.covers.value, 0, reason: what);
        expect(drawn(tester), before, reason: what);
        await complete(what);
        await tester.pump(const Duration(milliseconds: 60));
        await complete(what);
        await frames(tester);
        await complete(what);
        // The glows weren't drawn into a picture again for it.
        expect(keptGlowPicture, same(kept), reason: what);
        navigator.currentState!.pop();
        await frames(tester);
        expect(AppBackground.covers.value, 1, reason: what);
        expect(drawn(tester), 0, reason: what);
        expect(difference(await pixels(tester), video), 0, reason: what);
      }
      navigator.currentState!.pop();
      await frames(tester);
      expect(keptGlowPicture, same(kept));
    });
  }, variant: phones);

  testWidgets('it’s back once the video’s page is taken away without closing', (tester) async {
    await withApp(tester, (watch) async {
      final home = await pixels(tester);
      watch();
      await frames(tester);
      expect(AppBackground.covers.value, 1);
      navigator.currentState!.removeRoute(ModalRoute.of(tester.element(find.byType(InteractiveViewer).first))!);
      await tester.pump();
      expect(AppBackground.covers.value, 0);
      expect(difference(await pixels(tester), home), 0, reason: 'in the first frame without the video');
      await frames(tester);
      expect(difference(await pixels(tester), home), 0);
    });
  }, variant: phones);

  testWidgets('the video looks the same without it, up to the grain', (tester) async {
    await withApp(tester, (watch) async {
      watch();
      await frames(tester);
      final without = await pixels(tester);
      AppBackground.covers.value--;
      await tester.pump();
      expect(difference(await pixels(tester), without), lessThanOrEqualTo(2));
      AppBackground.covers.value++;
    });
  }, variant: phones);

  testWidgets('on a PC it stays: the title bar is above the video', (tester) async {
    await withApp(tester, (watch) async {
      final before = drawn(tester);
      watch();
      await frames(tester);
      expect(AppBackground.covers.value, 0);
      expect(drawn(tester), before);
      navigator.currentState!.pop();
      await frames(tester);
    });
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('in the solid look there is none to leave out', (tester) async {
    await withApp(glass: false, tester, (watch) async {
      final home = await pixels(tester);
      expect(drawn(tester), 0);
      watch();
      await frames(tester);
      expect(drawn(tester), 0);
      navigator.currentState!.pop();
      await frames(tester);
      expect(drawn(tester), 0);
      expect(difference(await pixels(tester), home), 0);
    });
  }, variant: phones);
}
