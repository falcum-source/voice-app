import 'dart:async';

import 'package:destinova/api.dart';
import 'package:destinova/features.dart';
import 'package:destinova/main.dart' show AppScope;
import 'package:destinova/state.dart';
import 'package:destinova/ui/cops_view.dart';
import 'package:destinova/ui/theme.dart';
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
  Future<RankedVoicePass?> pollRankedTest(String id, String? room) {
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

  testWidgets('mute survives team moves and a late poll cannot rejoin after leave', (tester) async {
    prepare(tester);
    final api = _Api();
    final voice = _Voice()..micOn = false;
    RankedVoicePass pass(String room) => RankedVoicePass('queue', 'cops_$room', VoicePass('url', room, room));
    final joined = voice.joinRankedTest(api, gameAudio: true);
    api.starts.single.complete(pass('solo'));
    await joined;
    const tick = Duration(seconds: 3);
    await tester.pump(tick);
    api.polls.single.complete(null);
    await tester.pump();
    for (final room in ['team', 'solo']) {
      await tester.pump(tick);
      api.polls.last.complete(pass(room));
      await tester.pump();
      expect(voice.roomId, 'cops_$room');
      expect(voice.sending, isFalse);
      expect(api.left, isEmpty);
    }
    await tester.pump(tick);
    await voice.leave();
    api.polls.last.complete(pass('late'));
    await tester.pump(tick);
    expect(api.left, ['queue']);
    expect(api.polls, hasLength(4));
    expect(voice.joined, ['solo', 'team', 'solo']);
    expect(voice.connected, isFalse);
  });

  testWidgets('a profile is not an opt-in and hanging up cancels a late solo pass', (tester) async {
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
    await tester.pump();
    await state.voice.leave();
    api.starts.single.complete(RankedVoicePass('queue', 'cops_solo', VoicePass('url', 'pass', 'solo')));
    await tester.pumpAndSettle();
    expect(api.left, ['queue']);
    expect(state.voice.connected || state.voice.connecting, isFalse);
    await tester.pump(const Duration(seconds: 1));
  });
}
