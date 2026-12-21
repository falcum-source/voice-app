import 'dart:async';

import 'package:destinova/api.dart';
import 'package:destinova/features.dart';
import 'package:destinova/main.dart' show AppScope;
import 'package:destinova/state.dart';
import 'package:destinova/ui/cops_view.dart';
import 'package:destinova/ui/theme.dart';
import 'package:destinova/ui/settings_screen.dart';
import 'package:destinova/ui/voice_view.dart';
import 'package:http/http.dart' as http;
import 'package:destinova/voice.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Api extends Api {
  _Api() : super('https://test.invalid', token: 'test');
  final checks = <String>[];
  final starts = <Completer<RankedVoicePass>>[];
  final polls = <Completer<RankedVoicePass?>>[];
  final left = <String>[];

  @override
  Future<CopsPlayer> copsPlayer(String name) async => CopsPlayer.fromJson({'name': 'Two Words'});

  @override
  Future<String> rankedCheck(String name) async {
    checks.add(name);
    return 'finished';
  }

  @override
  Future<RankedVoicePass> startRankedTest() {
    final request = Completer<RankedVoicePass>();
    starts.add(request);
    return request.future;
  }

  @override
  Future<RankedVoicePass?> pollRankedTest(String id, String? room, {bool empty = false, http.Client? client}) {
    final poll = Completer<RankedVoicePass?>();
    polls.add(poll);
    return poll.future;
  }

  @override
  Future<void> leaveRankedTest(String id) async => left.add(id);
}

// Exercise the real polling and cancellation logic without requiring a microphone.
class _Voice extends VoiceController {
  final joined = <String>[];
  @override
  bool get connected => roomId != null;

  @override
  Future<void> join(
    Api api, {
    required String groupId,
    required String roomId,
    required String roomName,
    required bool gameAudio,
    Future<VoicePass> Function()? loadPass,
    bool dmCall = false,
  }) async {
    await leave(switching: true);
    joined.add((await loadPass!()).token);
    this.roomId = roomId;
  }
}

void main() {
  void prepare(WidgetTester tester) {
    for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/audioRoutes', 'destinova/desktop']) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        MethodChannel(name),
        (call) async => call.method == 'getSources' ? <String, Object>{'sources': <Object>[]} : null,
      );
    }
    SharedPreferences.setMockInitialValues({});
  }

  RankedVoicePass standby() => RankedVoicePass.fromJson({'id': 'queue', 'room': ''});
  RankedVoicePass pass(String room) => RankedVoicePass('queue', 'cops_$room', VoicePass('url', room, room));

  testWidgets('standby never joins, mute survives a round and a late poll cannot rejoin', (tester) async {
    prepare(tester);
    final api = _Api();
    final voice = _Voice()..micOn = false;
    final joined = voice.joinRankedTest(api, gameAudio: true);
    api.starts.single.complete(standby());
    await joined;
    expect(voice.rankedWaiting, isTrue);
    expect(voice.connected || voice.connecting, isFalse);
    await tester.pump(const Duration(seconds: 25));
    expect(voice.joined, isEmpty);
    expect(api.polls, hasLength(1));
    api.polls.single.complete(null);
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));
    api.polls.last.complete(pass('team'));
    await tester.pump();
    expect(voice.roomId, 'cops_team');
    expect(voice.sending, isFalse);
    expect(voice.rankedWaiting, isFalse);
    api.polls.last.complete(standby());
    await tester.pump();
    expect(voice.roomId, isNull);
    expect(voice.rankedWaiting, isTrue);
    expect(voice.micOn, isFalse);
    expect(api.left, isEmpty);
    await voice.leave();
    api.polls.last.complete(pass('late'));
    await tester.pump(const Duration(seconds: 25));
    expect(api.left, ['queue']);
    expect(api.polls, hasLength(4));
    expect(voice.joined, ['team']);
    expect(voice.connected || voice.rankedWaiting, isFalse);
  });

  testWidgets('Accessibility is per account, off by default, and opt-out stops standby', (tester) async {
    prepare(tester);
    final api = _Api();
    final prefs = await SharedPreferences.getInstance();
    final state = AppState(prefs, api)..user = User('a', 'alice');
    addTearDown(state.dispose);
    addTearDown(Features.clear);
    await tester.binding.setSurfaceSize(const Size(360, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(AppScope(
      state: state,
      child: MaterialApp(theme: buildTheme(), home: const AccessibilitySettings()),
    ));
    expect(find.text('Ranked voice test'), findsNothing);
    Features.take(['cops-ranked-voice-test']);
    await tester.pumpAndSettle();
    for (final option in ['voice', 'search', 'crosshair']) {
      expect(state.copsEnabled(option), isFalse);
    }
    await tester.tap(find.text('/crosshair'));
    await tester.pumpAndSettle();
    expect(state.copsEnabled('crosshair'), isTrue);
    expect(state.copsEnabled('search'), isFalse);
    state.user = User('b', 'bobby');
    expect(state.copsEnabled('crosshair'), isFalse);
    state.user = User('a', 'alice');
    expect(state.copsEnabled('crosshair'), isTrue);
    await tester.tap(find.text('Ranked voice test'));
    await tester.pumpAndSettle();
    expect(api.starts, isEmpty);
    await tester.tap(find.text('Join voice test'));
    await tester.pumpAndSettle();
    expect(api.checks, isEmpty);
    await tester.tap(find.text('Join simulated match'));
    await tester.pumpAndSettle();
    api.starts.single.complete(standby());
    await tester.pumpAndSettle();
    expect(find.textContaining('Mic off'), findsOneWidget);
    expect(state.voice.sending, isFalse);
    await tester.tap(find.text('Ranked voice test'));
    await tester.pumpAndSettle();
    expect(api.left, ['queue']);
    expect(state.voice.rankedWaiting, isFalse);
    expect(state.copsEnabled('crosshair'), isTrue);
    expect(state.copsEnabled('search'), isFalse);
    api.polls.single.complete(pass('late'));
    await tester.pumpAndSettle();
    expect(state.voice.connecting, isFalse);
  });

  testWidgets('standby card is static and Leave cancels the held request', (tester) async {
    prepare(tester);
    final api = _Api();
    final state = AppState(await SharedPreferences.getInstance(), api);
    addTearDown(state.dispose);
    final waiting = state.voice.joinRankedTest(api, gameAudio: true);
    api.starts.single.complete(standby());
    await waiting;
    await tester.pumpWidget(MaterialApp(theme: buildTheme(), home: Scaffold(body: VoiceStatusCard(state))));
    await tester.pumpAndSettle();
    expect(find.textContaining('Waiting for teammates'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    await tester.tap(find.text('Leave'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    expect(state.voice.rankedWaiting, isFalse);
    expect(api.left, ['queue']);
  });

  testWidgets('a profile is not an opt-in and hanging up cancels a late standby response', (tester) async {
    prepare(tester);
    final api = _Api();
    final state = AppState(await SharedPreferences.getInstance(), api);
    addTearDown(state.dispose);
    addTearDown(Features.clear);
    await tester.binding.setSurfaceSize(const Size(360, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(
          theme: buildTheme(),
          home: const Scaffold(body: Text('open')),
        ),
      ),
    );
    state.user = User('a', 'alice');
    state.setCopsEnabled('search', true);
    state.setCopsEnabled('voice', true);
    unawaited(showCopsPlayer(tester.element(find.text('open')), state, 'two words'));
    await tester.pumpAndSettle();
    expect(find.text('Ranked voice test'), findsNothing);
    Features.take(['cops-ranked-voice-test']);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ranked voice test'));
    await tester.pumpAndSettle();
    expect(find.textContaining('only completed'), findsOneWidget);
    expect(api.checks, ['Two Words']);
    expect(api.starts, isEmpty);
    await tester.tap(find.text('Join simulated match'));
    await tester.pumpAndSettle();
    await state.voice.leave();
    api.starts.single.complete(standby());
    await tester.pumpAndSettle();
    expect(api.left, ['queue']);
    expect(state.voice.connected || state.voice.connecting, isFalse);
    await tester.pump(const Duration(seconds: 1));
  });
}
