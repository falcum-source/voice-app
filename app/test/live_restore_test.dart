import 'dart:async';

import 'package:destinova/api.dart';
import 'package:destinova/live.dart';
import 'package:destinova/state.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class _Api extends Api {
  _Api() : super('http://test', token: 'one');

  final polls = <Map<String, String>>[];
  final details = <Completer<(Group, String, String)>>[];

  @override
  Future<Map<String, String?>> live(
    Map<String, String> marks,
    http.Client client,
  ) {
    polls.add(marks);
    return Completer<Map<String, String?>>().future;
  }

  @override
  Future<(Group, String, String)> groupWhenChanged(String id, String mark) {
    final result = Completer<(Group, String, String)>();
    details.add(result);
    return result.future;
  }
}

Group _group(String name) => Group(
  id: 'g',
  name: name,
  isOwner: false,
  inviteCode: '',
  rooms: [],
  members: [],
);

void main() {
  testWidgets(
    'a channel switch shares calls in flight and uses the opening server mark',
    (tester) async {
      final api = _Api();
      final live = LiveWatch(api);
      addTearDown(live.stop);
      var calls = 0;
      var groups = 0;
      final callsPage = Completer<String>();
      live.follow('calls', () {
        calls++;
        return callsPage.future;
      });
      await tester.pump();
      live.followFrom('group:g', 'initial', () async {
        groups++;
        return 'new';
      });
      live.follow('channel:c', () async => 'page');
      await tester.pump();
      callsPage.complete('ready');
      await tester.pump();
      expect(calls, 1);
      expect(groups, 0);
      expect(api.polls.single, {
        'group:g': 'initial',
        'channel:c': 'page',
        'calls': 'ready',
      });
    },
  );

  testWidgets('replacing a subscription ignores the old answer', (
    tester,
  ) async {
    final api = _Api();
    final live = LiveWatch(api);
    addTearDown(live.stop);
    final old = Completer<String>();
    live.follow('channel:c', () => old.future);
    await tester.pump();
    live.follow('channel:c', () async => 'new');
    await tester.pump();
    old.complete('old');
    await tester.pump();
    expect(api.polls.single, {'channel:c': 'new'});
  });

  testWidgets(
    'group requests are shared per session and a late page cannot replace the new account',
    (tester) async {
      for (final name in [
        'FlutterWebRTC.Method',
        'FlutterWebRTC.Event',
        'destinova/audioRoutes',
        'destinova/desktop',
      ]) {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          MethodChannel(name),
          (call) async => call.method == 'getSources'
              ? <String, Object>{'sources': <Object>[]}
              : null,
        );
      }
      SharedPreferences.setMockInitialValues({});
      final api = _Api();
      final state = AppState(await SharedPreferences.getInstance(), api)
        ..groups = [GroupSummary('g', 'group', false)];
      final old = state.groupFor('g');
      final alsoOld = state.groupFor('g');
      expect(api.details, hasLength(1));
      api.token = 'two';
      final current = state.groupFor('g');
      expect(api.details, hasLength(2));
      api.details.last.complete((_group('current'), 'new', '{}'));
      expect((await current).name, 'current');
      api.details.first.complete((_group('old'), 'old', '{}'));
      expect(await old, same(await alsoOld));
      expect((await state.groupFor('g')).name, 'current');
      await tester.pump(const Duration(seconds: 1));
    },
  );
}
