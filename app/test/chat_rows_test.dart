import 'dart:async';

import 'package:destinova/api.dart';
import 'package:destinova/chat.dart';
import 'package:destinova/main.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/chat_rows.dart';
import 'package:destinova/ui/chat_view.dart';
import 'package:destinova/ui/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Api extends Api {
  _Api() : super('http://localhost:1');

  @override
  Future<ChannelPage> messages(String channelId, {int? before, String? mark}) => Completer<ChannelPage>().future;

  @override
  Future<void> setTyping(String channelId, bool typing) async {}
}

ChatMessage _message(int minute, {String? kind, bool deleted = false}) => ChatMessage(
  id: '$minute',
  seq: minute + 1,
  userId: 'me',
  username: 'me',
  mine: true,
  text: 'Message $minute',
  at: DateTime(2026, 1, 1, 0, minute),
  kind: kind,
  deleted: deleted,
);

void main() {
  test('unread line follows the timestamp in reverse order and keys track insertions', () {
    final first = _message(0);
    final unread = _message(31);
    final key = GlobalKey();
    final before = ChatRows([first, unread], unread, key);
    expect(before.rows.map((r) => r.key), [
      const ValueKey('row:31'),
      const ValueKey('time:31'),
      key,
      const ValueKey('row:0'),
      const ValueKey('time:0'),
    ]);
    final after = ChatRows([
      first, unread, _message(32, kind: 'call'), _message(33, kind: 'level', deleted: true),
    ], unread, key);
    expect(after.myNewest, same(unread));
    expect(after.rows.length, 6);
    for (final row in before.rows) {
      expect(after.positionOf(row.key), before.positionOf(row.key)! + 1);
    }
  });

  test('timestamps respect midnight and the exact 30 minute boundary', () {
    final rows = ChatRows([_message(1409), _message(1439), _message(1440)], null, GlobalKey());
    expect(rows.rows.where((r) => r.kind == ChatRowKind.time).map((r) => r.index), [2, 0]);
  });

  testWidgets('typing in a phone chat leaves the visible message widgets intact', (tester) async {
    for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/audioRoutes', 'destinova/desktop']) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        MethodChannel(name),
        (call) async => call.method == 'getSources' ? <String, Object>{'sources': <Object>[]} : null,
      );
    }
    SharedPreferences.setMockInitialValues({});
    final api = _Api();
    final state = AppState(await SharedPreferences.getInstance(), api)..user = User('me', 'me#0001');
    final chat = ChannelChat(api, 'test', channelName: 'test', myId: 'me', myName: 'me')
      ..loaded = true
      ..messages = List.generate(2000, _message);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(AppScope(
      state: state,
      child: MaterialApp(
        theme: buildTheme(),
        home: Scaffold(body: ChatView(state, chat, showHeader: false)),
      ),
    ));
    final newest = find.byKey(const ValueKey('row:1999'));
    expect(find.byKey(const ValueKey('row:0')), findsNothing);
    final original = tester.widget(newest);
    expect(find.byKey(const ValueKey('mic')), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'hello');
    await tester.pump();
    expect(find.text('hello'), findsOneWidget);
    expect(tester.widget(newest), same(original));
    await tester.pumpWidget(const SizedBox());
    chat.dispose();
    await tester.pump(const Duration(seconds: 2));
  });
}
