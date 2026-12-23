// Cameras nobody can see aren't sent to this device, and are back the moment they're on screen again.
import 'dart:async';

import 'package:destinova/api.dart';
import 'package:destinova/desktop.dart';
import 'package:destinova/main.dart' show AppScope;
import 'package:destinova/memory_trim.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/camera.dart';
import 'package:destinova/ui/theme.dart';
import 'package:destinova/ui/voice_view.dart';
import 'package:destinova/ui/window_active.dart' show watchWindowActive;
import 'package:destinova/voice.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_client/livekit_client.dart' show TrackSource;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_call.dart';

class _State extends AppState {
  _State(super.prefs, super.api, this._voice);
  final VoiceController _voice;
  @override
  VoiceController get voice => _voice;
}

void main() {
  // (Windows first: what notices that the app is out of sight is started once, and Windows has a part of its own)
  final apps = TargetPlatformVariant({TargetPlatform.windows, TargetPlatform.android, TargetPlatform.iOS});
  late FakeCall call;
  late _State state;
  final nav = GlobalKey<NavigatorState>();

  FakePerson person(String id) => FakePerson(id, sends: {TrackSource.microphone, TrackSource.camera});
  String camera(String id) => call.people[id]!.track(TrackSource.camera);

  /// Whose camera the voice server sends to this device now.
  List<String> asked() => [
    for (final id in call.people.keys)
      if (call.people[id]!.sends.contains(TrackSource.camera) && call.wanted(camera(id))) id,
  ];

  /// Whose camera is drawn, once for each view.
  List<String> drawn() => [
    for (final stream in call.pictures.values)
      for (final id in call.people.keys)
        if (stream.contains(camera(id))) id,
  ]..sort();

  // flutter_webrtc lets go of a picture only once its events are cancelled, which happens outside the test's clock.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 9; i++) {
      await tester.pump(const Duration(milliseconds: 300));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    }
    await tester.pump();
  }

  // A phone keeps them for a quick look at another page.
  Future<void> left(WidgetTester tester) async {
    if (defaultTargetPlatform != TargetPlatform.windows) {
      for (var i = 0; i < 25; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
    }
    await settle(tester);
  }

  // Back within a few frames.
  Future<void> back(WidgetTester tester, List<String> cameras) async {
    for (var i = 0; i < 10 && !listEquals(asked(), cameras); i++) {
      await tester.pump(const Duration(milliseconds: 16));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    }
    expect(asked(), cameras);
  }

  // Out of sight as each system says it.
  void background(WidgetTester tester) {
    for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden, if (defaultTargetPlatform != TargetPlatform.windows) AppLifecycleState.paused]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
  }

  void foreground(WidgetTester tester) {
    if (tester.binding.lifecycleState case null || AppLifecycleState.resumed) return;
    for (final state in [if (defaultTargetPlatform != TargetPlatform.windows) AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
  }

  Future<void> open(WidgetTester tester, {List<String> cameras = const ['ann', 'bob', 'cas'], Size size = const Size(1280, 900)}) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    call = FakeCall.inWidgets(tester)..mockChannels();
    for (final id in cameras) {
      call.people[id] = person(id);
    }
    watchWindowActive();
    MemoryTrim.start();
    addTearDown(() {
      // (also for the tests after one that failed)
      Desktop.covered.value = false;
      foreground(tester);
    });
    call.start();
    await call.join();
    state = _State(await SharedPreferences.getInstance(), Api('https://test.invalid'), call.voice)
      ..user = User('me', 'me#0001')
      ..group = Group.fromJson({
        'id': 'group', 'name': 'G', 'inviteCode': '',
        'rooms': [{'id': 'one', 'name': 'Room', 'inVoice': <Object>[]}],
        'members': [for (final id in ['me', ...cameras]) {'id': id, 'username': '$id#0001'}],
      });
    // Nothing of the server this test is about.
    call.voice
      ..onJoined = null
      ..onAnnounce = null
      ..onLeft = null
      ..onJoinDropped = null;
    await tester.pumpWidget(AppScope(
      state: state,
      child: MaterialApp(
        navigatorKey: nav,
        theme: buildTheme(),
        home: Scaffold(
          body: ListenableBuilder(
            listenable: Listenable.merge([state, state.voice]),
            builder: (_, _) => VoiceView(state, showHeader: false),
          ),
        ),
      ),
    ));
    await settle(tester);
    expect(tester.takeException(), isNull);
  }

  Future<void> done(WidgetTester tester) async {
    Desktop.covered.value = false;
    expect(call.settings.where((s) => !s.disabled && s.trackSids.any((t) => t.endsWith('camera')) && !s.hasWidth()), isEmpty,
        reason: 'only ever in the size it is shown');
    await call.stop();
    await tester.pumpWidget(const SizedBox());
    state.dispose();
    await settle(tester);
    expect(call.pictures, isEmpty);
  }

  testWidgets('one opened full screen is the only one sent and drawn', (tester) async {
    await open(tester);
    expect(asked(), ['ann', 'bob', 'cas']);
    expect(drawn(), ['ann', 'bob', 'cas']);
    openCamera(nav.currentContext!, call.voice, call.voice.members.firstWhere((m) => m.id == 'bob'));
    // Never let go of while it moves from one view to the other.
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      expect(asked(), contains('bob'));
    }
    await left(tester);
    expect(asked(), ['bob']);
    expect(drawn(), ['bob']);
    nav.currentState!.pop();
    await back(tester, ['ann', 'bob', 'cas']);
    await settle(tester);
    expect(drawn(), ['ann', 'bob', 'cas']);
    await done(tester);
  }, variant: apps);

  testWidgets('a page over the call stops them, a dialog does not', (tester) async {
    await open(tester);
    unawaited(showDialog<void>(context: nav.currentContext!, builder: (_) => const AlertDialog(content: Text('Dialog'))));
    await settle(tester);
    expect(asked(), ['ann', 'bob', 'cas']);
    nav.currentState!.pop();
    await settle(tester);
    unawaited(nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('Settings')))));
    await left(tester);
    expect(asked(), isEmpty);
    expect(drawn(), isEmpty);
    nav.currentState!.pop();
    await back(tester, ['ann', 'bob', 'cas']);
    await settle(tester);
    expect(drawn(), ['ann', 'bob', 'cas']);
    await done(tester);
  }, variant: apps);

  // On a phone they were let go of as soon as the page stood, and black on the way back until the sender's next picture.
  testWidgets('a quick look at another page, or at one of them full screen, keeps them all', (tester) async {
    await open(tester, size: const Size(400, 800));
    for (final fullScreen in [false, true]) {
      if (fullScreen) {
        openCamera(nav.currentContext!, call.voice, call.voice.members.firstWhere((m) => m.id == 'bob'));
      } else {
        unawaited(nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('Profile')))));
      }
      for (var i = 0; i < 100; i++) {
        if (i == 60) nav.currentState!.pop();
        await tester.pump(const Duration(milliseconds: 50));
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        expect(asked(), ['ann', 'bob', 'cas'], reason: '${i * 50} ms, full screen: $fullScreen');
        expect(drawn().toSet(), {'ann', 'bob', 'cas'}, reason: '${i * 50} ms, full screen: $fullScreen');
      }
    }
    await done(tester);
  }, variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}));

  testWidgets('out of sight for a while they stop, and come back before anything is drawn', (tester) async {
    await open(tester);
    background(tester);
    await tester.pump(const Duration(seconds: 19));
    expect(asked(), ['ann', 'bob', 'cas'], reason: 'a quick look at another app');
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 2));
    expect(asked(), isEmpty);
    // Someone switches theirs on meanwhile, and someone comes in with one.
    await call.enter(person('dee'));
    await tester.pump(const Duration(seconds: 5));
    expect(asked(), isEmpty);
    foreground(tester);
    expect(asked(), ['ann', 'bob', 'cas']);
    await settle(tester);
    expect(asked(), ['ann', 'bob', 'cas', 'dee']);
    expect(drawn(), ['ann', 'bob', 'cas', 'dee']);
    // Control Center, a call's banner or picture in picture: still on screen.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump(const Duration(seconds: 60));
    expect(asked(), ['ann', 'bob', 'cas', 'dee']);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await done(tester);
  }, variant: apps);

  testWidgets('a window covered by a game', (tester) async {
    await open(tester);
    Desktop.covered.value = true;
    await tester.pump(const Duration(seconds: 19));
    expect(asked(), ['ann', 'bob', 'cas']);
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);
    expect(asked(), isEmpty);
    expect(drawn(), isEmpty);
    Desktop.covered.value = false;
    await back(tester, ['ann', 'bob', 'cas']);
    await settle(tester);
    expect(drawn(), ['ann', 'bob', 'cas']);
    // One full screen goes too.
    openCamera(nav.currentContext!, call.voice, call.voice.members.firstWhere((m) => m.id == 'bob'));
    await settle(tester);
    Desktop.covered.value = true;
    await tester.pump(const Duration(seconds: 21));
    await settle(tester);
    expect(asked(), isEmpty);
    expect(drawn(), isEmpty);
    Desktop.covered.value = false;
    await back(tester, ['bob']);
    await done(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('a view put there just before the app went out of sight', (tester) async {
    await open(tester);
    unawaited(nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => const Scaffold())));
    await left(tester);
    final ready = Completer<void>();
    call.drawing = () => ready.future;
    nav.currentState!.pop();
    await tester.pump(const Duration(milliseconds: 500));
    background(tester);
    await tester.pump(const Duration(milliseconds: 16)); // a frame that was still to come
    await tester.pump(const Duration(seconds: 25));
    ready.complete();
    await tester.pump(const Duration(seconds: 3));
    expect(asked(), isEmpty);
    foreground(tester);
    await back(tester, ['ann', 'bob', 'cas']);
    await settle(tester);
    expect(drawn(), ['ann', 'bob', 'cas']);
    await done(tester);
  }, variant: apps);

  testWidgets('scrolled out of view and back', (tester) async {
    final cameras = [for (var i = 0; i < 12; i++) 'p$i'];
    await open(tester, cameras: cameras, size: const Size(400, 700));
    final before = asked();
    expect(before, contains('p0'));
    expect(before.length, lessThan(cameras.length));
    await tester.drag(find.byType(GridView), const Offset(0, -5000));
    await settle(tester);
    expect(asked(), contains('p11'));
    expect(asked(), isNot(contains('p0')));
    await tester.drag(find.byType(GridView), const Offset(0, 5000));
    await settle(tester);
    expect(asked(), before);
    expect(drawn(), before..sort());
    await done(tester);
  }, variant: apps);

  testWidgets('a camera switched off and on again, and one replaced', (tester) async {
    await open(tester);
    call.people['bob']!.sends.remove(TrackSource.camera);
    await call.update(call.people['bob']!);
    await settle(tester);
    expect(drawn(), ['ann', 'cas']);
    call.people['bob']!.sends.add(TrackSource.camera);
    await call.update(call.people['bob']!);
    await call.arrive(call.people['bob']!, source: TrackSource.camera);
    await back(tester, ['ann', 'bob', 'cas']);
    await settle(tester);
    expect(drawn(), ['ann', 'bob', 'cas']);
    await done(tester);
  }, variant: apps);

  for (final full in [false, true]) {
    testWidgets('after a dropped connection (${full ? 'started over' : 'picked up'})', (tester) async {
      await open(tester);
      await call.reconnect(full: full);
      await settle(tester);
      expect(asked(), ['ann', 'bob', 'cas']);
      expect(drawn(), ['ann', 'bob', 'cas']);
      // The call's page is covered while the connection is away.
      await call.reconnect(full: full, meanwhile: () async {
        unawaited(nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => const Scaffold())));
        await tester.pump(const Duration(seconds: 1));
      });
      await left(tester);
      expect(asked(), isEmpty);
      // It drops while nobody sees them, and shows again before it's back.
      await call.reconnect(full: full, meanwhile: () async {
        nav.currentState!.pop();
        await tester.pump(const Duration(seconds: 1));
      });
      await settle(tester);
      expect(asked(), ['ann', 'bob', 'cas']);
      expect(drawn(), ['ann', 'bob', 'cas']);
      // And the whole of it while the app is away.
      background(tester);
      await tester.pump(const Duration(seconds: 25));
      await call.reconnect(full: full);
      expect(asked(), isEmpty);
      foreground(tester);
      await settle(tester);
      expect(asked(), ['ann', 'bob', 'cas']);
      expect(drawn(), ['ann', 'bob', 'cas']);
      await done(tester);
    }, variant: apps);
  }

  testWidgets('nothing about a sound or a shared screen changes', (tester) async {
    await open(tester);
    call.people['ann']!.sends.addAll([TrackSource.screenShareVideo, TrackSource.screenShareAudio]);
    await call.update(call.people['ann']!);
    await call.arrive(call.people['ann']!, source: TrackSource.screenShareVideo);
    await call.arrive(call.people['ann']!, source: TrackSource.screenShareAudio);
    await settle(tester);
    bool other(String track) => !track.endsWith('camera');
    call.settings.clear();
    background(tester);
    await tester.pump(const Duration(seconds: 25));
    foreground(tester);
    await settle(tester);
    expect(call.settings.where((s) => s.trackSids.any((t) => t.endsWith('microphone') || t.endsWith('screenShareAudio'))), isEmpty);
    expect(call.settings.where((s) => s.trackSids.any(other) && !s.disabled), isEmpty, reason: 'not watched');
    await done(tester);
  }, variant: apps);
}
