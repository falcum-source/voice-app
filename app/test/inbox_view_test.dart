// The inbox: what tagged you or replied to you.
import 'package:destinova/api.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/inbox_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Api extends Api {
  _Api() : super('https://example.test', token: 'test');

  List<Map<String, Object?>> rows = [];
  bool more = false, offline = false;

  @override
  Future<InboxPage> inbox({String? groupId, int? beforeSeq}) async => offline ? throw ApiException(0, 'No connection.') : InboxPage.fromJson({
    'messages': [
      for (final (i, row) in rows.indexed)
        {
          'id': 'm$i',
          'seq': 10 - i,
          'at': 0,
          'text': '',
          'userId': 'ana',
          'username': 'ana#1234',
          'groupId': 's',
          'channelId': 'c',
          'channelName': 'general',
          'reason': 'reply',
          ...row,
        },
    ],
    'more': more,
    'nextBeforeSeq': 1,
  });
}

Future<_Api> _open(WidgetTester tester, _Api api) async {
  SharedPreferences.setMockInitialValues({});
  final state = AppState(await SharedPreferences.getInstance(), api)..user = User('me', 'me#0001');
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(builder: (context) => TextButton(onPressed: () => showInbox(context, state), child: const Text('Inbox'))),
      ),
    ),
  );
  await tester.tap(find.text('Inbox'));
  await tester.pumpAndSettle();
  return api;
}

void main() {
  testWidgets('a file or voice message that replied to you says what it is', (tester) async {
    await _open(
      tester,
      _Api()
        ..rows = [
          {
            'text': 'File: plan.pdf',
            'textIsFallback': true,
            'file': {'id': 'f', 'name': 'plan.pdf', 'size': 10},
          },
          {
            'text': 'Voice message',
            'textIsFallback': true,
            'voice': {'id': 'v', 'ms': 1000},
          },
        ],
    );
    expect(find.text('📎 plan.pdf'), findsOneWidget);
    expect(find.text('🎤 Voice message'), findsOneWidget);
  });

  testWidgets('older messages that don’t load leave the ones shown, to try again', (tester) async {
    final api = await _open(
      tester,
      _Api()
        ..more = true
        ..rows = [
          {'text': 'the newest'},
        ],
    );
    api.offline = true;
    await tester.tap(find.text('Show older'));
    await tester.pumpAndSettle();
    expect(find.text('the newest'), findsOneWidget);
    expect(find.text('No connection.'), findsOneWidget);
    api
      ..offline = false
      ..rows = [
        {'text': 'an older one'},
      ];
    await tester.tap(find.text('Show older'));
    await tester.pumpAndSettle();
    expect(find.text('the newest'), findsOneWidget);
    expect(find.text('an older one'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
  });
}
