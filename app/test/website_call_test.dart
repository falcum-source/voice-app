// The website's tab behind another one, or behind a game: video nobody sees isn't sent to it. Everything else goes on.
import 'dart:async';
import 'dart:convert';

import 'package:destinova/api.dart';
import 'package:destinova/main.dart' show AppScope;
import 'package:destinova/memory_trim.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/theme.dart';
import 'package:destinova/ui/voice_view.dart';
import 'package:destinova/ui/window_active.dart' show watchWindowActive;
import 'package:destinova/voice.dart';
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
  // What the app takes a computer's browser for here: no Windows app, no phone.
  final computers = TargetPlatformVariant({TargetPlatform.linux, TargetPlatform.macOS});
  final phones = TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS});
  const everything = {TrackSource.microphone, TrackSource.camera, TrackSource.screenShareVideo, TrackSource.screenShareAudio};
  late FakeCall call;
  late _State state;
  late FakePerson ann;

  bool camera() => call.wanted(ann.track(TrackSource.camera));
  bool stream() => call.wanted(ann.track(TrackSource.screenShareVideo));

  /// What the others are told about you, but for the time of day.
  List<Object?> said() => [for (final packet in call.packets) (jsonDecode(utf8.decode(packet.payload)) as Map)['watching']];

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 9; i++) {
      await tester.pump(const Duration(milliseconds: 300));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    }
    await tester.pump();
  }

  // Time in a tab that's out of view: timers run, frames don't.
  Future<void> away(WidgetTester tester, int seconds) async {
    for (var i = 0; i < seconds; i++) {
      await tester.binding.delayed(const Duration(seconds: 1));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    }
  }

  void hide(WidgetTester tester) {
    for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
  }

  void show(WidgetTester tester) {
    if (tester.binding.lifecycleState case null || AppLifecycleState.resumed) return;
    for (final state in [AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
  }

  Future<void> open(WidgetTester tester, {Set<TrackSource> sends = everything}) async {
    tester.view
      ..physicalSize = const Size(1280, 900)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    call = FakeCall.inWidgets(tester)..mockChannels();
    ann = call.people['ann'] = FakePerson('ann', sends: sends);
    watchWindowActive();
    final trim = MemoryTrim.startWebsite();
    final pictures = PaintingBinding.instance.imageCache.maximumSizeBytes;
    addTearDown(() {
      show(tester);
      tester.binding.removeObserver(trim);
      PaintingBinding.instance.imageCache.maximumSizeBytes = pictures;
    });
    call.start();
    await call.join();
    state = _State(await SharedPreferences.getInstance(), Api('https://test.invalid'), call.voice)
      ..user = User('me', 'me#0001')
      ..group = Group.fromJson({
        'id': 'group', 'name': 'G', 'inviteCode': '',
        'rooms': [{'id': 'one', 'name': 'Room', 'inVoice': <Object>[]}],
        'members': [for (final id in ['me', 'ann']) {'id': id, 'username': '$id#0001'}],
      });
    // Nothing of the server this test is about.
    call.voice
      ..onJoined = null
      ..onAnnounce = null
      ..onLeft = null
      ..onJoinDropped = null
      ..watch('ann');
    await tester.pumpWidget(AppScope(
      state: state,
      child: MaterialApp(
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
    show(tester);
    await call.stop();
    await tester.pumpWidget(const SizedBox());
    state.dispose();
    await settle(tester);
    expect(call.pictures, isEmpty);
  }

  testWidgets('out of view for a while the camera and the stream stop, and are back before anything is drawn', (tester) async {
    await open(tester);
    expect((camera(), stream()), (true, true));
    final before = {for (final s in call.settings) if (!s.trackSids.single.endsWith('microphone') && !s.trackSids.single.endsWith('Audio')) s.trackSids.single: s};
    call.settings.clear();
    call.forget();
    hide(tester);
    await away(tester, 19);
    expect(call.settings, isEmpty, reason: 'a quick look at another tab');
    await away(tester, 5);
    expect((camera(), stream()), (false, false));
    await away(tester, 60);
    expect((camera(), stream()), (false, false));
    show(tester);
    expect((camera(), stream()), (true, true));
    await settle(tester);
    expect((camera(), stream()), (true, true));
    // Only the pictures: their voice and the stream's sound were left alone, and nobody was told that you left.
    expect(call.settings.expand((s) => s.trackSids).toSet(), {ann.track(TrackSource.camera), ann.track(TrackSource.screenShareVideo)});
    expect(call.volumes, isEmpty);
    expect(said().where((watching) => watching is! List || !watching.contains('ann')), isEmpty);
    expect(call.voice.isWatching('ann'), isTrue);
    expect({for (final s in call.settings) if (!s.disabled) s.trackSids.single: s}, before, reason: 'in the size they are shown');
    await done(tester);
  }, variant: computers);

  testWidgets('a window beside a game, or on another screen, is still seen', (tester) async {
    await open(tester);
    call.settings.clear();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await away(tester, 60);
    expect(call.settings, isEmpty);
    await done(tester);
  }, variant: computers);

  testWidgets('going back just before the time is up, over and over', (tester) async {
    await open(tester);
    call.settings.clear();
    for (var i = 0; i < 4; i++) {
      hide(tester);
      await away(tester, 19);
      show(tester);
      await tester.pump(const Duration(milliseconds: 100));
    }
    await settle(tester);
    expect(call.settings, isEmpty);
    // And at the very moment.
    hide(tester);
    await away(tester, 20);
    show(tester);
    await settle(tester);
    expect((camera(), stream()), (true, true));
    await done(tester);
  }, variant: computers);

  testWidgets('a stream that starts, is shared again in another codec, or stops meanwhile', (tester) async {
    await open(tester, sends: {TrackSource.microphone, TrackSource.camera});
    hide(tester);
    await away(tester, 25);
    ann.sends.addAll([TrackSource.screenShareVideo, TrackSource.screenShareAudio]);
    await call.update(ann);
    call.settings.clear();
    await call.arrive(ann, source: TrackSource.screenShareVideo);
    await call.arrive(ann, source: TrackSource.screenShareAudio);
    await away(tester, 5);
    expect(stream(), isFalse);
    expect(call.wanted(ann.track(TrackSource.screenShareAudio)), isTrue);
    expect(call.volume(ann.track(TrackSource.screenShareAudio)), 1, reason: 'you hear it from there');
    show(tester);
    await settle(tester);
    expect((camera(), stream()), (true, true));

    hide(tester);
    await away(tester, 25);
    expect(stream(), isFalse);
    ann.sends.removeAll([TrackSource.screenShareVideo, TrackSource.screenShareAudio]);
    await call.update(ann);
    await away(tester, 1);
    ann.sends.addAll([TrackSource.screenShareVideo, TrackSource.screenShareAudio]);
    await call.update(ann);
    await call.arrive(ann, source: TrackSource.screenShareVideo);
    await call.arrive(ann, source: TrackSource.screenShareAudio);
    await away(tester, 5);
    expect((camera(), stream()), (false, false));
    expect(call.voice.isWatching('ann'), isTrue);
    show(tester);
    await settle(tester);
    expect((camera(), stream()), (true, true));

    hide(tester);
    await away(tester, 25);
    ann.sends.removeAll([TrackSource.screenShareVideo, TrackSource.screenShareAudio]);
    await call.update(ann);
    await away(tester, 10);
    show(tester);
    await settle(tester);
    expect(camera(), isTrue);
    expect(call.voice.isWatching('ann'), isFalse);
    expect(tester.takeException(), isNull);
    await done(tester);
  }, variant: computers);

  for (final full in [false, true]) {
    testWidgets('a connection that drops meanwhile (${full ? 'started over' : 'picked up'})', (tester) async {
      await open(tester);
      hide(tester);
      await away(tester, 25);
      await call.reconnect(full: full);
      await away(tester, 10);
      expect((camera(), stream()), (false, false));
      show(tester);
      await settle(tester);
      expect((camera(), stream()), (true, true));
      // Away for the whole of it, and before the time is up.
      hide(tester);
      await away(tester, 10);
      await call.reconnect(full: full);
      await away(tester, 20);
      expect((camera(), stream()), (false, false));
      show(tester);
      await settle(tester);
      expect((camera(), stream()), (true, true));
      await done(tester);
    }, variant: computers);
  }

  testWidgets('a video that was still to be put on the page as the tab went out of view', (tester) async {
    await open(tester, sends: {TrackSource.microphone});
    final ready = Completer<void>();
    call.drawing = () => ready.future;
    ann.sends.addAll([TrackSource.screenShareVideo, TrackSource.screenShareAudio]);
    await call.update(ann);
    await call.arrive(ann, source: TrackSource.screenShareVideo);
    await call.arrive(ann, source: TrackSource.screenShareAudio);
    call.voice.watch('ann');
    await tester.pump(const Duration(milliseconds: 100));
    hide(tester);
    ready.complete();
    // Put there in the one frame drawn once the time is up.
    await away(tester, 25);
    expect(call.pictures, isNotEmpty);
    expect(stream(), isFalse);
    show(tester);
    await settle(tester);
    expect(stream(), isTrue);
    await done(tester);
  }, variant: computers);

  testWidgets("a phone's browser asks for what it always did", (tester) async {
    await open(tester);
    expect((camera(), stream()), (true, true));
    hide(tester);
    await away(tester, 25);
    expect((camera(), stream()), (true, false));
    show(tester);
    await settle(tester);
    expect((camera(), stream()), (true, true));
    await done(tester);
  }, variant: phones);
}
