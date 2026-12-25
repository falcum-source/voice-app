import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:destinova/api.dart';
import 'package:destinova/audio_mode.dart' show audioEngineReady;
import 'package:destinova/com.dart' show ComState;
import 'package:destinova/e2ee.dart';
import 'package:destinova/l10n/language.dart';
import 'package:destinova/main.dart' show AppScope;
import 'package:destinova/pictures.dart';
import 'package:destinova/ui/custom_emoji.dart' show iconPictures;
import 'package:destinova/ui/link_card.dart' show LinkCards;
import 'package:destinova/ui/app_links.dart' show joinFromInvite;
import 'package:destinova/ui/chat_view.dart' show ChatScreen, ChatView;
import 'package:destinova/ui/home_screen.dart' show HomeScreen;
import 'package:destinova/ui/settings_screen.dart' show SettingsScreen;
import 'package:destinova/ui/theme.dart' show buildTheme;
import 'package:destinova/ui/window_active.dart' show windowActive;
import 'package:destinova/state.dart';
import 'package:destinova/voice.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:livekit_client/livekit_client.dart'
    show ConnectException, ConnectOptions, ConnectionErrorReason, FastConnectOptions, Room, RoomOptions;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _dm = DmChat(
  id: 'dm',
  isGroup: false,
  title: 'Ana',
  name: null,
  ownerId: 'ana',
  isOwner: false,
  members: [],
  channelId: 'private',
  unread: 0,
);

Group _group(String name) => Group(id: 'team', name: name, isOwner: false, inviteCode: '', rooms: [], members: []);
MyEmojis _emojis() => MyEmojis(mine: [CustomEmoji('custom1', 'old')]);

class _Keys extends E2ee {
  _Keys() : super(null);
  @override
  Future<void> start({String? password}) async {}
}

class _Networks extends Fake implements Connectivity {
  final events = StreamController<List<ConnectivityResult>>.broadcast();
  ConnectivityResult current = ConnectivityResult.mobile;

  @override
  Stream<List<ConnectivityResult>> get onConnectivityChanged => events.stream;

  @override
  Future<List<ConnectivityResult>> checkConnectivity() async => [current];

  void switchTo(ConnectivityResult result) {
    current = result;
    events.add([result]);
  }
}

ComState _com(Map<String, dynamic> more) => ComState.fromJson({'readyCheck': true, ...more});

class _Api extends Api {
  @override
  Future<ComState> matchmaking(String groupId, [Map<String, dynamic>? action]) async => _com({
    'offer': {'id': 'offer42', 'size': 1, 'mode': 'Elimination', 'accepted': 0, 'seconds': 20, 'maps': <Object>[]},
  });

  _Api() : super('https://example.com', token: 'first');
  final _keys = _Keys();
  @override
  E2ee get e2ee => _keys;
  final pending = Completer<Group>();
  final friendLoads = <Completer<(Friends, String)>>[];
  @override
  Future<(Friends, String)> friends() {
    final load = Completer<(Friends, String)>();
    friendLoads.add(load);
    return load.future;
  }

  final custom = Completer<MyEmojis>();
  final recent = Completer<List<String>>();
  int loads = 0;
  bool removed = false;
  int? failure;
  int attempts = 0;
  int calls = 0;
  int changes = 0;
  @override
  void networkChanged() {
    changes++;
    super.networkChanged();
  }

  List<IncomingCall> ringing = [];
  String? friendsMark;
  bool callsLost = false;
  int dmLoads = 0;
  final storyFeed = <Story>[];
  final pendingView = Completer<void>();
  @override
  Future<void> viewStory(String id) => pendingView.future;

  String? preview;
  int unread = 0;
  int lastAt = 123;
  final startingDm = Completer<DmChat>();
  int sends = 0;

  @override
  Future<DmChat> startDm(List<String> userIds, {String? name, bool group = false}) => startingDm.future;

  @override
  Future<ChatMessage> sendMessage(
    String channelId,
    String text, {
    String? replyTo,
    String? pictureId,
    List<String> morePictureIds = const [],
    bool forwarded = false,
    bool replyPing = true,
    String? storyId,
    String? fallback,
    String? sendTag,
  }) async {
    sends++;
    throw ApiException(500, 'Unexpected send.');
  }

  @override
  Future<(User, bool, (ProfileLook, Map<String, dynamic>))> meAndAdmin() async {
    attempts++;
    if (failure == 511) throw ApiException.unexpectedResponse();
    if (failure != null) throw ApiException(failure!, 'Offline');
    return (User('me', 'me#0001'), false, (const ProfileLook(), <String, dynamic>{}));
  }

  @override
  Future<(List<IncomingCall>, String)> incomingCalls(String mark) async {
    calls++;
    if (callsLost) throw ApiException.unreachable();
    lastFriends = friendsMark;
    lastMove = moved;
    return (ringing, '1');
  }

  @override
  Future<(List<DmChat>, List<DmChat>, String, List<DmChat>, List<Story>)> dms() async {
    dmLoads++;
    final dm = DmChat.fromJson({
      'id': _dm.id,
      'channelId': _dm.channelId,
      'title': _dm.title,
      'ownerId': _dm.ownerId,
      'members': <Object>[],
      'unread': unread,
      if (preview != null) 'last': {'text': preview, 'at': lastAt},
    });
    return ([dm], <DmChat>[], '$unread/$lastAt', <DmChat>[], storyFeed);
  }

  @override
  Future<void> leaveVoice() async {}

  ApiException? blocksFailure, restrictsFailure;
  @override
  Future<List<User>> blocked() async => blocksFailure == null ? [User('bad', 'bad#0001')] : throw blocksFailure!;
  @override
  Future<List<User>> restricted() async => restrictsFailure == null ? [User('odd', 'odd#0001')] : throw restrictsFailure!;

  final statuses = <Completer<void>>[];
  @override
  Future<void> setStatus(String status) => (statuses..add(Completer())).last.future;

  final names = <Completer<User>>[];
  @override
  Future<User> setDisplayName(String displayName) => (names..add(Completer())).last.future;

  final layouts = <(List<String>, Completer<Group>)>[];
  @override
  Future<Group> saveLayout(
    String groupId, {
    required List<String> categories,
    required List<({bool room, String id, String? categoryId})> items,
  }) => (layouts..add(([for (final i in items) i.id], Completer()))).last.$2.future;

  final leaving = Completer<void>();
  @override
  Future<void> leaveGroup(String id) => leaving.future;

  @override
  Future<VoicePass> voicePass(String roomId) async {
    passes?.add(roomId);
    return passes == null ? throw ApiException(409, 'Room full.') : VoicePass('wss://voice.invalid', 'pass ${passes!.length}', roomId);
  }

  /// The rooms a pass was asked for (null: every room is full).
  List<String>? passes;
  VoiceMove? moved;

  final answered = <String>[];
  @override
  Future<VoicePass> callPass(String chatId) async {
    answered.add(chatId);
    throw ApiException(409, 'Over.');
  }

  @override
  Future<(Group, String?)> joinGroup(String code) async => (await pending.future, 'welcome');

  @override
  Future<Group> group(String id) {
    loads++;
    return pending.future;
  }

  @override
  Future<(Group, String, String)> groupWhenChanged(String id, String mark) async {
    if (removed) throw ApiException(404, 'Server no longer available.');
    return (await group(id), '1', 'raw');
  }

  @override
  Future<(List<GroupSummary>, String)> groups() async =>
      (removed ? <GroupSummary>[] : [GroupSummary('team', 'Team', false)], 'raw');

  @override
  Future<Map<String, String?>> live(Map<String, String> marks, http.Client client) =>
      Completer<Map<String, String?>>().future;

  @override
  Future<void> markRead(String channelId, int seq) async {}

  int pageLoads = 0;
  bool connected = false;

  /// The newest message in every chat, and how far you've read (null: there are none).
  (int newest, int read)? written;
  @override
  Future<ChannelPage> messages(String channelId, {int? before, String? mark}) async {
    if (!connected) return Completer<ChannelPage>().future;
    pageLoads++;
    return ChannelPage.fromJson({
      'channel': channelId == _dm.channelId ? {'kind': 'dm', 'name': 'Ana'} : {'kind': 'server', 'name': channelId},
      'messages': [
        for (var i = 1; i <= (written?.$1 ?? 0); i++)
          {'id': 'm$i', 'seq': i, 'userId': 'ana', 'username': 'ana#0001', 'text': 'message $i', 'at': 1000 * i},
      ],
      'readSeq': ?written?.$2,
      'mark': 'page-$pageLoads',
    });
  }

  @override
  Future<MyEmojis> myEmojis() => custom.future;
  @override
  Future<List<String>> recentEmojis() => recent.future;
  @override
  Future<void> signOut() async {}
}

/// A call the voice server doesn't let you into yet.
class _Room extends Room {
  _Room(RoomOptions options, this.used) : super(roomOptions: options);
  final List<String> used;

  @override
  Future<void> connect(
    String url,
    String token, {
    ConnectOptions? connectOptions,
    @Deprecated('') RoomOptions? roomOptions,
    @Deprecated('') FastConnectOptions? fastConnectOptions,
  }) {
    used.add(token);
    return Completer<void>().future;
  }

  @override
  Future<void> disconnect() async {}
}

Future<(AppState, _Api)> _open(WidgetTester tester, {Connectivity? connectivity}) async {
  for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/audioRoutes', 'destinova/desktop']) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      MethodChannel(name),
      (call) async => call.method == 'getSources' ? <String, Object>{'sources': <Object>[]} : null,
    );
  }
  FlutterSecureStorage.setMockInitialValues({});
  SharedPreferences.setMockInitialValues({'alerts.notifications': false});
  final api = _Api();
  final state = AppState(await SharedPreferences.getInstance(), api, connectivity: connectivity)..user = User('me', 'me#0001');
  await tester.pump(const Duration(seconds: 1)); // Initial audio device check.
  return (state, api);
}

void main() {
  testWidgets('a late story view cannot mark the same story watched on another account', (tester) async {
    final (state, api) = await _open(tester);
    final story = Story({
      'id': 'shared',
      'author': 'ana',
      'username': 'ana#0001',
      'expires': DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch,
    });
    api.storyFeed.add(story);
    await state.loadDms();
    final pending = state.markWatched(state.stories.single);
    await state.signOut();
    expect(state.stories, isEmpty);
    api.token = 'second';
    state.user = User('other', 'other#0001');
    await state.loadDms();
    api.pendingView.complete();
    await pending;
    expect(state.watched(state.stories.single), isFalse);
    await state.markWatched(story);
    expect(state.watched(story), isTrue);
    await state.signOut();
    expect(state.watched(story), isFalse);
    state.dispose();
  });

  testWidgets('obsolete friend refresh cannot roll back presence or a local mutation', (tester) async {
    final (state, api) = await _open(tester);
    final old = state.loadFriends();
    final fresh = state.loadFriends();
    final friend = User('friend', 'friend#0001');
    api.friendLoads[1].complete((Friends([friend], [], []), 'new'));
    await fresh;
    api.friendLoads[0].complete((Friends.empty(), 'old'));
    await old;
    expect(state.friends.friends.single.id, 'friend');
    final pending = state.loadFriends();
    state.friends = Friends.empty();
    api.friendLoads.last.complete((Friends([friend], [], []), 'new'));
    await pending;
    expect(state.friends.friends, isEmpty);
    state.dispose();
  });

  testWidgets('a server notification checks current visibility and skips the default channel', (tester) async {
    final (state, api) = await _open(tester);
    api.pending.complete(Group(id: 'team', name: 'Team', isOwner: false, inviteCode: '', rooms: [], members: [],
      channels: [TextChannel('main', 'main'), TextChannel('other', 'other')]));
    final shown = <String>[];
    void show(TextChannel channel) => shown.add(channel.id);
    state.openTarget('group:team:other:m1', showChannel: show);
    await tester.pump();
    expect(shown, ['other']);
    expect(state.chat, isNull);
    state.openTarget('group:team:removed:m2', showChannel: show);
    await tester.pump();
    expect(shown, ['other']);
    state.dispose();
  });

  testWidgets('a phone changes networks without losing its session or waiting on the old chat socket', (tester) async {
    final routes = _Networks();
    final (state, api) = await _open(tester, connectivity: routes);
    addTearDown(() => windowActive.value = true);
    await state.prefs.setString('lastView', 'friends');
    api.failure = 511;
    await state.resumeSession();
    expect(state.connectionHint, contains('Wi-Fi'));
    routes.switchTo(ConnectivityResult.mobile);
    routes.switchTo(ConnectivityResult.none);
    await tester.pump();
    expect(api.attempts, 1, reason: 'skip the initial report and wait for an available network');
    api.failure = null;
    api.connected = true;
    routes.switchTo(ConnectivityResult.wifi);
    await tester.pump();
    expect(api.attempts, 2);
    expect(state.reconnecting, isFalse);
    expect(state.connectionHint, isNull);
    expect(api.calls, 1);
    state.openDmChat(state.dms.single);
    await tester.pump();
    expect(api.pageLoads, 1);
    routes.switchTo(ConnectivityResult.mobile);
    await tester.pump();
    expect(api.calls, 2);
    expect(api.pageLoads, 2);
    expect(api.changes, 3);
    windowActive.value = false;
    routes.current = ConnectivityResult.wifi; // no event while backgrounded
    await tester.pump();
    expect(api.changes, 3);
    windowActive.value = true;
    await tester.pump();
    routes.switchTo(ConnectivityResult.wifi); // a late duplicate
    await tester.pump();
    expect(api.changes, 4);
    expect(api.pageLoads, 3);
    expect(api.token, 'first');
    await state.signOut();
    state.dispose();
    expect(routes.events.hasListener, isFalse);
    await routes.events.close();
  }, variant: const TargetPlatformVariant({TargetPlatform.iOS, TargetPlatform.android}));

  testWidgets('a phone refreshes the open chat immediately on each return to the foreground', (tester) async {
    final (state, api) = await _open(tester);
    addTearDown(() => windowActive.value = true);
    api.connected = true;
    await state.loadDms();
    state.openDmChat(state.dms.single);
    await tester.pump();
    expect(api.pageLoads, 1);
    for (var i = 1; i <= 3; i++) {
      windowActive.value = false;
      await tester.pump();
      expect(api.pageLoads, i);
      windowActive.value = true;
      await tester.pump();
      expect(api.pageLoads, i + 1);
    }
    await state.signOut();
    state.dispose();
  }, variant: const TargetPlatformVariant({TargetPlatform.iOS, TargetPlatform.android}));

  testWidgets('a newly unlocked preview appears on the next poll even with identical encrypted data', (tester) async {
    final (state, api) = await _open(tester);
    api.preview = unreadableText;
    await state.loadDms();
    expect(state.dms.single.lastText, unreadableText);
    api.preview = 'Message opened';
    await state.loadDms(poll: true);
    expect(state.dms.single.lastText, 'Message opened');
    // The same for one that opens while you go Home.
    api.preview = unreadableText;
    await state.loadDms();
    api.preview = 'Opened meanwhile';
    state.openHome();
    await tester.pump();
    expect(state.dms.single.lastText, 'Opened meanwhile');
    await state.signOut();
  });

  testWidgets('opening a DM clears its badge, ignores stale unread counts and allows the next message', (tester) async {
    final (state, api) = await _open(tester);
    api.preview = 'Already read';
    api.unread = 1;
    await state.loadDms();
    expect(state.alerts.count, 1);
    state.openDmChat(state.dms.single);
    expect(state.alerts.count, 0);
    await state.loadDms(poll: true);
    expect(state.alerts.count, 0);
    await state.loadDms();
    expect(state.dms.single.unread, 0);
    state.closeChannel();
    api.preview = 'A different message';
    api.lastAt++;
    await state.loadDms(poll: true);
    expect(state.alerts.count, 1);
    expect(state.dms.single.unread, 1);
    await state.signOut();
  });

  for (final action in ['open', 'quick send', 'new group']) {
    testWidgets('a late conversation cannot carry a $action to another account', (tester) async {
      final (state, api) = await _open(tester);
      final work = switch (action) {
        'open' => state.messageUser('ana'),
        'quick send' => state.sendDm('ana', 'Private message'),
        _ => state.startGroupChat(['ana', 'joe']),
      };
      api.token = 'second';
      api.startingDm.complete(_dm);
      await expectLater(work, throwsA(isA<ApiException>()));
      expect(api.sends, 0);
      expect(state.dms, isEmpty);
      expect(state.chat, isNull);
      await state.signOut();
    });
  }

  testWidgets('joining an invite opens the chosen channel as a phone page and Back returns to its server', (
    tester,
  ) async {
    final (state, api) = await _open(tester);
    tester.view.physicalSize = const Size(360, 680);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    api.pending.complete(
      Group(
        id: 'team',
        name: 'Team',
        isOwner: false,
        inviteCode: 'TESTCODE',
        rooms: [],
        members: [],
        channels: [TextChannel('main', 'main'), TextChannel('welcome', 'welcome')],
      ),
    );
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(
          theme: buildTheme(),
          home: Scaffold(
            body: Builder(
              builder: (context) =>
                  TextButton(onPressed: () => joinFromInvite(context, state, 'TESTCODE'), child: const Text('Join')),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Join'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(state.group?.id, 'team');
    expect(state.chat?.channelId, 'welcome');
    expect(find.byType(ChatScreen), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(state.chat, isNull);
    expect(state.group?.id, 'team');
    expect(find.text('Join'), findsOneWidget);
    await state.signOut();
  }, variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}));

  for (final wide in [true, false]) {
    testWidgets('a DM notification closes Settings on a ${wide ? "wide" : "narrow"} screen', (tester) async {
      final (state, _) = await _open(tester);
      await state.loadDms();
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(wide ? 1200 : 390, 800);
      await tester.pumpWidget(
        AppScope(
          state: state,
          child: MaterialApp(theme: buildTheme(), home: const HomeScreen()),
        ),
      );
      final navigator = tester.state<NavigatorState>(find.byType(Navigator).first);
      final settings = MaterialPageRoute<void>(builder: (_) => const SettingsScreen());
      unawaited(navigator.push(settings));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(SettingsScreen), findsOneWidget);

      state.alerts.onOpen!('dm:dm');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(settings.isActive, isFalse);
      expect(state.chat?.channelId, 'private');
      expect(navigator.canPop(), !wide);
      await tester.pumpWidget(const SizedBox.shrink());
      await state.signOut();
    });
  }

  for (final server in [false, true]) {
    testWidgets('tapping a notification of the ${server ? "channel" : "DM"} on screen keeps its page', (tester) async {
      final (state, api) = await _open(tester);
      addTearDown(() => windowActive.value = true);
      api
        ..connected = true
        ..written = (3, 3)
        ..pending.complete(Group(id: 'team', name: 'Team', isOwner: false, inviteCode: '', rooms: [], members: [],
            channels: [TextChannel('main', 'main'), TextChannel('other', 'other')]));
      await state.loadDms();
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 800);
      await tester.pumpWidget(
        AppScope(
          state: state,
          child: MaterialApp(
            theme: buildTheme(),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLanguage.names.keys,
            home: const HomeScreen(),
          ),
        ),
      );
      Future<void> settle() async {
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      void tap(int message) => state.alerts.onOpen!(server ? 'group:team:other:m$message' : 'dm:dm');
      tap(3);
      await settle();
      final chat = state.chat!, view = tester.state(find.byType(ChatView)), loads = api.pageLoads;
      expect(chat.channelId, server ? 'other' : 'private');
      await tester.enterText(find.byType(TextField), 'half a sen');
      await tester.pump();

      // You leave the app, 25 messages come, and you tap the notification.
      windowActive.value = false;
      await tester.pump();
      api.written = (28, 3);
      tap(28);
      windowActive.value = true;
      await settle();
      expect(state.chat, same(chat));
      expect(tester.state(find.byType(ChatView)), same(view));
      expect(find.text('half a sen'), findsOneWidget);
      expect(find.textContaining('25 new messages'), findsOneWidget);
      expect(find.text('message 28'), findsOneWidget);
      expect(chat.focusId, server ? 'm28' : null);
      expect(api.pageLoads, loads + 1); // what the app asks for anyway as it comes back

      // Again, with nothing new.
      windowActive.value = false;
      await tester.pump();
      api.written = (28, 28);
      tap(28);
      windowActive.value = true;
      await settle();
      expect(tester.state(find.byType(ChatView)), same(view));
      expect(find.textContaining('new message'), findsNothing);

      // With Settings over it, the chat opens again as from anywhere else.
      final navigator = tester.state<NavigatorState>(find.byType(Navigator).first);
      final settings = MaterialPageRoute<void>(builder: (_) => const SettingsScreen());
      unawaited(navigator.push(settings));
      await settle();
      tap(28);
      await settle();
      expect(settings.isActive, isFalse);
      expect(find.byType(ChatView), findsOneWidget);
      expect(state.chat?.channelId, chat.channelId);
      expect(state.chat, isNot(same(chat)));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 10));
      await state.signOut();
    });
  }

  for (final wide in [true, false]) {
    testWidgets('a match found in a DM with Settings open shows Play on a ${wide ? "wide" : "narrow"} screen', (
      tester,
    ) async {
      final (state, api) = await _open(tester);
      await state.loadDms();
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(wide ? 1400 : 390, 900);
      await tester.pumpWidget(
        AppScope(
          state: state,
          child: MaterialApp(
            theme: buildTheme(),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLanguage.names.keys,
            home: const HomeScreen(),
          ),
        ),
      );
      state.alerts.onOpen!('dm:dm');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      final navigator = tester.state<NavigatorState>(find.byType(Navigator).first);
      unawaited(navigator.push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen())));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(SettingsScreen), findsOneWidget);
      expect(state.chat?.channelId, 'private');

      api.pending.complete(
        Group(
          id: 'com',
          name: 'COM',
          isOwner: false,
          inviteCode: '',
          rooms: [],
          members: [User('me', 'me#0001')],
          channels: [TextChannel('text', 'text'), TextChannel('play', 'play', kind: 'com')],
        ),
      );
      state.comWatch.follow('com', _com({'queued': 1}), target: 'group:com:play');
      await tester.pump(const Duration(seconds: 4));
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 500));
      }
      expect(find.byType(SettingsScreen), findsNothing);
      expect(state.group?.id, 'com');
      expect(state.showFriends, isFalse);
      expect(state.chat?.channelId, 'play');
      expect(find.text('Accept match'), findsOneWidget);
      expect(navigator.canPop(), !wide);
      expect(state.comWatch.offer, isNull); // no card over it
      await tester.pumpWidget(const SizedBox.shrink());
      await state.signOut();
    });
  }

  testWidgets('a notification waits for the DM list on launch and opens the newest target once', (tester) async {
    final (state, _) = await _open(tester);
    final opened = <String>[];
    state.showFromNotification = opened.add;
    await state.prefs.setString('lastView', 'friends');
    final resume = state.resumeSession();
    state.alerts.onOpen!('group:team');
    state.alerts.onOpen!('dm:dm');
    expect(opened, isEmpty);
    await resume;
    await tester.pump();
    expect(opened, ['dm:dm']);
    await state.loadDms();
    expect(opened, ['dm:dm']);
    await state.signOut();
  });

  testWidgets('a notification received before the phone screen is ready opens its chat as a page', (tester) async {
    final (state, _) = await _open(tester);
    final opened = <String>[];
    await state.loadDms();
    state.alerts.onOpen!('dm:dm');
    state.showFromNotification = opened.add;
    await tester.pump();
    expect(opened, ['dm:dm']);
    await state.signOut();
  });

  testWidgets('the next account does not open a pending notification', (tester) async {
    final (state, _) = await _open(tester);
    final opened = <String>[];
    state.starting = true;
    state.alerts.onOpen!('dm:dm');
    await state.signOut();
    state.api.token = 'second';
    state.user = User('new', 'new#0001');
    state.showFromNotification = opened.add;
    await state.loadDms();
    await tester.pump();
    expect(opened, isEmpty);
    await state.signOut();
  });

  test('an expired voice pass is renewed once and the new microphone permission is respected', () async {
    final old = VoicePass('url', 'old', 'room');
    final fresh = VoicePass('url', 'new', 'room', muted: true);
    final used = <VoicePass>[];
    final expired = ConnectException('expired', reason: ConnectionErrorReason.NotAllowed, statusCode: 401);
    var requests = 0;
    Future<VoicePass> renew() async {
      requests++;
      return fresh;
    }

    await VoiceController.connectWithPass(
      old,
      current: () => true,
      renew: renew,
      connect: (pass) async {
        used.add(pass);
        if (pass == old) throw expired;
      },
    );
    expect(used, [old, fresh]);
    expect(used.last.muted, isTrue);
    expect(requests, 1);
    await expectLater(
      VoiceController.connectWithPass(old, current: () => true, renew: renew, connect: (pass) async => throw expired),
      throwsA(same(expired)),
    );
    expect(requests, 2);
  });

  test('leaving during voice renewal cancels the retry, and a revoked permission is not retried', () async {
    final pass = VoicePass('url', 'old', 'room');
    var joined = true;
    final errors = <int>[];
    Future<void> connect(int code) => VoiceController.connectWithPass(
      pass,
      current: () => joined,
      renew: () async {
        joined = false;
        return pass;
      },
      connect: (_) async {
        errors.add(code);
        throw ConnectException('refused', reason: ConnectionErrorReason.NotAllowed, statusCode: code);
      },
    );
    await expectLater(connect(403), throwsA(isA<ConnectException>()));
    expect(joined, isTrue);
    await connect(401);
    expect(joined, isFalse);
    expect(errors, [403, 401]);
  });

  test('voice errors give an action without exposing the underlying exception', () {
    final timeout = ConnectException('internal detail', reason: ConnectionErrorReason.Timeout);
    final message = VoiceController.joinProblem(timeout);
    expect(message, contains('timed out'));
    expect(message, isNot(contains('internal detail')));
    expect(VoiceController.joinProblem(ApiException(409, 'Room full.')), 'Room full.');
    expect(VoiceController.microphoneProblem(Exception('NotAllowedError')), contains('Allow microphone access'));
    expect(VoiceController.microphoneProblem(Exception('NotFoundError')), contains('No microphone found'));
  });

  testWidgets('a failed attempt to join voice keeps the same chat and its draft in view', (tester) async {
    final (state, _) = await _open(tester);
    state.group = _group('Team');
    state.openChannel(TextChannel('general', 'General'));
    final chat = state.chat;
    final joining = state.joinVoice(VoiceRoom('lobby', 'Lobby', []));
    await tester.pump(const Duration(seconds: 1));
    await joining;
    expect(state.voice.error, 'Room full.');
    expect(state.voice.connecting, isFalse);
    expect(state.chat, same(chat));
    await state.signOut();
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('moved to another room by a moderator: joined with a new pass, not one fetched before', (tester) async {
    final (state, api) = await _open(tester);
    audioEngineReady = Future.value(); // the test before's belongs to its own clock
    await state.prefs.setString('lastView', 'friends');
    final used = <String>[];
    // (A room keeps a timer of its own, which would hold up the end of the test.)
    state.voice.makeRoom = (options) => Zone.root.run(() => _Room(options, used));
    api.passes = [];
    unawaited(state.voice.warmUp(api, ['lobby', 'staff']));
    await tester.pump(const Duration(seconds: 1));
    expect(api.passes, ['lobby', 'staff']);
    unawaited(state.voice.join(api, groupId: 'team', roomId: 'lobby', roomName: 'Lobby', gameAudio: false));
    await tester.pump(const Duration(seconds: 1));
    expect(used, ['pass 1'], reason: 'the one fetched ahead');
    api.moved = VoiceMove('move', 'team', 'lobby', 'staff', 'Staff', 'ana');
    unawaited(state.resumeSession());
    await tester.pump(const Duration(seconds: 1));
    expect(state.voice.roomId, 'staff');
    expect(api.passes, ['lobby', 'staff', 'staff']);
    expect(used, ['pass 1', 'pass 3']);
    await state.signOut();
    await tester.pump(const Duration(seconds: 30));
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('answering a call from the chat on screen answers it', (tester) async {
    final (state, api) = await _open(tester);
    audioEngineReady = Future.value(); // the test before's belongs to its own clock
    await state.loadDms();
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 800);
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(theme: buildTheme(), home: const HomeScreen()),
      ),
    );
    api
      ..ringing = [IncomingCall('dm', 'Ana', false, 'ana', 'ana#0001')]
      ..pending.complete(_group('Team'));
    await state.resumeSession();
    state.alerts.onOpen!('dm:dm');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    final view = tester.state(find.byType(ChatView));
    expect(api.answered, isEmpty);
    state.alerts.onCallButton!('dm', true);
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.state(find.byType(ChatView)), same(view));
    expect(api.answered, ['dm']);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 10)); // the call that couldn't be joined is let go
    await state.signOut();
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('a saved session recovers from an offline launch and loads calls and DMs once', (tester) async {
    final (state, api) = await _open(tester);
    state.wideLayout = true;
    await state.prefs.setString('lastView', 'dm:dm');
    api.failure = 0;
    await state.resumeSession();
    expect(state.signedIn, isTrue);
    expect(state.reconnecting, isTrue);
    expect(state.starting, isFalse);
    expect(api.calls, 0);
    api.failure = null;
    api.pending.complete(_group('Team'));
    await tester.pump(const Duration(seconds: 3));
    expect(api.attempts, 2);
    expect(state.reconnecting, isFalse);
    expect(api.calls, 1);
    expect(api.dmLoads, 1);
    expect(state.chat?.channelId, 'private');
    await state.signOut();
  });

  testWidgets('who you blocked is asked for again when that request is dropped as the app opens', (tester) async {
    final (state, api) = await _open(tester);
    await state.prefs.setString('lastView', 'friends');
    api.blocksFailure = ApiException.unreachable();
    api.restrictsFailure = ApiException(404, 'An older server');
    await state.resumeSession();
    await tester.pump();
    expect(state.reconnecting, isFalse);
    expect(state.isBlocked('bad'), isFalse);
    await tester.pump(const Duration(seconds: 15));
    expect(state.isBlocked('bad'), isFalse, reason: 'still offline');
    api.blocksFailure = null;
    await tester.pump(const Duration(seconds: 15));
    expect(state.isBlocked('bad'), isTrue);
    expect(state.restricted, isEmpty);

    // A list that's known isn't emptied by a dropped request.
    api.restrictsFailure = null;
    await state.loadBlocked();
    api.restrictsFailure = ApiException(502, 'Restarting');
    await expectLater(state.loadBlocked(), throwsA(api.restrictsFailure));
    expect(state.isRestricted('odd'), isTrue);
    api.blocksFailure = ApiException.unreachable();
    await state.signOut();
    await tester.pump(const Duration(minutes: 1));
    expect(state.blocked, isEmpty);
  });

  testWidgets('your friends are asked for again when that request is dropped, as the app opens or later', (tester) async {
    final (state, api) = await _open(tester);
    await state.prefs.setString('lastView', 'friends');
    void answer(List<String> asking) =>
        api.friendLoads.last.complete((Friends([], [for (final id in asking) User(id, '$id#0001')], []), '$asking'));

    api.friendsMark = 'a.1';
    await state.resumeSession();
    await tester.pump();
    api.friendLoads.single.completeError(ApiException.unreachable());
    await tester.pump(const Duration(seconds: 15));
    expect(api.friendLoads, hasLength(2));
    answer(['ann']);
    await tester.pump();
    expect(state.newFriendRequests, 1);

    // Someone else asks: the server says once that something changed.
    api.friendsMark = 'a.2';
    state.live.retry('calls');
    await tester.pump();
    expect(api.friendLoads, hasLength(3));
    api.friendLoads.last.completeError(ApiException(502, 'Restarting'));
    await tester.pump(const Duration(seconds: 15));
    expect(api.friendLoads, hasLength(4));
    answer(['ann', 'bob']);
    await tester.pump(const Duration(minutes: 2));
    expect(state.newFriendRequests, 2);
    expect(api.friendLoads, hasLength(4), reason: 'it has them');
    await state.signOut();
  });

  testWidgets('who asks to be friends before the app hears of changes is not missed', (tester) async {
    final (state, api) = await _open(tester);
    // (Also with the second account, whose friends have changed as often as those of the first.)
    for (final me in ['first', 'second']) {
      api.token = me;
      state.user = User(me, '$me#0001');
      await state.prefs.setString('lastView', 'friends');
      api
        ..friendLoads.clear()
        ..callsLost = true;
      await state.resumeSession();
      await tester.pump();
      api.friendLoads.single.complete((Friends.empty(), 'none'));
      await tester.pump();
      api
        ..callsLost = false
        ..friendsMark = 'a.2';
      await tester.pump(const Duration(minutes: 1));
      expect(api.friendLoads, hasLength(2), reason: me);
      api.friendLoads.last.complete((Friends([], [User('ann', 'ann#0001')], []), 'ann'));
      await tester.pump(const Duration(minutes: 1));
      expect(state.newFriendRequests, 1);
      expect(api.friendLoads, hasLength(2), reason: 'it has them');
      await state.signOut();
    }
  });

  testWidgets('a status that could not be saved only puts itself back', (tester) async {
    final (state, api) = await _open(tester);
    state.user = User('me', 'me#0001', status: 'online');
    var saving = state.setStatus('dnd');
    expect(state.user!.status, 'dnd');
    state.user = User('me', 'renamed#0001', status: state.user!.status);
    api.statuses.last.completeError(ApiException.unreachable());
    await expectLater(saving, throwsA(isA<ApiException>()));
    expect(state.user!.status, 'online');
    expect(state.user!.username, 'renamed#0001');

    saving = state.setStatus('dnd');
    final later = state.setStatus('idle');
    api.statuses.last.complete();
    await later;
    api.statuses[1].completeError(ApiException.unreachable());
    await expectLater(saving, throwsA(isA<ApiException>()));
    expect(state.user!.status, 'idle');

    saving = state.setStatus('dnd');
    await state.signOut();
    api.token = 'second';
    state.user = User('other', 'other#0001');
    api.statuses.last.completeError(ApiException(0, 'Your sign-in has changed. Please try again.'));
    await expectLater(saving, throwsA(isA<ApiException>()));
    expect(state.user!.id, 'other');
    await state.signOut();
  });

  testWidgets('a status chosen while a new name is being saved stays', (tester) async {
    final (state, api) = await _open(tester);
    state.user = User('me', 'me#0001', status: 'online');
    final naming = state.setDisplayName('Ana');
    final choosing = state.setStatus('dnd');
    api.statuses.last.complete();
    await choosing;
    api.names.last.complete(User('me', 'me#0001', displayName: 'Ana'));
    await naming;
    expect(state.user!.name, 'Ana');
    expect(state.user!.status, 'dnd');

    // Signed in as someone else by the time it's saved: theirs stays.
    final late = state.setDisplayName('Bea');
    await state.signOut();
    api.token = 'second';
    state.user = User('other', 'other#0001');
    api.names.last.complete(User('me', 'me#0001', displayName: 'Bea'));
    await late;
    expect(state.user!.id, 'other');
    await state.signOut();
  });

  testWidgets('a channel moved while an earlier move is still being saved keeps its new place', (tester) async {
    final (state, api) = await _open(tester);
    Group ordered(List<String> ids) => Group(id: 'team', name: 'Team', isOwner: true, inviteCode: '', rooms: [],
      members: [], channels: [for (final id in ids) TextChannel(id, id)]);
    api.pending.complete(ordered(['a', 'b', 'c']));
    await state.refreshGroups();
    state.group = ordered(['a', 'b', 'c']);
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1400, 900);
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(
          theme: buildTheme(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLanguage.names.keys,
          home: const HomeScreen(),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    void move(int from, int to) =>
        tester.widget<ReorderableListView>(find.byType(ReorderableListView)).onReorderItem!(from, to);
    move(0, 2);
    await tester.pump();
    move(0, 1);
    await tester.pump();
    api.layouts[0].$2.complete(ordered(['b', 'c', 'a']));
    await tester.pump();
    await tester.pump();
    move(2, 0); // with the second move still on its way
    expect([for (final (order, _) in api.layouts) order], [
      ['b', 'c', 'a'],
      ['c', 'b', 'a'],
      ['a', 'c', 'b'],
    ]);
    api.layouts[1].$2.complete(ordered(['c', 'b', 'a']));
    api.layouts[2].$2.complete(ordered(['a', 'c', 'b']));
    await tester.pump();
    await tester.pump();
    expect([for (final c in state.group!.channels) c.id], ['a', 'c', 'b']);
    await tester.pumpWidget(const SizedBox.shrink());
    await state.signOut();
  });

  testWidgets('leaving a server leaves alone what was opened in the meantime', (tester) async {
    final (state, api) = await _open(tester);
    api.leaving.complete();
    api.pending.complete(_group('Team'));
    state.group = _group('Team');
    state.openChannel(TextChannel('general', 'General'));
    final chat = state.chat;
    await state.leaveOrDeleteGroup(Group(id: 'left', name: 'Left', isOwner: false, inviteCode: '', rooms: [], members: []));
    expect(state.group?.id, 'team');
    expect(state.chat, same(chat));
    state.openDmChat(_dm);
    api.removed = true;
    await state.leaveOrDeleteGroup(_group('Team'));
    expect(state.group, isNull);
    expect(state.groups, isEmpty);
    expect(state.chat?.channelId, 'private');
    await state.signOut();
  });

  testWidgets('retry interrupts the delay and an expired session stops all retries', (tester) async {
    final (state, api) = await _open(tester);
    api.failure = 503;
    await state.resumeSession();
    api.failure = 401;
    state.retryConnection();
    state.retryConnection();
    await tester.pump();
    expect(state.signedIn, isFalse);
    expect(state.starting, isFalse);
    expect(state.reconnecting, isFalse);
    expect(state.signInNote, contains('expired'));
    await tester.pump(const Duration(minutes: 1));
    expect(api.attempts, 2);
  });

  testWidgets('signing out during an outage cancels the startup retry', (tester) async {
    final (state, api) = await _open(tester);
    api.failure = 0;
    await state.resumeSession();
    await state.signOut();
    await tester.pump(const Duration(minutes: 1));
    expect(api.attempts, 1);
    expect(state.reconnecting, isFalse);
  });

  testWidgets('a slow server cannot replace a DM opened in the meantime', (tester) async {
    final (state, api) = await _open(tester);
    final opening = state.openGroup('team');
    state.openDmChat(_dm);
    api.pending.complete(_group('Team'));
    await opening;
    await tester.pump();
    expect(state.chat?.channelId, 'private');
    expect(state.prefs.getString('lastView'), 'dm:dm');
    await state.signOut();
  });

  testWidgets('the last DM opened is kept after going to Friends, for a phone swipe to reopen it', (tester) async {
    final (state, _) = await _open(tester);
    expect(state.lastOpenedDmId, isNull);
    state.openDmChat(_dm);
    state.openFriends();
    expect(state.lastOpenedDmId, 'dm');
    await state.signOut();
    expect(state.lastOpenedDmId, isNull);
  });

  testWidgets('opening the first server shares its request with prefetch and live updates', (tester) async {
    final (state, api) = await _open(tester);
    api.pending.complete(_group('Team'));
    await state.refreshGroups(openFirst: true);
    await tester.pump();
    expect(state.group?.name, 'Team');
    expect(api.loads, 1);
    await state.signOut();
  });

  testWidgets('COM opens on Play, whatever channel is first or was open last', (tester) async {
    final (state, api) = await _open(tester);
    state.wideLayout = true;
    await state.prefs.setString('lastChannel.team', 'news');
    api.pending.complete(Group(id: 'team', name: 'COM', isOwner: false, inviteCode: '', rooms: [], members: [], channels: [
      TextChannel('news', 'announcements', kind: 'announcement'),
      TextChannel('play-id', 'play', kind: 'com'),
      TextChannel('ranks', 'rank-leaderboards', kind: 'com-ranks'),
    ]));
    await state.openGroup('team');
    expect(state.chat?.channelId, 'play-id');
    await state.signOut();
  });

  testWidgets('other servers still open on the channel open there last', (tester) async {
    final (state, api) = await _open(tester);
    state.wideLayout = true;
    await state.prefs.setString('lastChannel.team', 'other');
    api.pending.complete(Group(id: 'team', name: 'Team', isOwner: false, inviteCode: '', rooms: [], members: [], channels: [
      TextChannel('main', 'main'),
      TextChannel('other', 'other'),
    ]));
    await state.openGroup('team');
    expect(state.chat?.channelId, 'other');
    await state.signOut();
  });

  testWidgets('a server sent to an old session is not reused by the next one', (tester) async {
    final (state, api) = await _open(tester);
    final old = state.openGroup('team');
    await state.signOut();
    api.pending.complete(_group('Old server'));
    await old;
    api.token = 'second';
    state.user = User('second', 'new#0001');
    await state.groupFor('team');
    expect(api.loads, 2);
    await state.signOut();
  });

  testWidgets('an icon arriving after sign out cannot replace the next account’s icon', (tester) async {
    final (state, api) = await _open(tester);
    addTearDown(iconPictures.clear);
    final delayed = Completer<Uint8List?>();
    final old = iconPictures.load('emoji:shared', () => delayed.future);
    await iconPictures.load('emoji:first', () async => Uint8List(123));
    expect(iconPictures.keptBytes, 123);
    await state.signOut();
    expect(iconPictures.keptBytes, 0);

    api.token = 'second';
    state.user = User('second', 'new#0001');
    final fresh = Uint8List(45);
    final current = iconPictures.load('emoji:shared', () async => fresh);
    delayed.complete(Uint8List(67));
    await old;
    expect(await current, same(fresh));
    expect(await iconPictures.load('emoji:shared', () async => null), same(fresh));
    expect(iconPictures.keptBytes, fresh.length);
    await state.signOut();
  });

  testWidgets('sign out clears requests, emoji and late responses from the previous account', (tester) async {
    final (state, api) = await _open(tester);
    state.dmRequests = [_dm];
    state.myEmojis = _emojis();
    Pictures.instance.put('file', Uint8List(123));
    LinkCards.instance.rememberSize('link', (1, 2));
    final old = Future.wait([state.loadMyEmojis(), state.loadRecentEmojis()]);
    await state.signOut();
    expect(state.dmRequests, isEmpty);
    expect(Pictures.instance.keptBytes, 0);
    expect(LinkCards.instance.sizeOf('link'), isNull);
    expect(state.myEmojis.all, isEmpty);
    api.token = 'second';
    state.user = User('second', 'new#0001');
    api.custom.complete(_emojis());
    api.recent.complete(['old']);
    await old;
    expect(state.myEmojis.all, isEmpty);
    expect(state.recentEmojis, isNot(contains('old')));
    await state.signOut();
  });
}
