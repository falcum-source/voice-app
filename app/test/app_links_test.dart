import 'dart:async';

import 'package:destinova/api.dart';
import 'package:destinova/incoming_links.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/app_links.dart';
import 'package:destinova/ui/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Api extends Api {
  _Api() : super('https://example.test/voice', token: 'test');
  final requests = <String>[];
  int? failure;
  String? relationship;
  Completer<InviteInfo>? pending;

  @override
  Future<InviteInfo> inviteInfo(String code) async {
    requests.add(code);
    if (failure != null) throw ApiException(failure!, 'Offline');
    if (pending != null) return pending!.future;
    return _invite(code);
  }

  @override
  Future<(User, String?)> friendLinkInfo(String code) async {
    requests.add(code);
    return (User('ana', 'Ana#0001'), relationship);
  }
}

InviteInfo _invite(String code) =>
    InviteInfo(groupId: 'group', name: 'Gaming community $code', members: 8, joined: false, code: code);

class _State extends Fake implements AppState {
  @override
  final _Api api = _Api();
  @override
  final groups = <GroupSummary>[];
  @override
  User? user = User('me', 'me#0001');
}

typedef _Link = ({bool invite, String code});

Future<void> _card(WidgetTester tester, _State state, _Link link, {double scale = 1, double width = 392}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: buildTheme(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: Scaffold(
        body: SizedBox(
          width: width,
          child: AppLinkCard(state: state, link: link, bare: true),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  test('phone routes, Windows links and full URLs support query strings and trailing slashes', () {
    for (final url in [
      '/invite/AB-cd/',
      'destinova://invite/AB-cd?x=5',
      'https://destinovacall.com/invite/AB-cd#chat',
      'https://test.destinovacall.com/invite/AB-cd/',
    ]) {
      expect(appLinkParts(url), ('invite', 'AB-cd'), reason: url);
    }
    expect(appLinkParts('destinova-test://add/Friends1'), ('add', 'Friends1'));
    final api = _Api();
    expect(appLinkOf(inviteLinkOf(api, 'LinkCode'), api), (invite: true, code: 'LinkCode'));
    expect(appLinkOf('${friendLinkOf(api, 'UserCode')}/?via=phone', api), (invite: false, code: 'UserCode'));
    expect(appLinkOf('https://www.destinovacall.com/add/UserCode', api), (invite: false, code: 'UserCode'));
    expect(appLinkOf('destinovacall.com/invite/LinkCode', api), (invite: true, code: 'LinkCode'));
    expect(appLinkOf('example.test/voice/invite/LinkCode', api), (invite: true, code: 'LinkCode'));
    expect(appLinkOf('example.test:8090/add/UserCode', Api('http://example.test:8090')), (
      invite: false,
      code: 'UserCode',
    ));
  });

  test('three-character custom invites open in chat and through app links', () {
    const url = 'https://destinovacall.com/invite/COM';
    final api = _Api();
    expect(isLoneAppLink(url, api), isTrue);
    expect(appLinkOf(url, api), (invite: true, code: 'COM'));
    expect(appLinkParts('/invite/a12'), ('invite', 'a12'));
    expect(appLinkParts('destinova://invite/COM'), ('invite', 'COM'));
  });

  test('malformed and unrelated URLs do not become app links', () {
    final api = _Api();
    for (final url in [
      'https://destinovacall.com/invite/%FF',
      'https://destinovacall.com/invite/too%2Fmany',
      'https://destinovacall.com/other/invite/CodeHere',
      'https://destinovacall.com/invite/ab',
      'https://destinovacall.com/invite/a-b',
      'https://destinovacall.com/add/abc',
      'https://other.example.com/invite/CodeHere',
      'https://person@destinovacall.com/add/UserCode',
      'https://destinowww.vacall.com/add/UserCode',
      'ftp://destinovacall.com/add/UserCode',
      'https://destinovacall.com:8111/invite/LinkCode',
      'stranger.example.test/invite/LinkCode',
      'example.test/other/invite/LinkCode',
      'other.example.com@destinovacall.com/add/UserCode',
      '//other.example.com/add/UserCode',
    ]) {
      expect(appLinkParts(url), isNull, reason: url);
      expect(appLinkOf(url, api), isNull, reason: url);
    }
  });

  testWidgets('a temporary outage offers Retry while an expired invite asks for a new one', (tester) async {
    final state = _State();
    state.api.failure = 503;
    const link = (invite: true, code: 'OFFLINE');
    await _card(tester, state, link);
    expect(find.textContaining('expired'), findsNothing);
    expect(find.text('Retry'), findsOneWidget);
    state.api.failure = null;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('Gaming community OFFLINE'), findsOneWidget);
    state.api.failure = 404;
    await _card(tester, state, (invite: true, code: 'MISSING'));
    expect(find.text('Invite link expired'), findsOneWidget);
    expect(find.text('Retry'), findsNothing);
  });

  testWidgets('a late response cannot replace the link that a message was edited to', (tester) async {
    final state = _State();
    final pending = state.api.pending = Completer<InviteInfo>();
    await _card(tester, state, (invite: true, code: 'BEFORE'));
    state.api.pending = null;
    await _card(tester, state, (invite: true, code: 'AFTER'));
    pending.complete(_invite('BEFORE'));
    await tester.pumpAndSettle();
    expect(find.text('Gaming community AFTER'), findsOneWidget);
    expect(find.text('Gaming community BEFORE'), findsNothing);
  });

  testWidgets('an outgoing request is not offered again and never leaks into the next account', (tester) async {
    final state = _State();
    state.api.relationship = 'outgoing';
    const link = (invite: false, code: 'FRIENDS');
    await _card(tester, state, link);
    expect(find.text('Request sent'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    state.user = User('new', 'new#0001');
    state.api.token = 'new session';
    state.api.relationship = null;
    await _card(tester, state, link);
    expect(find.text('Add friend'), findsOneWidget);
    expect(state.api.requests, hasLength(2));
  });

  testWidgets('a narrow card and the confirmation both fit large phone text', (tester) async {
    tester.view.physicalSize = const Size(568, 280);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final state = _State();
    await _card(tester, state, (invite: false, code: 'NARROW'), width: 215, scale: 1.6);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Add friend'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text('Not now'));
    await tester.pump();
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();
    expect(find.text('Not now'), findsNothing);
  }, variant: const TargetPlatformVariant({TargetPlatform.iOS, TargetPlatform.android}));
}
