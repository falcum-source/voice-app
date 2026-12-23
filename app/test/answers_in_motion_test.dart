// What the server answers while a page, a sheet or a dialog moves: where there's something to see already it shows once
// everything stands still, and it's never lost, older than what you did meanwhile, or shown to someone else.
import 'dart:async' show unawaited;

import 'package:destinova/api.dart' show Group;
import 'package:destinova/calm.dart';
import 'package:destinova/chat.dart' show ChatCache;
import 'package:destinova/ui/chat_view.dart' show ChatScreen, ChatView;
import 'package:destinova/ui/home_screen.dart';
import 'package:destinova/ui/theme.dart' show Appearance;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'home_server.dart';

const _phone = Size(400, 800);

void main() {
  const phones = TargetPlatformVariant({TargetPlatform.iOS, TargetPlatform.android});
  const all = TargetPlatformVariant({TargetPlatform.iOS, TargetPlatform.android, TargetPlatform.windows});

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    ChatCache.clear();
    ChatCache.prefs = await SharedPreferences.getInstance();
  });
  tearDown(() {
    ChatCache.clear();
    ChatCache.prefs = null;
  });

  BuildContext home(WidgetTester tester) => tester.element(find.byType(HomeScreen, skipOffstage: false));
  NavigatorState navigator(WidgetTester tester) => Navigator.of(home(tester));
  Finder inChat(String text) =>
      find.descendant(of: find.byType(ChatView), matching: find.textContaining(text, findRichText: true));

  /// A server whose answers about [paths] are 40 ms on their way.
  HomeServer slow(List<String> paths, {int channels = 6}) {
    final server = HomeServer(channels: channels);
    for (final path in paths) {
      server.back[path] = const Duration(milliseconds: 40);
    }
    return server;
  }

  /// Frames of a [hz] Hz screen until nothing moves any more; [each] after every one of them.
  Future<int> untilStill(WidgetTester tester, {int hz = 120, void Function()? each}) async {
    var n = 0;
    do {
      await tester.pump(Duration(microseconds: 1000000 ~/ hz));
      n++;
      if (Calm.moving) each?.call();
    } while (Calm.moving && n < hz);
    expect(Calm.moving, isFalse);
    return n;
  }

  /// Something small that moves over the page for a moment.
  void openDialog(WidgetTester tester) => unawaited(
    showDialog<void>(context: home(tester), builder: (_) => const SizedBox.square(dimension: 40)),
  );

  for (final (look, hz) in [('solid', 60), ('solid', 120), ('glass', 120)]) {
    testWidgets('a chat opened again shows what is new in it as soon as it is in its place ($look, $hz Hz)', (
      tester,
    ) async {
      if (look == 'glass') {
        Appearance.instance.frosted = true;
        addTearDown(() => Appearance.instance.frosted = false);
      }
      final server = slow(['/api/channels/c1/messages', '/api/channels/c2/messages']);
      await withHome(tester, server, size: _phone, (state) async {
        final nav = navigator(tester);
        openChannel(home(tester), state, state.group!.channels[1]);
        // The first time there's nothing to see yet: that doesn't wait.
        var there = false;
        await untilStill(tester, hz: hz, each: () => there = there || inChat('the last words here').evaluate().isNotEmpty);
        expect(there, isTrue, reason: 'nothing to see before it');
        await frames(tester);
        nav.pop();
        await frames(tester);

        server
          ..messages += 2
          ..newest = 'said since';
        openChannel(home(tester), state, state.group!.channels[1]);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 1));
        expect(inChat('message 18'), findsOneWidget, reason: 'kept');
        final rows = await built({'_MessageRow'}, () async {
          expect(await untilStill(tester, hz: hz, each: () => expect(inChat('said since'), findsNothing)), greaterThan(12));
        });
        expect(rows, isEmpty);
        await tester.pump();
        expect(inChat('said since'), findsOneWidget);
        expect(state.chat!.messages, hasLength(22));
        expect(server.asked.where((path) => path == '/api/channels/c1/messages'), hasLength(2));

        // Another one, for the first time.
        nav.pop();
        await frames(tester);
        openChannel(home(tester), state, state.group!.channels[2]);
        there = false;
        await untilStill(tester, hz: hz, each: () => there = there || inChat('said since').evaluate().isNotEmpty);
        expect(there, isTrue);
      });
    }, variant: phones);
  }

  testWidgets('a chat closed before what is new in it showed has it the next time', (tester) async {
    final server = slow(['/api/channels/c1/messages']);
    await withHome(tester, server, size: _phone, (state) async {
      final nav = navigator(tester);
      void open() => openChannel(home(tester), state, state.group!.channels[1]);
      open();
      await frames(tester);
      nav.pop();
      await frames(tester);
      server
        ..messages += 1
        ..newest = 'said since';
      open();
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 8));
      }
      expect(inChat('said since'), findsNothing);
      nav.pop();
      await untilStill(tester);
      await frames(tester);
      expect(find.byType(ChatScreen), findsNothing);
      server.back['/api/channels/c1/messages'] = const Duration(seconds: 3);
      open();
      await untilStill(tester);
      expect(inChat('said since'), findsOneWidget, reason: 'nothing came yet: this is what was kept');
      await tester.pump(const Duration(seconds: 3));
    });
  }, variant: phones);

  testWidgets('what you did in a chat meanwhile is not undone by an answer from before it', (tester) async {
    final server = slow(['/api/channels/c0/messages']);
    server.also['/api/messages/m19/react'] = () {
      server.withIt['m19'] = {
        'reactions': [
          {'emoji': '🌵', 'users': ['person0#1000'], 'mine': true},
        ],
      };
      return <String, Object>{};
    };
    await withHome(tester, server, size: tester.view.physicalSize, (state) async {
      final chat = state.chat ?? (() {
        openChannel(home(tester), state, state.group!.channels.first);
        return state.chat!;
      })();
      await frames(tester);
      expect(chat.messages, hasLength(20));
      server.messages++;
      server.asked.clear();
      openDialog(tester);
      state.live.retry('channel:c0');
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 8));
      }
      expect(Calm.moving, isTrue);
      expect(chat.messages, hasLength(20));
      unawaited(chat.react(chat.messages.last, '🌵'));
      void reacted() => expect(chat.messages.firstWhere((m) => m.id == 'm19').reactions.single.emoji, '🌵');
      await untilStill(tester, each: reacted);
      for (var i = 0; i < 30; i++) {
        reacted();
        await tester.pump(const Duration(milliseconds: 8));
      }
      expect(chat.messages, hasLength(21));
      expect(server.asked.where((path) => path.endsWith('/messages')), hasLength(2));
    });
  }, variant: all);

  testWidgets('the DMs behind it wait too, but not when you asked for them, or there are none yet', (tester) async {
    final server = slow(['/api/dms']);
    final dms = [
      for (var i = 1; i < 5; i++)
        {
          'id': 'chat$i',
          'kind': 'dm',
          'title': 'person$i',
          'ownerId': 'u$i',
          'members': [server.member('u0'), server.member('u$i')],
          'channelId': 'dm$i',
          'unread': 0,
        },
    ];
    server.also['/api/dms'] = () => {'dms': dms, 'dm': dms.last};
    await withHome(tester, server, size: _phone, (state) async {
      state.openHome();
      await frames(tester);
      state.dms = [];
      openDialog(tester);
      await tester.pump();
      unawaited(state.loadDms(poll: true));
      await tester.pump(const Duration(milliseconds: 50));
      expect(Calm.moving, isTrue);
      expect(state.dms, hasLength(4), reason: 'none yet');
      await untilStill(tester);
      navigator(tester).pop();
      await frames(tester);

      List<int> unread() => [for (final dm in state.dms) dm.unread];
      dms.first['unread'] = 3;
      openDialog(tester);
      await tester.pump();
      unawaited(state.loadDms(poll: true));
      final tiles = await built({'DmTile'}, () => untilStill(tester, each: () => expect(unread(), [0, 0, 0, 0])));
      expect(tiles, isEmpty);
      await tester.pump();
      expect(unread(), [3, 0, 0, 0]);
      navigator(tester).pop();
      await frames(tester);

      // Asked for (a DM you begin, a request you accept): at once. The check from before it says nothing after that.
      dms.first['unread'] = 4;
      openDialog(tester);
      await tester.pump();
      unawaited(state.loadDms(poll: true));
      await tester.pump(const Duration(milliseconds: 45));
      dms.first['unread'] = 5;
      unawaited(state.loadDms());
      await tester.pump(const Duration(milliseconds: 45));
      expect(Calm.moving, isTrue);
      expect(unread(), [5, 0, 0, 0]);
      await untilStill(tester, each: () => expect(unread(), [5, 0, 0, 0]));
      await frames(tester);
      expect(unread(), [5, 0, 0, 0]);
      navigator(tester).pop();
      await frames(tester);

      // One begun meanwhile stays, though the check that waits is from before it.
      openDialog(tester);
      await tester.pump();
      unawaited(state.loadDms(poll: true));
      await tester.pump(const Duration(milliseconds: 45));
      server.back.clear();
      dms.add({...dms.last, 'id': 'chat5', 'title': 'person5', 'channelId': 'dm5'});
      unawaited(state.startGroupChat(['u5']));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 8));
      expect(Calm.moving, isTrue);
      bool there() => state.dms.any((dm) => dm.id == 'chat5');
      expect(there(), isTrue);
      await untilStill(tester, each: () => expect(there(), isTrue));
      for (var i = 0; i < 20; i++) {
        expect(there(), isTrue);
        await tester.pump(const Duration(milliseconds: 8));
      }
      expect(state.dms, hasLength(5));
    });
  }, variant: phones);

  testWidgets('a request declined, a story taken down or a notification tapped meanwhile isn’t undone or lost by it', (
    tester,
  ) async {
    final server = slow(['/api/dms']);
    Json dm(int i) => {
      'id': 'chat$i',
      'kind': 'dm',
      'title': 'person$i',
      'ownerId': 'u$i',
      'members': [server.member('u0'), server.member('u$i')],
      'channelId': 'dm$i',
      'unread': 0,
    };
    final dms = [dm(1)], requests = [dm(2)];
    final stories = [
      {'id': 's', 'author': 'u0', 'username': 'person0#1000', 'expires': DateTime.now().millisecondsSinceEpoch + 3600000},
    ];
    server.also['/api/dms'] = () => {'dms': dms, 'requests': requests, 'stories': stories};
    Object done(List<Json> list) {
      list.clear();
      return <String, Object>{};
    }

    server.also['/api/dms/chat2/request'] = () => done(requests);
    server.also['/api/stories/s'] = () => done(stories);
    await withHome(tester, server, size: _phone, (state) async {
      state.openHome();
      await frames(tester);
      expect((state.dmRequests.length, state.stories.length), (1, 1));

      /// [act] while a check from before it waits; the next answer takes its time. [each] frame of that.
      Future<void> meanwhile(void Function() act, void Function() each) async {
        server.back['/api/dms'] = const Duration(milliseconds: 40);
        openDialog(tester);
        await tester.pump();
        unawaited(state.loadDms(poll: true));
        await tester.pump(const Duration(milliseconds: 45));
        expect(Calm.moving, isTrue);
        server.back['/api/dms'] = const Duration(milliseconds: 200);
        act();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 1));
        for (var i = 0; i < 60; i++) {
          each();
          await tester.pump(const Duration(milliseconds: 8));
        }
        navigator(tester).pop();
        await frames(tester);
      }

      await meanwhile(
        () => unawaited(state.answerDmRequest(state.dmRequests.single, accept: false)),
        () => expect(state.dmRequests, isEmpty),
      );
      await meanwhile(
        () => unawaited(state.deleteStory(state.stories.single)),
        () => expect(state.stories, isEmpty),
      );

      // The first message of a new chat, which the check that waits doesn't know of.
      final opened = <String>[];
      state.showFromNotification = opened.add;
      await meanwhile(() {
        dms.add(dm(3));
        state.alerts.onOpen!('dm:chat3');
      }, () {});
      expect(state.dms, hasLength(2));
      expect(opened, ['dm:chat3']);
    });
  }, variant: phones);

  testWidgets('the server behind a dialog changes once the dialog is there, to what it is then', (tester) async {
    final server = slow(['/api/groups/team']);
    await withHome(tester, server, size: _phone, (state) async {
      Finder shown(String name) => find.descendant(of: find.byType(HomeScreen), matching: find.text(name));
      Future<void> close() async {
        navigator(tester).pop();
        await frames(tester);
      }

      openDialog(tester);
      await tester.pump();
      server.change(() => server.channel('c1')['name'] = 'lounge');
      final lists = await built({'RoomsPanel', '_ChannelTree'}, () => untilStill(tester, each: () => expect(shown('lounge'), findsNothing)));
      expect(lists, isEmpty);
      await tester.pump();
      expect(shown('lounge'), findsOneWidget);
      await close();

      // Something you saved comes back meanwhile: that's newer than the answer that waits.
      openDialog(tester);
      await tester.pump();
      server.change(() => server.channel('c1')['name'] = 'older');
      await tester.pump(const Duration(milliseconds: 60));
      expect(Calm.moving, isTrue);
      server.channel('c1')['name'] = 'newer';
      state.setGroup(Group.fromJson(server.group));
      await tester.pump();
      expect(shown('newer'), findsOneWidget);
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(milliseconds: 8));
        expect(shown('newer'), findsOneWidget);
      }
      await close();

      // And what was changed in it here.
      server.channel('c3')['unread'] = 1;
      openDialog(tester);
      await tester.pump();
      server.change();
      await tester.pump(const Duration(milliseconds: 60));
      server.channel('c3')['unread'] = 0;
      server.asked.clear();
      state.group!.changedHere();
      await untilStill(tester);
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(milliseconds: 8));
        expect(state.group!.channels[3].unread, 0);
      }
      expect(server.asked.where((path) => path == '/api/groups/team'), hasLength(1));
    });
  }, variant: phones);

  testWidgets('nothing that waits shows after signing out', (tester) async {
    final server = slow(['/api/channels/c0/messages', '/api/dms', '/api/groups/team']);
    server.also['/api/dms'] = () => {
      'dms': [
        {
          'id': 'chat1',
          'kind': 'dm',
          'title': 'person1',
          'ownerId': 'u1',
          'members': [server.member('u0'), server.member('u1')],
          'channelId': 'dm1',
          'unread': server.messages,
        },
      ],
    };
    server.also['/api/logout'] = () => <String, Object>{};
    await withHome(tester, server, whole: true, (state) async {
      unawaited(state.loadDms());
      await frames(tester);
      expect(state.chat, isNotNull);
      openDialog(tester);
      await tester.pump();
      server.messages++;
      server.change(() => server.channel('c1')['name'] = 'lounge');
      state.live.retry('channel:c0');
      unawaited(state.loadDms(poll: true));
      await tester.pump(const Duration(milliseconds: 60));
      expect(Calm.moving, isTrue);
      expect(state.dms.single.unread, 20);
      expect(state.chat!.messages, hasLength(20));
      expect(state.group!.channels[1].name, 'channel1');
      unawaited(state.signOut());
      await tester.pump();
      expect(state.signedIn, isFalse);
      await frames(tester, 20);
      expect(state.dms, isEmpty);
      expect(state.group, isNull);
      expect(state.chat, isNull);
      expect(ChatCache.read('c0'), isNull);
    });
  }, variant: all);
}
