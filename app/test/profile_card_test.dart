import 'dart:async';

import 'package:destinova/api.dart';
import 'package:destinova/main.dart';
import 'package:destinova/profile_cards.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/card_styles.dart';
import 'package:destinova/ui/home_screen.dart';
import 'package:destinova/ui/profile_card.dart';
import 'package:destinova/ui/theme.dart';
import 'package:destinova/ui/stories.dart';
import 'package:destinova/ui/window_active.dart' show SlowClock, WhileActive, whileShown, windowShown;
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/gestures.dart' show PointerDeviceKind, PointerScrollEvent;
import 'package:flutter/rendering.dart' show RenderCustomPaint, debugOnProfilePaint;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Api extends Api {
  _Api() : super('http://test', token: 'first');
  late Group Function(String, String, List<String>) saveRoles;
  @override
  Future<Group> setMemberRoles(String groupId, String userId, List<String> roleIds) async =>
      saveRoles(groupId, userId, roleIds);

  final viewerRequests = <String>[];
  @override
  Future<List<String>> storyViewers(String id) async {
    viewerRequests.add(id);
    return ['Bea#0002'];
  }

  @override
  Future<Uint8List?> storyImage(String id, {void Function(String?)? readLayers}) async => null;

  final views = <String>[];
  @override
  Future<void> viewStory(String id) async { views.add(id); }

  final deleted = <String>[];
  Object? deleteError;
  @override
  Future<void> deleteStory(String id) async {
    if (deleteError case final error?) throw error;
    deleted.add(id);
  }

  final requests = <Completer<Profile>>[];
  final historyChanges = <bool>[];

  @override
  Future<void> setStatus(String status) async {}

  @override
  Future<void> setGameHistory(bool enabled) async => historyChanges.add(enabled);

  @override
  Future<Profile> profile(String userId, {String? serverId}) {
    final request = Completer<Profile>();
    requests.add(request);
    return request.future;
  }
}

class _StoryState extends AppState {
  _StoryState(super.prefs, super.api);
  final messages = <(String, String)>[];
  final storyIds = <String?>[];

  @override
  Future<void> sendDm(String userId, String text, {String? storyId}) async {
    messages.add((userId, text));
    storyIds.add(storyId);
  }
}

void main() {
  final friend = User('friend', 'Ari#0001', status: 'online');
  Profile card(String bio) => Profile(
    look: ProfileLook(bio: bio),
    user: friend,
    joinedAt: DateTime(2023),
    mutualServers: [],
    mutualFriends: [],
    friend: 'friends',
    blocked: false,
  );

  test(
    'profiles share requests and isolate servers, sign-ins and role changes',
    () async {
      final api = _Api();
      var admin = true;
      final cards = ProfileCards(api, () => ('me', admin));
      cards.prepare(friend.id, 'server');
      final first = cards.load(friend.id, 'server');
      expect(api.requests, hasLength(1));
      api.requests.single.complete(card('hello'));
      expect(await first, same(cards.peek(friend.id, 'server')));
      expect(cards.peek(friend.id, null), isNull);
      admin = false;
      expect(cards.peek(friend.id, 'server'), isNull);
      final old = cards.load(friend.id, null);
      api.token = 'second';
      final current = cards.load(friend.id, null);
      api.requests[1].complete(card('old'));
      await old;
      expect(cards.peek(friend.id, null), isNull);
      api.requests.last.complete(card('current'));
      expect(await current, same(cards.peek(friend.id, null)));
      final denied = cards.load(friend.id, null, force: true);
      api.requests.last.completeError(ApiException(404, 'Gone'));
      await expectLater(denied, throwsA(isA<ApiException>()));
      expect(cards.peek(friend.id, null), isNull);
    },
  );

  void mockDevices(WidgetTester tester) {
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
  }

  testWidgets('a phone’s profile sheet moves before its decorations, and what moves behind it waits', (tester) async {
    mockDevices(tester);
    tester.view.physicalSize = const Size(400, 840);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final oldPanel = panelColor;
    panelColor = const Color(0x80111216);
    addTearDown(() => panelColor = oldPanel);
    final names = SlowClock(const Duration(seconds: 4), effect: true);
    Listenable? clock;
    final api = _Api();
    final state = AppState(await SharedPreferences.getInstance(), api)..user = User('me', 'me#0001');
    addTearDown(state.dispose);
    await tester.pumpWidget(AppScope(
      state: state,
      child: MaterialApp(
        theme: buildTheme(),
        home: Scaffold(
          body: WhileActive(
            child: Builder(builder: (context) {
              clock = whileShown(context, names);
              return const Text('open');
            }),
          ),
        ),
      ),
    ));
    final android = defaultTargetPlatform == TargetPlatform.android;
    final home = tester.element(find.text('open'));
    final panel = find.byType(StyledCard);
    bool playing(BuildContext context) => TickerMode.valuesOf(context).enabled;
    expect(playing(home), isTrue);
    expect(clock, same(names));
    unawaited(showProfile(home, state, friend));
    await tester.pump();
    api.requests.single.complete(Profile(
      look: const ProfileLook(bio: 'Ready', cardStyle: 'mix_plain_neon_fire'),
      user: friend,
      joinedAt: DateTime(2023),
      mutualServers: [],
      mutualFriends: [],
      friend: 'friends',
      blocked: false,
    ));
    await tester.pump(const Duration(milliseconds: 60));
    final card = tester.element(panel);
    expect(tester.widget<StyledCard>(panel).style.decor, CardDecor.fire);
    expect(playing(card), isFalse);
    // Names that slide wait behind a sheet on every phone; the chat's GIFs go on moving on the iPhone.
    expect(clock, isNot(same(names)));
    expect(playing(home), !android);
    if (android) expect(find.byType(BackdropFilter), findsNothing);
    // The rest of the slide draws the scene of the card at most once more.
    var drawn = 0;
    debugOnProfilePaint = (object) {
      if (object is RenderCustomPaint && object.painter.runtimeType.toString() == '_LiveFrame') drawn++;
    };
    try {
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 8));
      }
    } finally {
      debugOnProfilePaint = null;
    }
    expect(playing(card), isFalse);
    expect(drawn, lessThanOrEqualTo(1));
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.element(panel), same(card));
    expect(playing(card), isTrue);
    // A short pull springs back and resumes the same card.
    final pull = await tester.startGesture(tester.getCenter(panel));
    await pull.moveBy(const Offset(0, 30));
    await pull.moveBy(const Offset(0, 35));
    await tester.pump();
    expect(playing(card), isFalse);
    await pull.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(playing(card), isTrue);
    await tester.tapAt(const Offset(20, 20));
    await tester.pump(const Duration(milliseconds: 60));
    expect(playing(card), isFalse);
    await tester.pumpAndSettle();
    expect(panel, findsNothing);
    expect(playing(home), isTrue);
    expect(clock, same(names));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  }, variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}));

  for (final anchored in [false, true]) {
    testWidgets('Windows profile pauses effects during transitions (anchored: $anchored)', (tester) async {
      mockDevices(tester);
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final api = _Api();
      final state = AppState(await SharedPreferences.getInstance(), api)..user = User('me', 'me#0001');
      addTearDown(state.dispose);
      await tester.pumpWidget(AppScope(
        state: state,
        child: MaterialApp(theme: buildTheme(), home: const Scaffold(body: Text('open'))),
      ));
      final home = tester.element(find.text('open'));
      unawaited(showProfile(home, state, friend, above: anchored ? const Rect.fromLTWH(50, 800, 200, 50) : null));
      await tester.pump();
      api.requests.single.complete(card('Profile ready'));
      await tester.pump(const Duration(milliseconds: 60));
      final panel = find.byType(StyledCard);
      final element = tester.element(panel);
      expect(TickerMode.valuesOf(element).enabled, isFalse);
      expect(tester.widget<StyledCard>(panel).child, isNot(isA<AnimatedSize>()));
      await tester.pump(const Duration(milliseconds: 350));
      expect(tester.element(panel), same(element));
      expect(TickerMode.valuesOf(element).enabled, isTrue);
      Navigator.of(element).pop();
      await tester.pump();
      expect(TickerMode.valuesOf(element).enabled, isFalse);
      await tester.pumpAndSettle();
      expect(panel, findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  }

  testWidgets('typing on a Windows profile keeps the first letter when the message field gains focus', (tester) async {
    mockDevices(tester);
    final api = _Api();
    final state = AppState(await SharedPreferences.getInstance(), api)
      ..user = User('me', 'me#0001')
      ..friends = Friends([friend], [], []);
    addTearDown(state.dispose);
    await tester.pumpWidget(AppScope(
      state: state,
      child: MaterialApp(theme: buildTheme(), home: const Scaffold(body: Text('open'))),
    ));
    unawaited(showProfile(tester.element(find.text('open')), state, friend));
    await tester.pump();
    api.requests.single.complete(card('Profile ready'));
    await tester.pumpAndSettle();

    await tester.sendKeyEvent(LogicalKeyboardKey.keyH, character: 'h');
    await tester.pumpAndSettle();
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.focusNode!.hasFocus, isTrue);
    final controller = field.controller!;
    expect(controller.text, 'h');
    expect(controller.selection, const TextSelection.collapsed(offset: 1));
    tester.testTextInput.updateEditingValue(controller.value.replaced(controller.selection, 'i'));
    await tester.pump();
    expect(controller.text, 'hi');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1)); // Let the desktop audio device check finish.
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('Manage roles saves from the profile and preserves automatic roles', (tester) async {
    mockDevices(tester);
    final me = User('me', 'me#0001');
    Group server(List<String> ids) => Group(
      id: 'server',
      name: 'Test',
      ownerId: me.id,
      isOwner: true,
      inviteCode: '',
      rooms: [],
      members: [me, User(friend.id, friend.username, roleIds: ids)],
      roles: [
        Role('old', 'Old role', 1),
        Role('new', 'New role', 2),
        Role('phone', 'Android', 3, platform: 'android'),
      ],
    );
    final api = _Api();
    final state = AppState(await SharedPreferences.getInstance(), api)
      ..user = me
      ..group = server(['old', 'phone'])
      ..friends = Friends([friend], [], []);
    addTearDown(state.dispose);
    final saves = <(String, String, List<String>)>[];
    api.saveRoles = (groupId, userId, ids) {
      saves.add((groupId, userId, ids));
      return server(ids);
    };
    await tester.pumpWidget(AppScope(
      state: state,
      child: MaterialApp(theme: buildTheme(), home: const Scaffold(body: Text('open'))),
    ));
    final context = tester.element(find.text('open'));
    unawaited(showProfile(context, state, friend, server: state.group));
    await tester.pump();
    api.requests.single.complete(card('Profile ready'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Manage roles'));
    await tester.pumpAndSettle();
    final tiles = find.byType(CheckboxListTile);
    expect(tester.widget<CheckboxListTile>(tiles.at(2)).onChanged, isNull);
    await tester.tap(tiles.first);
    await tester.pump();
    await tester.tap(tiles.at(1));
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(saves.single.$1, 'server');
    expect(saves.single.$2, friend.id);
    expect(saves.single.$3, ['new', 'phone']);
    expect(find.byTooltip('More'), findsOneWidget);
    expect(find.text('New role'), findsOneWidget);
    expect(find.text('Old role'), findsNothing);
    await tester.ensureVisible(find.text('New role'));
    await tester.pumpAndSettle();
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    await mouse.moveTo(tester.getCenter(find.text('Android')));
    await tester.pump();
    expect(find.byTooltip('Remove Android'), findsNothing);
    await mouse.moveTo(tester.getCenter(find.text('New role')));
    await tester.pump();
    final remove = find.byTooltip('Remove New role');
    await mouse.moveTo(tester.getCenter(remove));
    await mouse.down(tester.getCenter(remove));
    await mouse.up();
    await tester.pumpAndSettle();
    expect(saves.last.$3, ['phone']);
    expect(find.text('New role'), findsNothing);
    await mouse.removePointer();
    await tester.tap(find.byTooltip('Add roles'));
    await tester.pumpAndSettle();
    expect(tiles, findsNWidgets(3));
    await tester.tap(tiles.first);
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(saves.last.$3, ['old', 'phone']);
    Navigator.pop(tester.element(find.byTooltip('More')));
    await tester.pumpAndSettle();
  });

  testWidgets('a level in a server with a long name stays inside a phone’s card', (tester) async {
    mockDevices(tester);
    tester.view
      ..physicalSize = const Size(360, 800)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final me = User('me', 'me#0001');
    const name = 'The friendly late night gaming community';
    final api = _Api();
    final state = AppState(await SharedPreferences.getInstance(), api)
      ..user = me
      ..group = Group(
        id: 'server',
        name: name,
        ownerId: me.id,
        isOwner: true,
        inviteCode: '',
        rooms: [],
        members: [me, User(friend.id, friend.username, level: 12)],
        levels: true,
      );
    addTearDown(state.dispose);
    await tester.pumpWidget(AppScope(
      state: state,
      child: MaterialApp(theme: buildTheme(), home: const Scaffold(body: Text('open'))),
    ));
    final context = tester.element(find.text('open'));
    unawaited(showProfile(context, state, friend, server: state.group));
    await tester.pump();
    api.requests.single.complete(card('Hello'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Level 12 in $name'), findsOneWidget);
    expect(tester.takeException(), isNull);
    Navigator.pop(tester.element(find.text('Hello')));
    await tester.pumpAndSettle();
  });

  testWidgets('choosing Do not disturb on a phone says it stops your notifications', (tester) async {
    mockDevices(tester);
    tester.view
      ..physicalSize = const Size(360, 800)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = _Api();
    final me = User('me', 'me#0001', status: 'online');
    final state = AppState(await SharedPreferences.getInstance(), api)..user = me;
    addTearDown(state.dispose);
    await tester.pumpWidget(AppScope(
      state: state,
      child: MaterialApp(theme: buildTheme(), home: const Scaffold(body: Text('open'))),
    ));
    unawaited(showProfile(tester.element(find.text('open')), state, me));
    await tester.pump();
    await tester.pumpAndSettle();
    const hint = 'No sounds or notifications until you change your status back.';
    expect(find.text(hint), findsNothing);
    await tester.ensureVisible(find.text('Do not disturb'));
    await tester.tap(find.text('Do not disturb'));
    await tester.pumpAndSettle();
    expect(state.user!.status, 'dnd');
    expect(find.text(hint), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text('Online'));
    await tester.tap(find.text('Online'));
    await tester.pumpAndSettle();
    expect(find.text(hint), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('game history updates while visible, preserves the selected period and clears every cached card', (tester) async {
    mockDevices(tester);
    final api = _Api();
    final state = AppState(await SharedPreferences.getInstance(), api)..user = User('me', 'player');
    final me = state.user!;
    addTearDown(state.dispose);
    addTearDown(() => windowShown.value = true);
    Profile history(int? minutes) => Profile.fromJson({
      'user': {
        ...me.toJson(),
        'joinedAt': 12345,
        if (minutes == 20) 'activity': {'name': 'Celeste', 'since': DateTime.now().millisecondsSinceEpoch},
      },
      'mutualServers': [],
      'mutualFriends': [],
      'gameHistory': minutes == null ? null : [
        {'name': 'Zenless Zone Zero', 'hours24': 0, 'days7': minutes * 60000, 'days30': (minutes + 60) * 60000},
      ],
    });
    final fromServer = state.profileCards.load(me.id, 'server');
    api.requests.single.complete(history(20));
    await fromServer;
    await tester.pumpWidget(AppScope(
      state: state,
      child: MaterialApp(theme: buildTheme(), home: const Scaffold(body: Text('open'))),
    ));
    final context = tester.element(find.text('open'));
    unawaited(showProfile(context, state, me));
    await tester.pump();
    api.requests.last.complete(history(20));
    await tester.pumpAndSettle();
    expect(find.text('Celeste'), findsOneWidget); // your Windows activity also shows when you open the card on a phone
    expect(find.text('20 min total'), findsOneWidget);
    await tester.ensureVisible(find.text('24 hours'));
    await tester.tap(find.text('24 hours'));
    await tester.pumpAndSettle();
    expect(find.text('No games recorded in this period.'), findsOneWidget);
    await tester.tap(find.text('30 days'));
    await tester.pumpAndSettle();
    expect(find.text('1 h 20 min total'), findsOneWidget);
    await tester.pump(const Duration(minutes: 1));
    expect(api.requests, hasLength(3));
    api.requests.last.complete(history(21));
    await tester.pumpAndSettle();
    expect(find.text('Celeste'), findsNothing);
    expect(find.text('1 h 21 min total'), findsOneWidget);
    windowShown.value = false;
    await tester.pump(const Duration(minutes: 2));
    expect(api.requests, hasLength(3));
    windowShown.value = true;
    await tester.pump();
    api.requests.last.completeError(ApiException.unreachable());
    await tester.pumpAndSettle();
    expect(find.text('1 h 21 min total'), findsOneWidget);
    final oldCard = state.profileCards.load(me.id, 'another-server');
    final pending = api.requests.last;
    await tester.ensureVisible(find.byType(Switch));
    await tester.tap(find.byType(Switch));
    await tester.pump();
    expect(api.historyChanges, [false]);
    expect(state.profileCards.peek(me.id, 'server'), isNull);
    api.requests.last.complete(history(null));
    pending.complete(history(20));
    await oldCard;
    await tester.pumpAndSettle();
    expect(state.profileCards.peek(me.id, 'another-server'), isNull);
    expect(find.text('Zenless Zone Zero'), findsNothing);
    expect(find.text('7 days'), findsNothing);
    expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('unseen Destinova stories lead friends and do not offer private replies', (tester) async {
    mockDevices(tester);
    final api = _Api();
    final state = _StoryState(await SharedPreferences.getInstance(), api)
      ..user = User('me', 'me#0001')
      ..stories = [
        for (final author in [friend, User('destinova', 'Destinova')])
          Story({
            'author': author.id,
            'username': author.username,
            'id': 'story-${author.id}',
            'seen': 0,
            'expires': DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch,
          }),
      ];
    await tester.pumpWidget(AppScope(
      state: state,
      child: MaterialApp(theme: buildTheme(), home: Scaffold(body: StoryRow(state))),
    ));
    await tester.pump(const Duration(seconds: 1));
    final official = find.byKey(const ValueKey('story-destinova'));
    expect(tester.getCenter(official).dx, lessThan(tester.getCenter(find.text('Ari')).dx));
    // Its logo is decoded once, at half its size, for the row and the viewer.
    final logo = find.descendant(of: official, matching: find.byType(RawImage));
    while (tester.widget<RawImage>(logo).image == null) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
    expect(tester.widget<RawImage>(logo).image!.width, 512);
    final small = tester.widget<Image>(find.descendant(of: official, matching: find.byType(Image))).image;
    await tester.tap(official);
    await tester.pumpAndSettle();
    expect(tester.widget<CircleAvatar>(find.byType(CircleAvatar).last).backgroundImage, small);
    expect(find.widgetWithText(ListTile, 'Destinova'), findsOneWidget);
    expect(find.text('Send message'), findsNothing);
    await tester.dragFrom(tester.getCenter(find.byType(Scaffold).last), const Offset(0, -150));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    expect(api.viewerRequests, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
    state.dispose();
  });

  testWidgets('the mouse wheel over the stories scrolls them sideways, then the list around them', (tester) async {
    mockDevices(tester);
    final state = _StoryState(await SharedPreferences.getInstance(), _Api())
      ..user = User('me', 'me#0001')
      ..stories = [
        for (var i = 0; i < 12; i++)
          Story({
            'author': 'friend-$i',
            'username': 'Friend$i#0001',
            'id': 'story-$i',
            'seen': 0,
            'expires': DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch,
          }),
      ];
    await tester.pumpWidget(AppScope(
      state: state,
      child: MaterialApp(
        theme: buildTheme(),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 300,
              child: ListView(
                key: const ValueKey('around'),
                children: [StoryRow(state), const SizedBox(height: 3000)],
              ),
            ),
          ),
        ),
      ),
    ));
    await tester.pump(const Duration(seconds: 1));
    ScrollPosition position(Finder list) =>
        tester.state<ScrollableState>(find.descendant(of: list, matching: find.byType(Scrollable)).first).position;
    final row = position(find.byType(StoryRow));
    final around = position(find.byKey(const ValueKey('around')));
    final over = tester.getCenter(find.byType(StoryRow));
    Future<void> wheel(double by, int ms, {PointerDeviceKind kind = PointerDeviceKind.mouse}) async {
      await tester.sendEventToBinding(PointerScrollEvent(
        kind: kind,
        position: over,
        scrollDelta: Offset(0, by),
        timeStamp: Duration(milliseconds: ms),
      ));
      await tester.pump();
    }

    expect(row.maxScrollExtent, greaterThan(500));
    await wheel(100, 1000);
    expect((row.pixels, around.pixels), (100, 0));
    await wheel(-40, 1100);
    expect((row.pixels, around.pixels), (60, 0));
    // A spin that reaches the last story stops there; the next one scrolls the list around the row.
    await wheel(5000, 1200);
    await wheel(100, 1300);
    expect((row.pixels, around.pixels), (row.maxScrollExtent, 0));
    await wheel(30, 3000);
    expect((row.pixels, around.pixels), (row.maxScrollExtent, 30));
    await wheel(-30, 5000);
    expect((row.pixels, around.pixels), (row.maxScrollExtent - 30, 30));
    // Up and down on a touchpad stays with the list around it.
    await wheel(-30, 7000, kind: PointerDeviceKind.trackpad);
    expect((row.pixels, around.pixels), (row.maxScrollExtent - 30, 0));

    // With every story in view there's nothing to scroll: the wheel is the list's.
    state.stories = [];
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(AppScope(
      state: state,
      child: MaterialApp(
        theme: buildTheme(),
        home: Scaffold(
          body: ListView(
            key: const ValueKey('around'),
            children: [StoryRow(state), const SizedBox(height: 3000)],
          ),
        ),
      ),
    ));
    await tester.pump(const Duration(seconds: 1));
    await wheel(50, 9000);
    expect(position(find.byKey(const ValueKey('around'))).pixels, 50);
    await tester.pumpWidget(const SizedBox.shrink());
    state.dispose();
  });

  testWidgets('swiping up on stories shows viewers to the author and sends private replies to a friend', (tester) async {
    mockDevices(tester);
    final api = _Api();
    final me = User('me', 'me#0001');
    Story story(User author) => Story({
      'author': author.id,
      'username': author.username,
      'id': 'story-${author.id}',
      'seen': 0,
      'expires': DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch,
    });
    final state = _StoryState(await SharedPreferences.getInstance(), api)
      ..user = me
      ..stories = [story(me), story(friend)];
    await tester.pumpWidget(AppScope(
      state: state,
      child: MaterialApp(
        theme: buildTheme(),
        home: Scaffold(body: StoryRow(state)),
      ),
    ));
    Future<void> swipe(Offset offset) async {
      await tester.dragFrom(tester.getCenter(find.byType(Scaffold).last), offset);
      await tester.pumpAndSettle();
    }

    // One bubble for you: your story opens on a tap, and adding another is in reach on it and in the viewer.
    expect(find.text('Add story'), findsNothing);
    expect(find.byTooltip('Add to your story'), findsOneWidget);
    await tester.tap(find.text('Your story'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Add to your story'), findsNWidgets(2));
    await swipe(const Offset(0, -150));
    expect(api.viewerRequests, ['story-me']);
    expect(find.text('Seen by 1'), findsOneWidget);
    expect(find.text('Bea#0002'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    // "Add" in your story closes it and goes on to a new picture.
    final picks = <bool>[];
    storyPicturePicker = (_, {bool camera = false, bool video = false}) async {
      picks.add(camera);
      return null;
    };
    addTearDown(() => storyPicturePicker = pickStoryPicture);
    await tester.tap(find.byTooltip('Add to your story').last);
    await tester.pumpAndSettle();
    expect(find.text('Viewers'), findsNothing);
    // It asks: take a photo, film a video or choose one.
    await tester.tap(find.text('Choose a picture or video'));
    await tester.pumpAndSettle();
    expect(picks, [false]);
    // Your own stories stay with you: going on from them closes the viewer instead of running into your friends'.
    await tester.tap(find.text('Your story'));
    await tester.pumpAndSettle();
    await swipe(const Offset(-150, 0));
    expect(find.text('Send message'), findsNothing);
    expect(find.text('Viewers'), findsNothing);

    await tester.tap(find.text('Ari'));
    await tester.pumpAndSettle();
    await swipe(const Offset(0, -150));
    expect(api.viewerRequests, ['story-me']);
    expect(find.text('Reply privately to Ari#0001'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Nice!');
    expect(state.messages, isEmpty);
    await tester.tap(find.byTooltip('Send'));
    await tester.pumpAndSettle();
    expect(state.messages, [(friend.id, 'Story reply\nNice!')]);
    expect(state.storyIds, ['story-friend']);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    state.dispose();
  });

  testWidgets('you can delete your own stories, one at a time, and nobody else’s', (tester) async {
    mockDevices(tester);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.reset);
    final api = _Api();
    final me = User('me', 'me#0001');
    Story story(User author, String id) => Story({
      'author': author.id,
      'username': author.username,
      'id': id,
      'seen': 0,
      'expires': DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch,
    });
    final state = _StoryState(await SharedPreferences.getInstance(), api)
      ..user = me
      ..stories = [story(me, 'one'), story(me, 'two'), story(friend, 'theirs'), story(me, 'three')];
    await tester.pumpWidget(AppScope(
      state: state,
      child: MaterialApp(
        theme: buildTheme(),
        home: Scaffold(body: ListenableBuilder(listenable: state, builder: (_, _) => StoryRow(state))),
      ),
    ));
    Future<void> tap(Finder f) async {
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    final delete = find.byKey(const ValueKey('story-delete'));
    Future<void> remove() async {
      await tap(delete);
      expect(find.text('Delete this story?'), findsOneWidget);
      await tap(find.widgetWithText(FilledButton, 'Delete'));
    }

    int bars() => find.byType(LinearProgressIndicator).evaluate().length;
    List<String> left() => [for (final s in state.stories) s.id];

    await tap(find.text('Ari'));
    expect(find.text('Send message'), findsOneWidget);
    expect(delete, findsNothing);
    await tap(find.byTooltip('Close'));

    await tap(find.text('Your story'));
    expect(bars(), 3);
    await tap(delete);
    await tap(find.text('Cancel'));
    expect(api.deleted, isEmpty);
    // One that can't be deleted stays.
    api.deleteError = ApiException(0, 'Can’t reach the server.');
    await remove();
    expect(find.text('Can’t reach the server.'), findsOneWidget);
    expect(bars(), 3);
    expect(left(), ['one', 'two', 'theirs', 'three']);
    api.deleteError = null;
    // On to the next one…
    await remove();
    expect(find.text('Story deleted'), findsOneWidget);
    expect(api.deleted, ['one']);
    expect(bars(), 2);
    expect(left(), ['two', 'theirs', 'three']);
    // …from the last one back to the one before it…
    await tester.tapAt(tester.getCenter(find.text('Story unavailable')) + const Offset(60, 0));
    await tester.pumpAndSettle();
    await remove();
    expect(api.deleted, ['one', 'three']);
    expect(bars(), 1);
    // …and after the only one the viewer closes, with no story of yours left.
    await remove();
    expect(api.deleted, ['one', 'three', 'two']);
    expect(find.text('Viewers'), findsNothing);
    expect(left(), ['theirs']);
    expect(find.byKey(const ValueKey('story-ring')), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    state.dispose();
  });

  testWidgets('a story follows the finger down, springs back on a short pull and slides away on a long one', (
    tester,
  ) async {
    mockDevices(tester);
    final api = _Api();
    final me = User('me', 'me#0001');
    final state = AppState(await SharedPreferences.getInstance(), api)
      ..user = me
      ..stories = [
        Story({
          'author': me.id,
          'username': me.username,
          'id': 'mine',
          'seen': 0,
          'expires': DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch,
        }),
      ];
    await tester.pumpWidget(AppScope(
      state: state,
      child: MaterialApp(theme: buildTheme(), home: Scaffold(body: StoryRow(state))),
    ));
    await tester.tap(find.text('Your story'));
    await tester.pumpAndSettle();
    double scale() => tester
        .widgetList<Transform>(find.ancestor(of: find.text('Viewers'), matching: find.byType(Transform)))
        .map((t) => t.transform.storage[0])
        .reduce((a, b) => a < b ? a : b);
    final centre = tester.getCenter(find.text('Story unavailable'));

    final short = await tester.startGesture(centre);
    for (var i = 0; i < 6; i++) {
      await short.moveBy(const Offset(0, 10));
      await tester.pump();
    }
    expect(tester.getCenter(find.text('Story unavailable')).dy, greaterThan(centre.dy + 30));
    expect(scale(), lessThan(1));
    await short.up();
    await tester.pumpAndSettle();
    expect(find.text('Viewers'), findsOneWidget);
    expect(scale(), closeTo(1, .001));
    expect(tester.getCenter(find.text('Story unavailable')).dy, closeTo(centre.dy, .5));

    final long = await tester.startGesture(centre);
    for (var i = 0; i < 8; i++) {
      await long.moveBy(const Offset(0, 20));
      await tester.pump();
    }
    await long.up();
    await tester.pump(const Duration(milliseconds: 100));
    // Still on its way out, not gone at once.
    expect(find.text('Viewers'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.text('Viewers'), findsNothing);
    expect(find.text('Your story'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpWidget(const SizedBox.shrink());
    state.dispose();
  });

  testWidgets('watched stories stay in the row, greyed out after the unwatched ones, until a new one comes', (
    tester,
  ) async {
    mockDevices(tester);
    final api = _Api();
    final now = DateTime.now();
    final bea = User('bea', 'Bea#0002');
    Story story(User author, String id, {int seen = 0}) => Story({
      'author': author.id, 'username': author.username, 'id': id, 'seen': seen,
      'expires': now.add(const Duration(hours: 1)).millisecondsSinceEpoch,
    });
    final state = AppState(await SharedPreferences.getInstance(), api)
      ..user = User('me', 'me#0001')
      ..friends = Friends([User(friend.id, friend.username, streaming: Streaming(now)), bea], [], [])
      ..stories = [story(friend, 'first'), story(bea, 'old', seen: 1), story(friend, 'second')];
    await tester.pumpWidget(AppScope(
      state: state,
      child: MaterialApp(
        theme: buildTheme(),
        home: Scaffold(body: ListenableBuilder(
          listenable: state,
          builder: (_, _) => Column(children: [StoryRow(state), StoryReplay(state, friend.id)]),
        )),
      ),
    ));
    Color? ring(String author) => tester
        .widgetList<DecoratedBox>(
          find.descendant(
            of: find.descendant(
              of: find.byKey(ValueKey('story-$author')),
              matching: find.byKey(const ValueKey('story-ring')),
            ),
            matching: find.byType(DecoratedBox),
          ),
        )
        .map((box) => box.decoration)
        .whereType<BoxDecoration>()
        .map((d) => d.border)
        .whereType<Border>()
        .map((b) => b.top.color)
        .firstOrNull;
    double left(String author) => tester.getTopLeft(find.byKey(ValueKey('story-$author'))).dx;
    final seenRing = ring('bea');

    // No story of your own: one bubble to add one (the camera is offered after tapping it, not as a bubble).
    expect(find.text('Your story'), findsOneWidget);
    expect(find.text('Camera'), findsNothing);
    expect(ring('mine'), isNull);
    expect(find.text('LIVE'), findsOneWidget);
    expect(find.text('Ari'), findsNWidgets(2));
    expect(ring('friend'), accent);
    expect(seenRing, isNot(accent));
    expect(left('friend'), lessThan(left('bea')));

    await state.markWatched(state.stories.first);
    await tester.pump();
    expect(ring('friend'), accent);
    await state.markWatched(state.stories.last);
    await tester.pump();
    // Watched all the way: still there to watch again, after the unwatched ones, with a grey ring.
    expect(find.text('Ari'), findsNWidgets(2));
    expect(ring('friend'), seenRing);
    expect(find.text('LIVE'), findsOneWidget);
    expect(find.text('Replay story'), findsOneWidget);
    expect(api.views, ['first', 'second']);

    // With no story of your own, your bubble asks: take a photo, film a video or choose one (rather than opening a story).
    final picks = <bool>[];
    storyPicturePicker = (_, {bool camera = false, bool video = false}) async {
      picks.add(camera);
      return null;
    };
    addTearDown(() => storyPicturePicker = pickStoryPicture);
    await tester.tap(find.text('Your story'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose a picture or video'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Your story'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Take a photo'));
    await tester.pumpAndSettle();
    expect(picks, [false, true]);
    expect(find.text('Send message'), findsNothing);

    // Your own story: a coloured ring until you've seen it yourself, then grey like the rest.
    state.stories = [...state.stories, story(state.user!, 'mine')];
    state.notifyListeners();
    await tester.pump();
    expect(ring('mine'), accent);
    await state.markWatched(state.stories.last);
    await tester.pump();
    expect(ring('mine'), seenRing);
    state.stories = state.stories.where((s) => s.id != 'mine').toList();

    // Rewatching starts at the beginning.
    await tester.tap(find.byKey(const ValueKey('story-friend')));
    await tester.pumpAndSettle();
    expect(find.text('Send message'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    // A new story makes the ring coloured again, and the viewer picks up at it.
    state.stories = [...state.stories, story(friend, 'third')];
    state.notifyListeners();
    await tester.pump();
    expect(ring('friend'), accent);
    expect(find.text('Watch story'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('story-friend')));
    await tester.pumpAndSettle();
    final bars = tester.widgetList<LinearProgressIndicator>(find.byType(LinearProgressIndicator)).toList();
    expect(bars.map((b) => b.value == 1.0), [true, true, false]);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpWidget(const SizedBox.shrink());
    state.dispose();
  });

  testWidgets(
    'a centered profile stays mounted as data arrives and its menu closes independently',
    (tester) async {
      mockDevices(tester);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1200, 900);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final api = _Api();
      final state = AppState(await SharedPreferences.getInstance(), api)
        ..user = User('me', 'me#0001')
        ..friends = Friends([friend], [], []);
      await tester.pumpWidget(
        AppScope(
          state: state,
          child: MaterialApp(
            theme: buildTheme(),
            home: const Scaffold(body: Text('open')),
          ),
        ),
      );
      final context = tester.element(find.text('open'));
      unawaited(showProfile(context, state, friend));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 45));
      final panel = find.byType(StyledCard);
      final element = tester.element(panel);
      final box = tester.renderObject<RenderBox>(panel);
      final early = box.localToGlobal(box.size.center(Offset.zero));
      expect(early.dx, closeTo(600, .1));
      expect(early.dy, greaterThan(450));
      api.requests.single.complete(card('Profile ready'));
      await tester.pumpAndSettle();
      expect(tester.element(panel), same(element));
      expect(tester.getCenter(panel).dy, closeTo(450, .1));
      expect(find.text('Profile ready'), findsOneWidget);
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      expect(find.text('Block'), findsOneWidget);
      expect(find.text('Manage roles'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Block'), findsNothing);
      expect(tester.element(panel), same(element));
      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();
      expect(panel, findsNothing);
      await tester.pump(const Duration(seconds: 1));
    },
  );

  for (final still in [false, true]) {
    testWidgets(
      'bottom-left card keeps its anchor and proportions (reduced motion $still)',
      (tester) async {
        mockDevices(tester);
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1200, 900);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final api = _Api();
        final state = AppState(await SharedPreferences.getInstance(), api)
          ..user = User('me', 'me#0001');
        await tester.pumpWidget(
          AppScope(
            state: state,
            child: MaterialApp(
              theme: buildTheme(),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: still),
                child: child!,
              ),
              home: Scaffold(
                body: Stack(
                  children: [
                    Positioned(
                      left: 64,
                      bottom: 0,
                      width: 390,
                      child: UserBar(state),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        final bar = tester.getRect(find.byType(UserBar));
        final press = await tester.startGesture(
          bar.topLeft + const Offset(30, 30),
        );
        await tester.pump(const Duration(milliseconds: 125));
        expect(api.requests, hasLength(1));
        await press.up();
        await tester.pump();
        final panel = find.byType(StyledCard, skipOffstage: false);
        final element = tester.element(panel);
        double bottom() {
          final box = tester.renderObject<RenderBox>(panel);
          final origin = box.localToGlobal(Offset.zero);
          final corner = box.localToGlobal(box.size.bottomRight(Offset.zero));
          expect(origin.dx, closeTo(bar.left, .01));
          expect(
            (corner.dx - origin.dx) / box.size.width,
            closeTo((corner.dy - origin.dy) / box.size.height, .0001),
          );
          expect(tester.element(panel), same(element));
          return corner.dy;
        }

        final target = bar.top - 6;
        await tester.pump(const Duration(milliseconds: 36));
        final early = bottom();
        if (still) {
          expect(early, closeTo(target, .01));
        } else {
          expect(early, greaterThan(target));
          expect(early, lessThan(target + 16));
        }
        api.requests.single.complete(
          Profile(
            look: const ProfileLook(bio: 'Updated'),
            user: state.user!,
            joinedAt: DateTime(2023),
            mutualServers: [],
            mutualFriends: [],
            friend: null,
            blocked: false,
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
        expect(bottom(), lessThanOrEqualTo(early + .01));
        await tester.pumpAndSettle();
        expect(bottom(), closeTo(target, .01));
        expect(find.text('Updated'), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(panel, findsNothing);

        // A settings poll with an unchanged bio should leave the card warm.
        state.profileCards.syncLook(ProfileLook(bio: 'Updated'));
        await tester.tapAt(bar.topLeft + const Offset(30, 30));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 65));
        expect(api.requests, hasLength(1));
        expect(find.text('Updated'), findsOneWidget);
        // Interrupt the opening animation by clicking outside the panel.
        await tester.tapAt(const Offset(1000, 100));
        await tester.pumpAndSettle();
        expect(panel, findsNothing);
        state.profileCards.syncLook(const ProfileLook(bio: 'Changed'));
        expect(state.profileCards.peek('me', null), isNull);
        await tester.pump(const Duration(seconds: 1));
      },
    );
  }

  testWidgets(
    'first frame shows known details and reopened cards include the bio immediately',
    (tester) async {
      mockDevices(tester);
      final api = _Api();
      final state = AppState(await SharedPreferences.getInstance(), api)
        ..user = User('me', 'me#0001')
        ..friends = Friends([friend], [], []);
      await tester.pumpWidget(
        AppScope(
          state: state,
          child: MaterialApp(
            theme: buildTheme(),
            home: const Scaffold(body: Text('open')),
          ),
        ),
      );
      final context = tester.element(find.text('open'));
      unawaited(showProfile(context, state, friend));
      expect(api.requests, hasLength(1));
      await tester.pump();
      expect(
        find.textContaining('Friend', skipOffstage: false),
        findsOneWidget,
      );
      expect(find.byType(CircularProgressIndicator), findsNothing);
      api.requests.single.complete(card('Hello there'));
      await tester.pumpAndSettle();
      expect(find.text('Hello there', skipOffstage: false), findsOneWidget);
      Navigator.of(context).pop();
      await tester.pumpAndSettle();
      unawaited(showProfile(context, state, friend));
      await tester.pump();
      expect(find.text('Hello there', skipOffstage: false), findsOneWidget);
      expect(api.requests, hasLength(1));
      Navigator.of(context).pop();
      await tester.pumpAndSettle();
      state.profileCards.myLook = const ProfileLook(bio: 'Local bio');
      unawaited(showProfile(context, state, state.user!));
      await tester.pump();
      expect(find.text('Local bio', skipOffstage: false), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      api.requests.last.complete(card('done'));
      await tester.pump();
    },
  );

  testWidgets('servers and friends you share open and show what is pointed at', (tester) async {
    mockDevices(tester);
    final api = _Api();
    final state = AppState(await SharedPreferences.getInstance(), api)..user = User('me', 'me#0001');
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(
          theme: buildTheme(),
          home: const Scaffold(body: Text('open')),
        ),
      ),
    );
    unawaited(showProfile(tester.element(find.text('open')), state, friend));
    await tester.pump();
    api.requests.single.complete(
      Profile(
        look: const ProfileLook(),
        user: friend,
        joinedAt: DateTime(2023),
        mutualServers: [GroupSummary('g', 'Shared server', false)],
        mutualFriends: [User('bea', 'Bea#0002')],
        friend: null,
        blocked: false,
      ),
    );
    await tester.pumpAndSettle();
    for (final (header, row) in [('MUTUAL SERVERS — 1', 'Shared server'), ('MUTUAL FRIENDS — 1', 'Bea')]) {
      await tester.ensureVisible(find.text(header));
      await tester.tap(find.text(header));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull); // (Flutter says so when a row's effects would be hidden)
      expect(find.text(row), findsOneWidget);
    }
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });
}
