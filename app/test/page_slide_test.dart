// What a phone builds while a page slides in or away, or follows a finger: next to nothing besides that page, as each
// long frame there is a jump you see. And that the home screen under it is right again the moment it's over.
import 'dart:async' show unawaited;

import 'package:destinova/ui/chat_view.dart' show ChatScreen;
import 'package:destinova/ui/dms_view.dart' show HomeSidebar, openDm;
import 'package:destinova/ui/friends_view.dart' show FriendsScreen;
import 'package:destinova/ui/home_screen.dart';
import 'package:destinova/ui/swipe_back.dart' show PhonePageRoute, SwipeBackRoute, phonePages;
import 'package:destinova/ui/theme.dart' show Appearance, Avatar;
import 'package:destinova/ui/voice_view.dart' show VoiceScreen, VoiceStatusCard, openCurrentCall;
import 'package:destinova/ui/window_active.dart' show windowShown;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'home_server.dart';

const _phone = Size(400, 800);

/// The parts of the home screen that are most of what it builds.
const _home = {'GroupRail', 'RoomsPanel', '_ChannelTree', 'HomeSidebar', 'UserBar'};

void main() {
  final phones = TargetPlatformVariant({TargetPlatform.iOS, TargetPlatform.android});

  BuildContext home(WidgetTester tester) => tester.element(find.byType(HomeScreen, skipOffstage: false));
  Finder inHome(Finder what) => find.descendant(of: find.byType(HomeScreen, skipOffstage: false), matching: what);
  void back(WidgetTester tester) => Navigator.of(home(tester)).pop();

  /// The white dot of a channel with something new.
  Finder dots() => inHome(
    find.byWidgetPredicate(
      (w) => w is Container && w.decoration == const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
      skipOffstage: false,
    ),
  );

  /// A refresh of a 120 Hz screen.
  Future<void> refresh(WidgetTester tester) => tester.pump(const Duration(microseconds: 8334));

  /// Until the page that moves is there, or gone.
  Future<int> slide(WidgetTester tester) async {
    var n = 0;
    do {
      await refresh(tester);
      n++;
    } while (phonePages.moving && n < 200);
    expect(phonePages.moving, isFalse);
    return n;
  }

  HomeServer busy() {
    final server = HomeServer(channels: 8);
    server.also['/api/channels/c0/read'] = () => <String, Object>{};
    server.channel('c2')['unread'] = 3;
    return server;
  }

  testWidgets('opening a chat and going back leaves the home screen as it is until the slide is over', (tester) async {
    final server = busy();
    await withHome(tester, server, size: _phone, (state) async {
      await frames(tester, 40);
      expect(dots(), findsOneWidget);

      final chat = state.group!.channels.firstWhere((c) => c.id == 'c2');
      final open = await built(_home, () async {
        openChannel(home(tester), state, chat);
        expect(await slide(tester), greaterThan(15));
      });
      expect(open, isEmpty, reason: 'while the chat slides in');

      // Under the chat, once nothing moves: read, and what others did meanwhile.
      server.change(() {
        server.channel('c2')['unread'] = 0;
        server.channel('c5')['unread'] = 1;
        server.channel('c6')['unread'] = 1;
      });
      await frames(tester, 100);
      expect(dots(), findsNWidgets(2));

      final away = await built(_home, () async {
        back(tester);
        expect(await slide(tester), greaterThan(15));
      });
      expect(away, isEmpty, reason: 'while it slides away');
      await tester.pump();
      expect(find.byType(ChatScreen), findsNothing);
      expect(dots(), findsNWidgets(2));
    });
  }, variant: phones);

  testWidgets('what happens during a slide shows as soon as it is over', (tester) async {
    final server = busy();
    await withHome(tester, server, size: _phone, (state) async {
      await frames(tester, 40);
      openChannel(home(tester), state, state.group!.channels.first);
      await slide(tester);
      await frames(tester, 100);

      final counts = await built(_home, () async {
        back(tester);
        await refresh(tester);
        server.change(() {
          server.channel('c4')['unread'] = 1;
          server.channel('c5')['name'] = 'lounge';
        });
        for (var i = 0; i < 6; i++) {
          await refresh(tester);
        }
        expect(state.group!.channels.where((c) => c.name == 'lounge'), hasLength(1), reason: 'the app has it');
        await slide(tester);
      });
      expect(counts, isEmpty);
      final after = await built(_home, () => tester.pump());
      expect(after.values, everyElement(1), reason: 'once');
      expect(inHome(find.text('lounge')), findsOneWidget);
      expect(dots(), findsNWidgets(2));
      expect(await built(_home, () => frames(tester)), isEmpty);
    });
  }, variant: phones);

  testWidgets('opened and closed again and again, the home screen ends up right', (tester) async {
    final server = busy();
    await withHome(tester, server, size: _phone, (state) async {
      await frames(tester, 40);
      for (final (i, wait) in const [2, 9, 30, 1, 14, 60].indexed) {
        final counts = await built(_home, () async {
          openChannel(home(tester), state, state.group!.channels[i]);
          for (var n = 0; n < wait; n++) {
            await refresh(tester);
          }
          back(tester);
          await refresh(tester);
          server.change(() => server.channel('c$i')['name'] = 'renamed$i');
          await slide(tester);
        });
        // (standing still in between, once it was all the way in, it may be brought up to date)
        expect(counts.values, everyElement(lessThan(2)), reason: '$wait refreshes');
        await frames(tester, i.isEven ? 0 : 3);
      }
      await frames(tester);
      for (var i = 0; i < 6; i++) {
        expect(inHome(find.text('renamed$i')), findsOneWidget);
      }
      expect(phonePages.moving, isFalse);
      expect(await built(_home, () => frames(tester, 40)), isEmpty);
    });
  }, variant: phones);

  testWidgets('a chat opened again while its page still slides away is only built in its new page', (tester) async {
    await withHome(tester, busy(), size: _phone, (state) async {
      await frames(tester, 40);
      openChannel(home(tester), state, state.group!.channels.first);
      await slide(tester);
      await frames(tester, 20);
      final counts = await built({'ChatView'}, () async {
        back(tester);
        for (var n = 0; n < 5; n++) {
          await refresh(tester);
        }
        openChannel(home(tester), state, state.group!.channels.first);
        await slide(tester);
      });
      expect(counts, {'ChatView': 1});
      expect(find.byType(ChatScreen), findsOneWidget);
      // Left at once for another one: the page on its way out isn't given a chat that's closed.
      back(tester);
      await refresh(tester);
      openChannel(home(tester), state, state.group!.channels.first);
      await refresh(tester);
      back(tester);
      openChannel(home(tester), state, state.group!.channels[1]);
      await slide(tester);
      expect(tester.widget<ChatScreen>(find.byType(ChatScreen)).chat, state.chat);
      expect(state.chat!.channelId, 'c1');
    });
  }, variant: phones);

  testWidgets('a finger that swipes a chat away moves it at once, and one that rests sees what is new', (tester) async {
    final server = busy();
    await withHome(tester, server, size: _phone, (state) async {
      await frames(tester, 40);
      openChannel(home(tester), state, state.group!.channels.first);
      await slide(tester);
      await frames(tester, 100);

      final finger = await tester.startGesture(const Offset(5, 400));
      final counts = await built(_home, () async {
        for (var i = 0; i < 20; i++) {
          await finger.moveBy(const Offset(8, 0));
          await refresh(tester);
        }
        server.change(() => server.channel('c5')['name'] = 'lounge');
        for (var i = 0; i < 10; i++) {
          await finger.moveBy(const Offset(4, 0));
          await refresh(tester);
        }
      });
      expect(counts, isEmpty);
      expect(inHome(find.text('lounge')), findsNothing);
      await frames(tester, 6);
      expect(inHome(find.text('lounge')), findsOneWidget, reason: 'the finger holds it still');

      // Let go too early: the chat goes back over it.
      await finger.moveBy(const Offset(-160, 0));
      await refresh(tester);
      server.change(() => server.channel('c6')['name'] = 'attic');
      expect(await built(_home, () async {
        await finger.up();
        await slide(tester);
      }), isEmpty);
      expect(find.byType(ChatScreen), findsOneWidget);
      await frames(tester, 100);

      back(tester);
      await slide(tester);
      await tester.pump();
      expect(inHome(find.text('attic')), findsOneWidget);
      expect(state.chat, isNull);
    });
  }, variant: phones);

  /// Its only DM, from `u3`, with [unread] new messages.
  Json withDm(HomeServer server, {int unread = 0}) {
    final dm = {
      'id': 'chat3',
      'kind': 'dm',
      'title': 'person3',
      'ownerId': 'u3',
      'members': [server.member('u0'), server.member('u3')],
      'channelId': 'dm3',
      'unread': unread,
    };
    server.also['/api/dms'] = () => {'dms': [dm]};
    server.also['/api/channels/dm3/read'] = () => <String, Object>{};
    return dm;
  }

  testWidgets('a DM with something new is read while it slides in, and the list behind it waits', (tester) async {
    final server = busy()
      ..readSeq = 15
      ..takes['/api/channels/dm3/messages'] = () => const Duration(milliseconds: 60);
    withDm(server, unread: 4);
    await withHome(tester, server, size: _phone, (state) async {
      state.openHome();
      await state.loadDms();
      await frames(tester, 40);
      expect(state.dms.single.unread, 4);
      final counts = await built({..._home, 'DmTile'}, () async {
        openDm(home(tester), state, state.dms.single);
        await slide(tester);
      });
      expect(state.dms.single.unread, 0, reason: 'read before it was there');
      expect(counts, isEmpty);
      await frames(tester, 20);
      expect(await built({..._home, 'DmTile'}, () async {
        back(tester);
        await slide(tester);
      }), isEmpty);
    });
  }, variant: phones);

  testWidgets('going back to another place than the home screen showed shows that place at once', (tester) async {
    final server = busy();
    withDm(server);
    await withHome(tester, server, size: _phone, (state) async {
      await state.loadDms();
      await frames(tester, 40);
      expect(inHome(find.byType(RoomsPanel)), findsOneWidget);

      // A notification for a DM, from the server's channels.
      final counts = await built(_home, () async {
        openDm(home(tester), state, state.dms.single);
        for (var i = 0; i < 10; i++) {
          await refresh(tester);
        }
      });
      expect(state.showFriends, isTrue);
      expect(counts, isEmpty);
      back(tester);
      await tester.pump();
      expect(find.byType(ChatScreen), findsOneWidget, reason: 'still on its way out');
      expect(inHome(find.byType(HomeSidebar)), findsOneWidget);
      expect(await built(_home, () => slide(tester)), isEmpty, reason: 'and only once');
      await frames(tester);

      // And after standing still under it for a moment, it's there before you go back.
      state.openGroup('team');
      await frames(tester);
      expect(inHome(find.byType(RoomsPanel)), findsOneWidget);
      openDm(home(tester), state, state.dms.single);
      await slide(tester);
      await frames(tester, 20);
      expect(await built(_home, () async {
        back(tester);
        await slide(tester);
      }), isEmpty);
      expect(inHome(find.byType(HomeSidebar)), findsOneWidget);
    });
  }, variant: phones);

  testWidgets('under a chat in which something never stops moving, the home screen is still kept up to date', (
    tester,
  ) async {
    final server = busy();
    await withHome(tester, server, size: _phone, (state) async {
      await frames(tester, 40);
      Navigator.of(home(tester)).push(
        SwipeBackRoute<void>(builder: (_) => const Material(child: CircularProgressIndicator())),
      );
      await slide(tester);
      final counts = await built(_home, () async {
        for (var i = 0; i < 12; i++) {
          server.change(() => server.channel('c5')['name'] = 'room$i');
          await frames(tester, 20);
        }
      });
      expect(counts['RoomsPanel'], inInclusiveRange(1, 4), reason: 'in 12 seconds');
      await frames(tester, 160);
      expect(inHome(find.text('room11', skipOffstage: false)), findsOneWidget);
      expect(await built(_home, () => frames(tester, 160)), isEmpty, reason: 'nothing new');
    });
  }, variant: phones);

  testWidgets('a call you leave, or turn your microphone off in, is never shown as it was', (tester) async {
    await withHome(tester, busy(), size: _phone, (state) async {
      await frames(tester, 40);
      final voice = state.voice;
      void call(void Function() change) {
        change();
        voice.notifyListeners();
      }

      call(() => voice
        ..connecting = true
        ..roomId = 'r1'
        ..roomName = 'Room 1'
        ..groupId = 'team');
      await frames(tester);
      openCurrentCall(home(tester), state);
      await slide(tester);
      await frames(tester, 60);
      Finder bar(IconData icon) => find.descendant(
        of: find.byType(UserBar, skipOffstage: false),
        matching: find.byIcon(icon, skipOffstage: false),
      );
      expect(bar(Icons.mic), findsOneWidget);

      // Off, and back at once.
      call(() => voice.micOn = false);
      await refresh(tester);
      back(tester);
      for (var i = 0; i < 10; i++) {
        await refresh(tester);
      }
      expect(phonePages.moving, isTrue);
      expect(bar(Icons.mic_off), findsOneWidget);
      expect(inHome(find.byType(VoiceStatusCard)), findsOneWidget);
      await slide(tester);

      // Hung up: the page of the call goes by itself, and the home screen has no call any more.
      openCurrentCall(home(tester), state);
      await slide(tester);
      await frames(tester, 60);
      call(() => voice
        ..connecting = false
        ..roomId = null
        ..roomName = null
        ..groupId = null);
      await refresh(tester);
      await refresh(tester);
      expect(phonePages.moving, isTrue);
      expect(find.byType(VoiceStatusCard), findsNothing);
      await slide(tester);
      expect(find.byType(VoiceStatusCard), findsNothing);
      expect(find.byType(VoiceScreen), findsNothing);
    });
  }, variant: phones);

  testWidgets('brought up to date under a chat, also after the app was away, but not under other pages', (tester) async {
    final server = busy();
    addTearDown(() => windowShown.value = true);
    await withHome(tester, server, size: _phone, (state) async {
      await frames(tester, 40);
      openChannel(home(tester), state, state.group!.channels.first);
      await slide(tester);
      await frames(tester, 40);
      server.change(() => server.channel('c5')['name'] = 'lounge');
      await frames(tester);
      windowShown.value = false;
      await frames(tester, 100);
      windowShown.value = true;
      await frames(tester, 100);
      expect(inHome(find.text('lounge', skipOffstage: false)), findsOneWidget);
      back(tester);
      await slide(tester);
      await frames(tester);

      // Settings doesn't slide in this way: going back from there builds it afresh anyway.
      final counts = await built(_home, () async {
        unawaited(Navigator.of(home(tester)).push(MaterialPageRoute<void>(builder: (_) => const Scaffold())));
        await frames(tester);
        server.change(() => server.channel('c5')['name'] = 'attic');
        await frames(tester, 160);
      });
      expect(counts, isEmpty);
      back(tester);
      await tester.pump();
      await refresh(tester);
      expect(inHome(find.text('attic')), findsOneWidget);
      await frames(tester);
    });
  }, variant: phones);

  testWidgets('a window made wide or taken away in the middle of a slide shows all of it', (tester) async {
    final server = busy();
    await withHome(tester, server, size: _phone, (state) async {
      await frames(tester, 40);
      openChannel(home(tester), state, state.group!.channels.first);
      await refresh(tester);
      await refresh(tester);
      server.change(() => server.channel('c5')['name'] = 'lounge');
      tester.view.physicalSize = const Size(1200, 800);
      await frames(tester);
      expect(phonePages.moving, isFalse);
      expect(find.byType(ChatScreen), findsNothing);
      expect(inHome(find.text('lounge')), findsOneWidget);
      server.change(() => server.channel('c5')['name'] = 'attic');
      await frames(tester, 3);
      expect(inHome(find.text('attic')), findsOneWidget);

      tester.view.physicalSize = _phone;
      await frames(tester);
      final route = PhonePageRoute<void>(builder: (_) => const Material());
      Navigator.of(home(tester)).push(route);
      await refresh(tester);
      await refresh(tester);
      expect(phonePages.moving, isTrue);
      route.navigator!.removeRoute(route);
      await frames(tester, 2);
      expect(phonePages.moving, isFalse);
      server.change(() => server.channel('c5')['name'] = 'cellar');
      await frames(tester, 3);
      expect(inHome(find.text('cellar')), findsOneWidget);
    });
  }, variant: phones);

  testWidgets('Friends keeps who it shows while it slides in, and has what is new right after', (tester) async {
    final server = busy();
    var asked = 0, status = 'online', wait = const Duration(milliseconds: 70);
    server
      ..also['/api/friends'] = () {
        asked++;
        return {
          'friends': [
            for (var i = 1; i < 9; i++) {'id': 'u$i', 'username': 'person$i#100$i', 'status': i == 4 ? status : 'online'},
          ],
          'incoming': <Object>[],
          'outgoing': <Object>[],
        };
      }
      ..takes['/api/friends'] = () => wait;
    await withHome(tester, server, size: _phone, (state) async {
      Finder person(String name) => find.descendant(
        of: find.byType(FriendsScreen),
        matching: find.byWidgetPredicate((w) => w is Avatar && w.name == name),
      );
      await frames(tester, 40);

      // Nobody known yet: they show as soon as the server says who.
      asked = 0;
      openFriendsScreen(home(tester), state);
      for (var i = 0; i < 12; i++) {
        await refresh(tester);
      }
      expect(phonePages.moving, isTrue);
      expect(person('person4#1004'), findsOneWidget);
      expect(asked, 1);
      await slide(tester);
      back(tester);
      await slide(tester);
      await frames(tester, 4);

      // Someone's status is another one by now.
      status = 'dnd';
      asked = 0;
      final counts = await built({..._home, 'FriendsView', 'Avatar'}, () async {
        openFriendsScreen(home(tester), state);
        await refresh(tester);
        await refresh(tester);
        expect(tester.widget<Avatar>(person('person4#1004')).status, 'online');
        await slide(tester);
      });
      expect(counts['FriendsView'], 1, reason: 'as it opened');
      expect(counts.keys.where(_home.contains), isEmpty);
      expect(asked, 1);
      expect(state.friends.friends[3].status, 'dnd', reason: 'the app has it');
      await tester.pump();
      expect(tester.widget<Avatar>(person('person4#1004')).status, 'dnd');

      // Once it's there, everything shows at once.
      status = 'idle';
      wait = Duration.zero;
      await tester.pump(const Duration(seconds: 16)); // it looks again every 15
      await tester.pump();
      expect(tester.widget<Avatar>(person('person4#1004')).status, 'idle');
    });
  }, variant: phones);

  testWidgets('with the glass look too', (tester) async {
    Appearance.instance.setFrosted(true);
    addTearDown(Appearance.instance.reset);
    final server = busy();
    await withHome(tester, server, size: _phone, (state) async {
      await frames(tester, 40);
      openChannel(home(tester), state, state.group!.channels.first);
      expect(await built(_home, () => slide(tester)), isEmpty);
      await frames(tester, 100);
      expect(await built(_home, () async {
        back(tester);
        await slide(tester);
      }), isEmpty);
    });
  }, variant: phones);
}
