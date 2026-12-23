// The Windows app or the website minimised, in the tray or fully covered by other windows: it asks the server for
// little, and still hears of new messages at once.
import 'dart:async';

import 'package:destinova/api.dart';
import 'package:destinova/live.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/window_active.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class _Api extends Api {
  _Api() : super('https://test.invalid', token: 'test');

  int dmLoads = 0, groupLoads = 0, pageLoads = 0, callLoads = 0;
  int unread = 0;
  bool old = false; // a server that doesn't announce friends and pings

  /// The mark of each thing followed, and the waiting request.
  final marks = <String, String>{'calls': '1', 'group:g': '1', 'channel:c': '1'};
  Completer<Map<String, String?>>? _waiting;
  Map<String, String> _asked = {};

  void change(String key) {
    marks[key] = '${int.parse(marks[key]!) + 1}';
    _answer();
  }

  void _answer() {
    final waiting = _waiting;
    _waiting = null;
    waiting?.complete({for (final key in _asked.keys) key: marks[key]});
  }

  @override
  Future<Map<String, String?>> live(Map<String, String> marks, http.Client client) {
    _asked = marks;
    final waiting = _waiting = Completer<Map<String, String?>>();
    final timer = Timer(const Duration(seconds: 25), () {
      if (identical(_waiting, waiting)) _answer();
    });
    return waiting.future.whenComplete(timer.cancel);
  }

  @override
  Future<(User, bool, (ProfileLook, Map<String, dynamic>))> meAndAdmin() async =>
      (User('me', 'me#0001'), false, (const ProfileLook(), <String, dynamic>{}));

  @override
  Future<(List<DmChat>, List<DmChat>, String, List<DmChat>, List<Story>)> dms() async {
    dmLoads++;
    final dm = DmChat.fromJson({
      'id': 'dm',
      'channelId': 'private',
      'title': 'Ana',
      'ownerId': 'ana',
      'members': <Object>[],
      'unread': unread,
      'last': {'text': 'Hello', 'at': 100 + unread},
    });
    return ([dm], <DmChat>[], '$unread', <DmChat>[], <Story>[]);
  }

  @override
  Future<(List<IncomingCall>, String)> incomingCalls(String mark) async {
    callLoads++;
    lastCalls = '[]';
    lastFriends = old ? null : '1';
    lastPings = old ? null : '1';
    return (<IncomingCall>[], marks['calls']!);
  }

  @override
  Future<(List<GroupSummary>, String)> groups() async => ([GroupSummary('g', 'Team', false)], 'raw');

  @override
  Future<(Group, String, String)> groupWhenChanged(String id, String mark) async {
    groupLoads++;
    final group = Group(
      id: 'g',
      name: 'Team',
      isOwner: false,
      inviteCode: '',
      rooms: [],
      members: [],
      channels: [TextChannel('c', 'general')],
    );
    return (group, marks['group:g']!, 'raw');
  }

  @override
  Future<ChannelPage> messages(String channelId, {int? before, String? mark}) async {
    pageLoads++;
    return ChannelPage.fromJson({
      'channel': {'kind': 'server', 'name': 'general'},
      'messages': <Object>[],
      'mark': marks['channel:c'],
    });
  }

  @override
  Future<void> signOut() async {}
}

void main() {
  late AppState state;
  late _Api api;

  // Every request besides those above fails at once.
  Future<void> open(WidgetTester tester) async {
    for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/audioRoutes', 'destinova/desktop']) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        MethodChannel(name),
        (call) async => call.method == 'getSources' ? <String, Object>{'sources': <Object>[]} : null,
      );
    }
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({'alerts.notifications': false});
    state = AppState(await SharedPreferences.getInstance(), api)
      ..user = User('me', 'me#0001')
      ..wideLayout = true;
    addTearDown(() {
      windowShown.value = true;
      state.dispose();
    });
    await state.resumeSession();
    await tester.pump(const Duration(seconds: 1));
    expect(state.group?.id, 'g');
    expect(state.chat?.channelId, 'c');
    expect(state.dms, hasLength(1));
  }

  Future<void> close(WidgetTester tester) async {
    await state.signOut();
    await tester.pump(const Duration(seconds: 26)); // the last wait of [_Api.live]
  }

  setUp(() => api = _Api());

  final computers = TargetPlatformVariant.only(TargetPlatform.windows);

  Future<void> wait(WidgetTester tester, Duration time) async {
    for (var left = time; left > Duration.zero; left -= const Duration(seconds: 1)) {
      await tester.pump(const Duration(seconds: 1));
    }
  }

  testWidgets('out of sight, the DMs are checked every minute and the open server and chat not at all', (tester) async {
    await open(tester);
    var before = api.dmLoads;
    await wait(tester, const Duration(minutes: 4));
    expect(api.dmLoads - before, inInclusiveRange(29, 30));
    windowActive.value = false; // behind another window, but still on screen
    addTearDown(() => windowActive.value = true);
    before = api.dmLoads;
    await wait(tester, const Duration(minutes: 4));
    expect(api.dmLoads - before, inInclusiveRange(29, 30));
    windowShown.value = false;
    before = api.dmLoads;
    final groups = api.groupLoads, pages = api.pageLoads, calls = api.callLoads;
    await wait(tester, const Duration(minutes: 4));
    expect(api.dmLoads - before, 4);
    expect(api.groupLoads - groups, 0);
    expect(api.pageLoads - pages, 0);
    expect(api.callLoads - calls, inInclusiveRange(9, 10)); // still caught every 25 s
    await close(tester);
  }, variant: computers);

  testWidgets('out of sight, a new message still arrives at once, with its badge', (tester) async {
    await open(tester);
    windowShown.value = false;
    await wait(tester, const Duration(seconds: 3));
    final before = api.dmLoads;
    api.unread = 1;
    api.change('calls');
    await tester.pump();
    await tester.pump();
    expect(api.dmLoads, before + 1);
    expect(state.dms.single.unread, 1);
    expect(state.alerts.count, 1);
    // What changes in the open server and chat too.
    final groups = api.groupLoads, pages = api.pageLoads;
    api.change('group:g');
    await tester.pump();
    await tester.pump();
    api.change('channel:c');
    await tester.pump();
    await tester.pump();
    expect(api.groupLoads, groups + 1);
    expect(api.pageLoads, pages + 1);
    await close(tester);
  }, variant: computers);

  testWidgets('seen again, the DMs are checked once, and the rest only after longer', (tester) async {
    await open(tester);
    await wait(tester, const Duration(seconds: 3));
    var dms = api.dmLoads;
    final groups = api.groupLoads, pages = api.pageLoads, calls = api.callLoads;
    windowShown.value = false;
    await wait(tester, const Duration(seconds: 2));
    windowShown.value = true;
    await tester.pump();
    await tester.pump();
    expect(api.dmLoads, dms + 1);
    expect(api.groupLoads, groups);
    expect(api.pageLoads, pages);
    expect(api.callLoads, calls);
    await wait(tester, const Duration(seconds: 8));
    expect(api.dmLoads, dms + 2); // every 8 s again
    windowShown.value = false;
    await wait(tester, const Duration(seconds: 50));
    expect(api.groupLoads, groups);
    expect(api.pageLoads, pages);
    dms = api.dmLoads;
    windowShown.value = true;
    await tester.pump();
    await tester.pump();
    expect(api.dmLoads, dms + 1);
    expect(api.groupLoads, groups + 1);
    expect(api.pageLoads, pages + 1);
    await close(tester);
  }, variant: computers);

  testWidgets('with a server too old to announce every change, the DMs keep being checked every 8 s', (tester) async {
    api.old = true;
    await open(tester);
    windowShown.value = false;
    final before = api.dmLoads;
    await wait(tester, const Duration(minutes: 1));
    expect(api.dmLoads - before, inInclusiveRange(7, 8));
    await close(tester);
  }, variant: computers);

  testWidgets('signed out, hiding and showing the window asks for nothing', (tester) async {
    await open(tester);
    await state.signOut();
    final before = api.dmLoads, groups = api.groupLoads;
    windowShown.value = false;
    await wait(tester, const Duration(minutes: 2));
    windowShown.value = true;
    await wait(tester, const Duration(minutes: 2));
    expect(api.dmLoads, before);
    expect(api.groupLoads, groups);
    expect(LiveWatch.away(), isFalse);
  }, variant: computers);
}
