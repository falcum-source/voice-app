import 'dart:collection';
import 'dart:convert';

import 'package:destinova/api.dart';
import 'package:destinova/avatars.dart';
import 'package:destinova/chat.dart';
import 'package:destinova/main.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/cursors.dart';
import 'package:destinova/ui/game_overlay.dart';
import 'package:destinova/ui/home_screen.dart';
import 'package:destinova/ui/role_name.dart';
import 'package:destinova/ui/snowfall.dart';
import 'package:destinova/ui/theme.dart';
import 'package:destinova/ui/window_active.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Members extends ListBase<User> {
  _Members(this.users);
  final List<User> users;
  int reads = 0;
  @override
  int get length => users.length;
  @override
  set length(int value) => users.length = value;
  @override
  User operator [](int index) {
    reads++;
    return users[index];
  }

  @override
  void operator []=(int index, User value) => users[index] = value;
}

void main() {
  test('list polls reuse response text and DM previews stay within their session', () async {
    final api = Api('https://example.invalid', token: 'first');
    const body = '{ "groups": [], "friends": [], "dms": [], "requests": [] }';
    await http.runWithClient(() async {
      expect((await api.groups()).$2, body);
      expect((await api.friends()).$2, body);
      final first = await api.dms();
      expect(first.$3, body);
      expect((await api.dms()).$1, same(first.$1));
      api.token = 'second';
      expect((await api.dms()).$1, isNot(same(first.$1)));
    }, () => MockClient((_) async => http.Response(body, 200)));
  });


  testWidgets('phone snow stops checking shared screens in the background', (tester) async {
    const channel = MethodChannel('destinova/snow');
    final messenger = tester.binding.defaultBinaryMessenger;
    final look = Appearance.instance;
    final saved = (look.snowAlone, look.snow, look.snowPauseSharing);
    var checks = 0;
    messenger.setMockMethodCallHandler(channel, (_) async => null);
    SeasonalOverlay.sharingScreen = () {
      checks++;
      return false;
    };
    addTearDown(() {
      look.snowAlone = saved.$1;
      look.snow = saved.$2;
      look.snowPauseSharing = saved.$3;
      SeasonalOverlay.sharingScreen = null;
      messenger.setMockMethodCallHandler(channel, null);
      windowActive.value = true;
    });
    look.snowAlone = look.snow = look.snowPauseSharing = true;
    await tester.pumpWidget(const MediaQuery(
      data: MediaQueryData(),
      child: Directionality(textDirection: TextDirection.ltr, child: SeasonalOverlay(child: SizedBox())),
    ));
    expect(checks, 1);
    windowActive.value = false;
    await tester.pump(const Duration(seconds: 2));
    expect(checks, 1);
    windowActive.value = true;
    expect(checks, 2); // Refresh immediately when resuming.
    await tester.pump(const Duration(milliseconds: 500));
    expect(checks, 3);
    await tester.pumpWidget(const SizedBox());
  });

  test('overlay decodes one RGBA frame and drops stale requests after each await', () async {
    final gif = base64Decode('R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw==');
    for (var cancelAt = 1; cancelAt <= 3; cancelAt++) {
      var checks = 0;
      expect(await decodeOverlayPicture(gif, () => ++checks < cancelAt), isNull);
      expect(checks, cancelAt);
    }
    final (width, height, rgba) = (await decodeOverlayPicture(gif, () => true))!;
    expect((width, height, rgba.length), (96, 96, 96 * 96 * 4));
  });

  test('avatar writes enforce the byte budget immediately and protect visible pictures', () {
    final cache = Avatars.instance;
    addTearDown(cache.clear);
    final visible = cache.of('visible');
    void listener() {}
    visible.addListener(listener);
    addTearDown(() => visible.removeListener(listener));
    cache.put('visible', Uint8List(9 << 20));
    cache.put('unused', Uint8List(9 << 20));
    final unused = cache.of('unused');
    cache.put('latest', Uint8List(9 << 20));
    expect(unused.value, isNull);
    expect(visible.value, isNotNull);
    expect(cache.of('latest').value, isNotNull);
  });

  testWidgets('cursor preview stops when hidden and resumes without an extra timer', (tester) async {
    addTearDown(() => windowShown.value = true);
    Widget preview(bool enabled) => TickerMode(
      enabled: enabled,
      child: const CursorPicture(set: 'minimal', picture: 'wait'),
    );
    CustomPainter? frame() => tester.widget<CustomPaint>(find.byType(CustomPaint)).painter;
    await tester.pumpWidget(preview(true));
    final initial = frame();
    await tester.pump(const Duration(milliseconds: 75));
    expect(frame(), isNot(same(initial)));
    windowShown.value = false;
    final hidden = frame();
    await tester.pump(const Duration(seconds: 1));
    expect(frame(), same(hidden));
    await tester.pumpWidget(preview(false));
    windowShown.value = true;
    final covered = frame();
    await tester.pump(const Duration(seconds: 1));
    expect(frame(), same(covered));
    await tester.pumpWidget(preview(true));
    final visible = frame();
    await tester.pump(const Duration(milliseconds: 75));
    expect(frame(), isNot(same(visible)));
  });

  testWidgets('chat saves preserve recency, trimming, typing and sign-out', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = ChatCache.prefs = await SharedPreferences.getInstance();
    addTearDown(() => ChatCache.prefs = null);
    final page = {
      'messages': List.generate(45, (i) => i),
      'typing': ['me'],
    };
    for (final id in ['a', 'b', 'a', 'a']) {
      ChatCache.write(id, page);
      await tester.pump(const Duration(seconds: 3));
    }
    expect(prefs.getStringList('chatCache.order'), ['b', 'a']);
    final saved = ChatCache.read('a')!;
    expect(saved['messages'], List.generate(40, (i) => i + 5));
    expect(saved['more'], isTrue);
    expect(saved['typing'], isEmpty);
    ChatCache.write('a', page);
    ChatCache.clear();
    await tester.pump(const Duration(seconds: 4));
    expect(prefs.getKeys(), isEmpty);
  });

  test('GIF header checks and first frame work are shared', () async {
    final gif = base64Decode('R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw==');
    expect(isGif(gif), isTrue);
    expect(isGif(Uint8List.fromList('GIF87a!'.codeUnits)), isTrue);
    expect(isGif(Uint8List.fromList('GIF88a!'.codeUnits)), isFalse);
    expect(isGif(Uint8List(3)), isFalse);
    final first = stillOf(gif);
    expect(stillOf(gif), same(first));
    final png = await first;
    expect(png.take(4), [137, 80, 78, 71]);
    expect(stillReady(gif), same(png));
    expect(await stillOf(gif), same(png));
  });

  testWidgets('large member lists build nearby tiles in server role order', (tester) async {
    for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/audioRoutes', 'destinova/desktop']) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        MethodChannel(name),
        (call) async => call.method == 'getSources' ? <String, Object>{'sources': <Object>[]} : null,
      );
    }
    SharedPreferences.setMockInitialValues({});
    final state = AppState(await SharedPreferences.getInstance(), Api('http://localhost:1'));
    final people = _Members([
      User('other', 'Other', roleIds: ['hidden']),
      User('both', 'Both', roleIds: ['b', 'a']),
      User('second', 'Second', roleIds: ['b']),
      User('owner', 'Owner', roleIds: ['a']),
      for (var i = 0; i < 1000; i++) User('off$i', 'Offline$i', status: 'offline', roleIds: ['a']),
    ]);
    Group snapshot(List<User> members) => Group(
      id: 'group',
      name: 'Group',
      isOwner: false,
      inviteCode: '',
      rooms: const [],
      ownerId: 'owner',
      roles: [
        Role('hidden', 'Hidden', 0, hidden: true, plain: true),
        Role('a', 'First', 1),
        Role('b', 'Second', 2, icon: 'x'),
      ],
      members: members,
    );
    final group = snapshot(people);
    expect(group.topRoleOf('both')?.id, 'a');
    expect(group.iconRoleOf('both')?.id, 'b');
    expect(group.memberById('unknown'), isNull);
    Widget view(Group group) => AppScope(
      state: state,
      child: MaterialApp(
        theme: buildTheme(),
        home: Scaffold(body: MembersView(state, group, showHeader: false)),
      ),
    );
    await tester.pumpWidget(view(group));
    final names = tester.widgetList<MemberName>(find.byType(MemberName)).map((m) => m.userId);
    expect(names.take(5), ['owner', 'both', 'second', 'other', 'off0']);
    expect(names.length, lessThan(50));
    expect(find.text('First — 2'), findsOneWidget);
    expect(find.text('Offline — 1000'), findsOneWidget);
    expect(find.text('1004 members · 4 online'), findsOneWidget);
    people.reads = 0;
    await tester.pumpWidget(view(group));
    expect(people.reads, lessThan(50));
    expect(find.text('Offline — 1000'), findsOneWidget);
    await tester.pumpWidget(view(snapshot([people.last.withStatus('online')])));
    expect(find.text('1 member · 1 online'), findsOneWidget);
    expect(find.text('Offline — 1000'), findsNothing);
    expect(find.text('First — 1'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
  });

  test('mentions keep the first matching handle and replies use the exact username', () {
    final people = _Members([
      User('1', 'Alice#1234', nickname: 'One'),
      User('2', 'alice#5678', nickname: 'Two'),
      for (var i = 0; i < 2000; i++) User('u$i', 'other$i#3333'),
    ]);
    final group = Group(id: 'g', name: 'Group', isOwner: false, inviteCode: '', rooms: [], members: people);
    expect(group.memberByHandle('ALICE')?.id, '1');
    expect(group.memberByUsername('alice#5678')?.id, '2');
    people.reads = 0;
    expect(group.memberByUsername(null), isNull);
    expect(group.memberByHandle('unknown'), isNull);
    expect(group.memberByHandle('other1999')?.id, 'u1999');
    expect(group.nameOf('Alice#1234'), 'One');
    expect(group.nameOf('alice#5678'), 'Two');
    expect(people.reads, 0);
  });
}
