// What the home screen builds again when something happens: only what can show it, and always what does show it.
import 'package:destinova/api.dart' show CustomStatus, User, namesTurn;
import 'package:destinova/l10n/language.dart' show AppLanguage;
import 'package:destinova/state.dart';
import 'package:destinova/ui/chat_view.dart' show ChatView;
import 'package:destinova/ui/dms_view.dart' show HomeSidebar;
import 'package:destinova/ui/home_screen.dart';
import 'package:destinova/ui/theme.dart' show Appearance, Avatar, defaultAccent;
import 'package:destinova/voice.dart' show VoiceController;
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'home_server.dart';

void main() {
  final windows = TargetPlatformVariant.only(TargetPlatform.windows);

  /// The status dot of [username] as the member list shows it.
  String? statusOf(WidgetTester tester, String username) => tester
      .widget<Avatar>(find.descendant(
        of: find.byType(MembersView),
        matching: find.byWidgetPredicate((w) => w is Avatar && w.name == username),
      ))
      .status;

  ScrollPosition scrolled(WidgetTester tester) =>
      tester.state<ScrollableState>(find.descendant(of: find.byType(MembersView), matching: find.byType(Scrollable))).position;

  for (final (name, width, toggle) in [
    ('beside', 1440.0, (AppState state) => state.toggleMembers()),
    ('over', 900.0, (AppState state) async => state.toggleMembersOver()),
  ]) {
    testWidgets('a closed member list $name the chat stands still and is fresh once opened', (tester) async {
      final server = HomeServer(members: 60);
      final role = (server.group['roles'] as List).cast<Json>().first;
      role.addAll({'color2': 0x00ff00, 'animated': true});
      await withHome(tester, server, size: Size(width, 900), prefs: {'showMembers': false}, (state) async {
        await tester.pump(const Duration(seconds: 1));
        expect(find.byType(MembersView), findsNothing, reason: 'not built before it was ever open');
        expect(await framesAsked(tester), lessThan(5), reason: 'only the message box’s blinking caret');
        server.change(() => server.member('u6')['status'] = 'dnd');
        await frames(tester);

        await toggle(state);
        await frames(tester);
        expect(statusOf(tester, 'person6#1006'), 'dnd');
        expect(await framesAsked(tester), greaterThan(10), reason: 'the name slides while the list shows');
        scrolled(tester).jumpTo(300);
        await frames(tester);

        await toggle(state);
        await frames(tester);
        expect(await framesAsked(tester), lessThan(5));
        final row = state.group!.members[30];
        final counts = await built({'MembersView', 'ListTile'}, () async {
          server.change(() => server.member(row.id)['status'] = 'dnd');
          await frames(tester);
        });
        expect(counts, isEmpty);

        await toggle(state);
        await tester.pump();
        expect(statusOf(tester, row.username), 'dnd', reason: 'in the same frame it opens');
        expect(scrolled(tester).pixels, 300);
        await frames(tester);
      });
    }, variant: windows);
  }

  for (final (name, width, toggle) in [
    ('beside', 1440.0, (AppState state) => state.toggleMembers()),
    ('over', 900.0, (AppState state) async => state.toggleMembersOver()),
  ]) {
    testWidgets('opening and closing the member list $name the chat leaves everything else as it is', (tester) async {
      await withHome(tester, HomeServer(members: 60), size: Size(width, 900), (state) async {
        await frames(tester, 20);
        for (var i = 0; i < 4; i++) {
          final open = !(name == 'over' ? state.membersOver : state.showMembers);
          final counts = await built({'GroupRail', '_ChannelTree', 'RoomsPanel', 'MembersView', '_MessageRow'}, () async {
            await toggle(state);
            await frames(tester);
          });
          expect(counts..remove('RoomsPanel'), name == 'over' && i == 0 ? {'MembersView': 1} : isEmpty, reason: 'time $i');
          expect(find.byType(MembersView).hitTestable(), open ? findsOneWidget : findsNothing);
        }
        if (name == 'beside') return;
        await toggle(state);
        await frames(tester);
        expect(find.byType(MembersView).hitTestable(), findsOneWidget);
        // Beside the list, on the chat.
        await tester.tapAt(const Offset(400, 450));
        await frames(tester);
        expect(state.membersOver, isFalse);
        expect(find.byType(MembersView).hitTestable(), findsNothing);
      });
    }, variant: windows);
  }

  testWidgets('the chat makes room for the member list once, and takes it back once that has gone', (tester) async {
    await withHome(tester, HomeServer(), (state) async {
      await frames(tester, 20);
      double chat() => tester.getSize(find.byType(ChatView)).width;
      double list() => tester.getTopLeft(find.byType(MembersView)).dx;
      final narrow = chat(), there = list();

      /// Each frame's width of the chat and place of the list, for [ms].
      Future<List<(double, double)>> steps(int ms) async {
        final seen = <(double, double)>[];
        for (var at = 0; at < ms; at += 8) {
          await tester.pump(Duration(milliseconds: at == 0 ? 0 : 8));
          seen.add((chat(), list()));
        }
        return seen;
      }

      await state.toggleMembers();
      final closing = await steps(240);
      final wide = chat();
      expect(wide, greaterThan(narrow + 200));
      expect({for (final (width, _) in closing) width}, {narrow, wide});
      for (final (i, (width, x)) in closing.indexed) {
        expect(x, i == 0 ? there : greaterThanOrEqualTo(closing[i - 1].$2), reason: 'step $i');
        if (width == wide) expect(x, greaterThanOrEqualTo(1440), reason: 'out of the window');
      }

      await state.toggleMembers();
      final opening = await steps(240);
      expect({for (final (width, _) in opening) width}, {narrow}, reason: 'at once');
      expect(opening.first.$2, 1440);
      expect(opening[1].$2, lessThan(1440), reason: 'it sets off in the next frame');
      expect(opening.last.$2, there);

      // Closed and opened again on its way: it turns around where it is.
      await state.toggleMembers();
      final away = await steps(64);
      await state.toggleMembers();
      final again = await steps(240);
      expect({for (final (width, _) in [...away, ...again]) width}, {narrow});
      expect(again.first.$2, away.last.$2);
      expect(again.last.$2, there);

      // Without animations it's there, or gone, in one frame.
      tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      await frames(tester);
      await state.toggleMembers();
      await tester.pump();
      expect(chat(), wide);
      await state.toggleMembers();
      await tester.pump();
      expect((chat(), list()), (narrow, there));
    });
  }, variant: windows);

  // Everything on the home screen that shows nothing from a call.
  const quiet = {'GroupRail', 'HomeSidebar', 'FriendsView', 'MembersView'};
  // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
  void ofTheApp(AppState state) => state.notifyListeners();
  // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
  void ofTheCall(AppState state) => state.voice.notifyListeners();

  testWidgets('something in a call leaves the servers, the DMs, the friends and the members alone', (tester) async {
    final server = HomeServer();
    await withHome(tester, server, (state) async {
      Future<Map<String, int>> after(void Function(AppState) say) => built(quiet, () async {
        say(state);
        await tester.pump();
      });
      expect(await after(ofTheCall), isEmpty);
      expect(await after(ofTheApp), {'GroupRail': 1, 'MembersView': 1});

      // Home: your DMs and friends.
      state.showFriends = true;
      state.closeChannel();
      await frames(tester);
      expect(await after(ofTheCall), isEmpty);
      expect(await after(ofTheApp), {'GroupRail': 1, 'HomeSidebar': 1, 'FriendsView': 1});
    });
  }, variant: windows);

  testWidgets('the same on a phone, whose servers and DMs are the whole page', (tester) async {
    final server = HomeServer();
    await withHome(tester, server, size: const Size(400, 800), (state) async {
      state.showFriends = true;
      state.closeChannel();
      await frames(tester);
      Future<Map<String, int>> after(void Function(AppState) say) => built(quiet, () async {
        say(state);
        await tester.pump();
      });
      expect(await after(ofTheCall), isEmpty);
      expect(await after(ofTheApp), {'GroupRail': 1, 'HomeSidebar': 1});
    });
  });

  testWidgets('what they show stays right: the call’s server, names, colours, the language', (tester) async {
    addTearDown(() {
      Appearance.instance.setAccent(defaultAccent);
      AppLanguage.instance.value = null;
    });
    await withHome(tester, HomeServer(), whole: true, (state) async {
      final inCall = find.descendant(of: find.byType(GroupRail), matching: find.byIcon(Icons.volume_up));
      expect(inCall, findsNothing);
      state.voice.groupId = 'other';
      ofTheCall(state);
      await tester.pump();
      expect(inCall, findsOneWidget);
      state.voice.groupId = null;
      ofTheCall(state);
      await tester.pump();
      expect(inCall, findsNothing);

      // A name or its font learned elsewhere: said by nobody, so shown with whatever is said next.
      namesTurn++;
      final counts = await built(quiet, () async {
        ofTheCall(state);
        await tester.pump();
      });
      expect(counts, {'GroupRail': 1, 'MembersView': 1});

      final plus = find.descendant(of: find.byType(GroupRail), matching: find.byIcon(Icons.add));
      final owner = find.descendant(of: find.byType(MembersView), matching: find.byIcon(Icons.star_rounded));
      expect([for (final icon in [plus, owner]) tester.widget<Icon>(icon).color], [defaultAccent, defaultAccent]);
      Appearance.instance.setAccent(const Color(0xFFEE3377));
      await tester.pump();
      for (final icon in [plus, owner]) {
        expect(tester.widget<Icon>(icon).color, const Color(0xFFEE3377));
      }

      state.showFriends = true;
      state.closeChannel();
      await frames(tester);
      expect(find.descendant(of: find.byType(HomeSidebar), matching: find.text('Friends')), findsOneWidget);
      AppLanguage.instance.value = const Locale('fr');
      await frames(tester, 3);
      expect(find.descendant(of: find.byType(HomeSidebar), matching: find.text('Amis')), findsOneWidget);
    });
  }, variant: windows);

  /// How often the open chat is built when the server changes like this.
  Future<int> chatBuilds(WidgetTester tester, HomeServer server, void Function() edit) async {
    final counts = await built({'ChatView'}, () async {
      server.change(edit);
      await frames(tester);
    });
    return counts['ChatView'] ?? 0;
  }

  testWidgets('who comes and goes in a server leaves its chat alone, and everything the chat shows reaches it', (
    tester,
  ) async {
    final server = HomeServer();
    await withHome(tester, server, (state) async {
      final chat = find.byType(ChatView);
      Finder inChat(String text) => find.descendant(of: chat, matching: find.textContaining(text, findRichText: true));
      Future<int> after(void Function() edit) => chatBuilds(tester, server, edit);

      for (final (what, edit) in <(String, void Function())>[
        ('someone’s status', () => server.member('u1')['status'] = 'dnd'),
        ('what they play', () => server.member('u1')['activity'] = {'kind': 'playing', 'name': 'Chess', 'since': 1700000000000}),
        ('their own words', () => server.member('u1')['customStatus'] = {'text': 'Back soon'}),
        ('someone in a room', () => server.room('r0')['inVoice'] = [{'id': 'u3', 'username': 'person3#1003'}]),
        ('unread elsewhere', () => server.channel('c3')['unread'] = 4),
      ]) {
        expect(await after(edit), 0, reason: what);
      }
      expect(state.group!.memberById('u1')!.status, 'dnd');
      expect(state.group!.channels[3].unread, isPositive);

      Color? colorOfName() => tester
          .widgetList<RichText>(find.descendant(of: chat, matching: find.byType(RichText)))
          .where((t) => t.text.toPlainText() == 'person1')
          .map((t) => t.text.style?.color)
          .firstOrNull;
      expect(inChat('person1'), findsWidgets);
      expect(await after(() => server.member('u1')['roleIds'] = ['red']), 1, reason: 'a role given');
      expect(colorOfName(), const Color(0xffff0000));
      final red = (server.group['roles'] as List).cast<Json>().first;
      expect(await after(() => red['color'] = 0x00ff00), 1, reason: 'a role’s colour');
      expect(colorOfName(), const Color(0xff00ff00));
      expect(await after(() => server.member('u1')['nickname'] = 'Captain'), 1, reason: 'a nickname');
      expect(inChat('Captain'), findsWidgets);
      expect(await after(() => server.member('u2')['displayName'] = 'Zoë'), 1, reason: 'a display name');
      expect(inChat('Zoë'), findsWidgets);
      expect(
        await after(() => server.group['emojis'] = [{'id': 'e1', 'name': 'wave', 'version': '1'}]),
        1,
        reason: 'an emoji',
      );
      expect(await after(() => server.channel('c0')['slowMode'] = 30), 1, reason: 'slow mode');
      expect(await after(() => server.channel('c0')['linksOnly'] = true), 1, reason: 'links only');
      expect(await after(() => server.channel('c0')['name'] = 'lounge'), 1, reason: 'another name');
      expect(inChat('lounge'), findsWidgets);
      expect(await after(() => server.group['levels'] = true), 1, reason: 'a setting');
      expect(await after(() => server.group['somethingNew'] = 1), 1, reason: 'what this app doesn’t know yet');
      final until = DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch;
      expect(await after(() => server.member('u0')['mutedUntil'] = until), 1, reason: 'your mute');
      expect(inChat('You’re muted here until'), findsWidgets);
      expect(await after(() => server.member('u0')['mutedUntil'] = until + 7200000), 1, reason: 'a longer one');
      expect(await after(() => server.member('u0').remove('mutedUntil')), 1, reason: 'its end');
      expect(inChat('You’re muted here until'), findsNothing);
      // One that runs out by itself is gone with whatever is heard next.
      final soon = DateTime.now().add(const Duration(seconds: 3)).millisecondsSinceEpoch;
      await after(() => server.member('u0')['mutedUntil'] = soon);
      expect(inChat('You’re muted here until'), findsWidgets);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 3100)));
      expect(await after(() => server.member('u1')['status'] = 'idle'), 1, reason: 'a mute that ran out');
      expect(inChat('You’re muted here until'), findsNothing);
      expect(await after(() => server.channel('c0')['canSend'] = false), 1, reason: 'not allowed to write');
      expect(inChat('You can’t send messages in #lounge.'), findsOneWidget);
      expect(await after(() => server.member('u1')['status'] = 'online'), 0, reason: 'and again nothing for a status');
      expect(await after(() {
        server.group['onboarding'] = {'enabled': true};
        server.group['onboardingPending'] = true;
      }), greaterThan(0), reason: 'onboarding');
      expect(inChat('welcome and rules'), findsOneWidget);
    });
  }, variant: windows);

  testWidgets('after someone came or went, the next message builds only itself; what messages show of the server reaches all', (
    tester,
  ) async {
    final phone = defaultTargetPlatform != TargetPlatform.windows;
    final server = HomeServer(messages: 30)
      ..newest = 'see #channel1, @team :wave: and @someone';
    (server.group['members'] as List).add({'id': 'u20', 'username': 'someone#2020', 'status': 'online', 'roleIds': <String>[]});
    await withHome(tester, server, size: phone ? const Size(400, 800) : const Size(1440, 900), (state) async {
      if (phone) {
        openChannel(tester.element(find.byType(HomeScreen)), state, state.group!.channels.first);
        await frames(tester, 40);
      }
      Finder inChat(String text) =>
          find.descendant(of: find.byType(ChatView), matching: find.textContaining(text, findRichText: true));

      /// How many messages are built again for [edit] and one coming in after it.
      Future<int> next(void Function() edit) async {
        final counts = await built({'_MessageRow'}, () async {
          server.change(edit);
          await frames(tester);
          server.messages++;
          state.live.retry('channel:c0');
          await frames(tester);
        });
        expect(state.chat!.messages, hasLength(server.messages));
        return counts['_MessageRow'] ?? 0;
      }

      /// What [text] is drawn with.
      List<Color?> colours(String text) => [
        for (final words in tester.widgetList<RichText>(
          find.descendant(of: find.byType(ChatView), matching: find.byType(RichText)),
        ))
          if (words.text.toPlainText() == text) words.text.style?.color,
      ];

      expect(await next(() {}), inInclusiveRange(1, 2));
      for (final (what, edit) in <(String, void Function())>[
        ('someone’s status', () => server.member('u1')['status'] = 'dnd'),
        ('what they play', () => server.member('u1')['activity'] = {'kind': 'playing', 'name': 'Chess', 'since': 1700000000000}),
        ('someone in a room', () => server.room('r0')['inVoice'] = [{'id': 'u3', 'username': 'person3#1003'}]),
        ('unread elsewhere', () => server.channel('c3')['unread'] = 4),
        ('someone’s status again', () => server.member('u2')['status'] = 'offline'),
      ]) {
        final before = state.group;
        expect(await next(edit), inInclusiveRange(1, 2), reason: what);
        expect(state.group, isNot(same(before)), reason: 'the app has it');
      }

      final all = greaterThan(5);
      final red = (server.group['roles'] as List).cast<Json>().first;
      expect(await next(() => server.member('u1')['roleIds'] = ['red']), all, reason: 'a role given');
      expect(colours('person1'), isNotEmpty);
      expect(colours('person1'), everyElement(const Color(0xffff0000)));
      expect(await next(() => red['color'] = 0x00ff00), all, reason: 'a role’s colour');
      expect(colours('person1'), everyElement(const Color(0xff00ff00)));
      expect(await next(() => red['icon'] = '🌵'), all, reason: 'a role’s icon');
      expect(inChat('🌵'), findsWidgets);
      expect(await next(() => server.member('u1')['nickname'] = 'Captain'), all, reason: 'a nickname');
      expect(inChat('person1'), findsNothing);
      expect(inChat('Captain'), findsWidgets);
      expect(await next(() => server.member('u2')['displayName'] = 'Zoë'), all, reason: 'a display name');
      expect(inChat('person2'), findsNothing);
      expect(inChat('Zoë'), findsWidgets);
      expect(await next(() => server.group['emojis'] = [{'id': 'e1', 'name': 'wave', 'version': '1'}]), all, reason: 'an emoji');
      expect(inChat(':wave:'), findsNothing);
      expect(await next(() => server.channel('c1')['name'] = 'channel'), all, reason: 'a channel’s name');
      expect(await next(() => red['name'] = 'team'), all, reason: 'a role that can be mentioned now');
      expect(
        await next(() => (server.group['members'] as List).cast<Json>().removeWhere((m) => m['id'] == 'u20')),
        all,
        reason: 'someone who left',
      );
      expect(await next(() => server.group['permissions'] = ['manage_messages']), all, reason: 'what you may do');
      expect(await next(() => server.member('u4')['status'] = 'dnd'), inInclusiveRange(1, 2), reason: 'and again nothing for a status');
    });
  }, variant: const TargetPlatformVariant({TargetPlatform.windows, TargetPlatform.iOS, TargetPlatform.android}));

  testWidgets('tapping a name in a message shows them as they are now, however long ago it was drawn', (tester) async {
    final server = HomeServer()..newest = 'hello @person1 there';
    await withHome(tester, server, (state) async {
      expect(await chatBuilds(tester, server, () => server.member('u1')['status'] = 'dnd'), 0);
      await tester.tapOnText(find.textRange.ofSubstring('@person1'));
      await frames(tester);
      final card = find.byWidgetPredicate((w) => w is Avatar && w.name == 'person1#1001' && w.size > 60);
      expect(tester.widget<Avatar>(card).status, 'dnd');
    });
  }, variant: windows);

  testWidgets('a channel that isn’t just messages still hears of every change to the server', (tester) async {
    final server = HomeServer(channels: 8);
    const kinds = ['tickets', 'guess', 'com-report', 'com-chat-game', 'com-ranks', 'something-new'];
    for (final (i, kind) in kinds.indexed) {
      server.channel('c${i + 1}')['kind'] = kind;
    }
    await withHome(tester, server, (state) async {
      for (final (i, kind) in kinds.indexed) {
        state.openChannel(state.group!.channels.firstWhere((c) => c.id == 'c${i + 1}'));
        await frames(tester);
        for (final status in ['dnd', 'online']) {
          expect(
            await chatBuilds(tester, server, () => server.member('u1')['status'] = status),
            greaterThanOrEqualTo(1),
            reason: kind,
          );
        }
      }
    });
  }, variant: windows);

  testWidgets('who comes and goes in the open server leaves the server list alone, until it counts there', (
    tester,
  ) async {
    final server = HomeServer();
    await withHome(tester, server, (state) async {
      Future<bool> railAfter(void Function() edit) async {
        final counts = await built({'GroupRail'}, () async {
          server.change(edit);
          await frames(tester);
        });
        return counts['GroupRail'] != null;
      }

      Finder inRail(String text) => find.descendant(of: find.byType(GroupRail), matching: find.text(text));
      expect(await railAfter(() => server.member('u1')['status'] = 'dnd'), isFalse);
      expect(await railAfter(() => server.member('u1')['nickname'] = 'Captain'), isFalse);
      expect(await railAfter(() => server.channel('c0')['mentions'] = 5), isFalse, reason: 'the channel you’re reading');
      expect(await railAfter(() => server.channel('c2')['mentions'] = 3), isTrue);
      expect(inRail('3'), findsOneWidget);
      expect(await railAfter(() => server.channel('c2')['mentions'] = 0), isTrue);
      expect(inRail('3'), findsNothing);
      expect(await railAfter(() => server.group['name'] = 'Crew'), isTrue);
      expect(state.groups.first.name, 'Crew');
      // The channel you're reading is gone: it closes.
      expect(
        await railAfter(() => (server.group['channels'] as List).cast<Json>().removeWhere((c) => c['id'] == 'c0')),
        isTrue,
      );
      expect(state.chat, isNull);
    });
  }, variant: windows);

  testWidgets('dragging the channels wider moves everything and builds none of the lists', (tester) async {
    await withHome(tester, HomeServer(), (state) async {
      final counts = await built(quiet, () async {
        for (final width in [280.0, 300.0, 320.0]) {
          state.setChannelsWidth(width);
          await tester.pump();
        }
      });
      expect(counts, isEmpty);
      expect(tester.getSize(find.byType(RoomsPanel)).width, 320);
    });
  }, variant: windows);

  testWidgets('one member’s status builds their row in the member list, and everything a row shows reaches it', (
    tester,
  ) async {
    final server = HomeServer(members: 14);
    server.group['isOwner'] = true;
    server.group['ownerId'] = 'u0';
    await withHome(tester, server, (state) async {
      final list = find.byType(MembersView);
      Finder inList(String text) => find.descendant(of: list, matching: find.textContaining(text, findRichText: true));
      Future<int> rows([void Function()? edit]) async {
        final counts = await built({'ListTile'}, () async {
          edit == null ? ofTheApp(state) : server.change(edit);
          await frames(tester, 3);
        });
        return counts['ListTile'] ?? 0;
      }

      expect(find.descendant(of: list, matching: find.byType(ListTile)), findsNWidgets(14));
      expect(await rows(), 0, reason: 'something the app says that no row shows');
      expect(await rows(() => server.member('u3')['status'] = 'dnd'), 1);
      expect(statusOf(tester, 'person3#1003'), 'dnd');
      for (final (field, value, shown) in <(String, Object, String)>[
        ('customStatus', {'text': 'Back soon'}, 'Back soon'),
        ('activity', {'kind': 'playing', 'name': 'Chess', 'since': 1700000000000}, 'Playing Chess'),
        ('activity', {'kind': 'playing', 'name': 'Go', 'since': 1700000000000}, 'Playing Go'),
        ('live', [{'on': 'twitch', 'url': 'https://www.twitch.tv/a', 'channel': 'a'}], 'Live on Twitch'),
        ('streaming', {'since': 1700000000000}, 'Streaming Go'),
      ]) {
        expect(await rows(() => server.member('u3')[field] = value), 1, reason: shown);
        expect(inList(shown), findsOneWidget);
      }
      expect(
        await rows(() => server.member('u5')['listening'] = {'on': 'spotify', 'kind': 'track', 'title': 'Song', 'artist': 'Band'}),
        1,
      );
      expect(inList('Song'), findsOneWidget);
      expect(await rows(() => server.member('u5').remove('listening')), 1);
      expect(inList('Song'), findsNothing);
      expect(await rows(() => server.channel('c3')['unread'] = 2), 0, reason: 'not in the list at all');

      // Offline is another part of the list: they move there, and the count above it says so.
      expect(inList('Offline'), findsNothing);
      await rows(() => server.member('u3')['status'] = 'offline');
      expect(inList('Offline — 1'), findsOneWidget);
      expect(inList('14 members · 13 online'), findsOneWidget);
      expect(tester.getTopLeft(inList('person3')).dy, greaterThan(tester.getTopLeft(inList('Offline — 1')).dy));
      await rows(() => server.member('u3')['status'] = 'online');
      expect(inList('Offline'), findsNothing);

      Color? colorOf(String name) => tester
          .widgetList<RichText>(find.descendant(of: list, matching: find.byType(RichText)))
          .where((t) => t.text.toPlainText().startsWith(name))
          .map((t) => t.text.style?.color)
          .firstOrNull;
      expect(colorOf('person6'), const Color(0xffff0000));
      (server.group['roles'] as List).cast<Json>().first['color'] = 0x00ff00;
      await rows(() {});
      expect(colorOf('person6'), const Color(0xff00ff00));
      await rows(() => server.member('u7')['nickname'] = 'Captain');
      expect(inList('Captain'), findsOneWidget);
      await rows(() => server.member('u8')['displayName'] = 'Zoë');
      expect(inList('Zoë'), findsOneWidget);
      state.blocked = [User('u9', 'person9#1009')];
      await rows();
      expect(inList('Blocked'), findsOneWidget);
      state.blocked = [];
      await rows();
      expect(inList('Blocked'), findsNothing);
      state.user = state.user!.withCustomStatus(const CustomStatus(text: 'My own words'));
      await rows();
      expect(inList('My own words'), findsOneWidget);
      server.group['ownerId'] = 'u2';
      await rows(() {});
      final star = find.descendant(of: list, matching: find.byIcon(Icons.star_rounded));
      expect(tester.getCenter(star).dy, closeTo(tester.getCenter(inList('person2')).dy, 5), reason: 'another owner');

      // Words with an end are gone by themselves once it has passed: others', and yours. The next ones wait their turn.
      final now = DateTime.now();
      int at(Duration later) => now.add(later).millisecondsSinceEpoch;
      server.member('u12')['customStatus'] = {'text': 'For an hour', 'until': at(const Duration(hours: 1))};
      state.user = state.user!.withCustomStatus(
        CustomStatus(text: 'For a moment too', until: now.add(const Duration(milliseconds: 1500))),
      );
      await rows(
        () => server.member('u10')['customStatus'] = {'text': 'For a moment', 'until': at(const Duration(milliseconds: 1500))},
      );
      expect(inList('For a moment'), findsNWidgets(2));
      // (Real time: long enough for a busy computer to look before they are. The timer goes by the test's own clock.)
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 1600)));
      expect(inList('For a moment'), findsNWidgets(2));
      final counts = await built({'ListTile', 'HomeScreen'}, () => frames(tester, 32));
      expect(counts, {'ListTile': 2}, reason: 'just theirs, and nothing else had to happen');
      expect(inList('For a moment'), findsNothing);
      expect(inList('For an hour'), findsOneWidget);

      // A row's menu goes by the server as it is now, not as it was when the row was built.
      server.group['ownerId'] = 'u0';
      await rows(() => server.group['roles'] = <Json>[]); // (their part of the menu can't be laid out in a test)
      expect(
        await rows(() => server.room('r1')['inVoice'] = [{'id': 'u4', 'username': 'person4#1004'}]),
        0,
      );
      await tester.tap(inList('person4'), buttons: kSecondaryButton);
      await frames(tester);
      tester.takeException(); // the test's letters are wider than the menu
      expect(find.text('Disconnect from voice'), findsOneWidget);
    });
  }, variant: windows);

  /// Inside the channel list.
  Finder inTree(Finder what) => find.descendant(of: find.byType(RoomsPanel), matching: what);
  Finder said(String text) => inTree(find.textContaining(text, findRichText: true));

  testWidgets('someone’s status leaves the channels and rooms alone, and everything they show reaches them', (
    tester,
  ) async {
    final server = HomeServer();
    await withHome(tester, server, (state) async {
      Future<int> builds(Future<void> Function() act) async {
        final counts = await built({'_ChannelTree'}, () async {
          await act();
          await frames(tester, 3);
        });
        return counts['_ChannelTree'] ?? 0;
      }

      Future<int> after(void Function() edit) => builds(() async => server.change(edit));
      final person = {'id': 'u3', 'username': 'person3#1003'};

      for (final (what, edit) in <(String, void Function())>[
        ('a status', () => server.member('u3')['status'] = 'dnd'),
        ('a game', () => server.member('u3')['activity'] = {'kind': 'playing', 'name': 'Chess', 'since': 1700000000000}),
        ('own words', () => server.member('u3')['customStatus'] = {'text': 'Back soon'}),
      ]) {
        expect(await after(edit), 0, reason: what);
      }

      expect(await after(() => server.room('r0')['inVoice'] = [person]), 1, reason: 'someone in a room');
      expect(said('person3'), findsOneWidget);
      expect(await after(() => server.member('u3')['status'] = 'online'), 0);
      expect(await after(() => server.room('r0')['inVoice'] = [{...person, 'muted': true}]), 1, reason: 'muted');
      expect(inTree(find.byIcon(Icons.mic_off)), findsOneWidget);
      expect(await after(() => server.room('r0')['inVoice'] = [{...person, 'deafened': true}]), 1, reason: 'deafened');
      expect(inTree(find.byIcon(Icons.headset_off)), findsOneWidget);
      expect(await after(() => server.room('r0')['userLimit'] = 5), 1, reason: 'a limit');
      expect(said('1/5'), findsOneWidget);
      expect(await after(() => server.room('r0')['canJoin'] = false), 1, reason: 'not for you');
      expect(inTree(find.byIcon(Icons.lock_outline)), findsOneWidget);
      expect(await after(() => server.room('r0')['name'] = 'Den'), 1, reason: 'another name');
      expect(said('Den'), findsOneWidget);
      expect(await after(() => server.channel('c2')['mentions'] = 7), 1, reason: 'something for you');
      expect(said('7'), findsOneWidget);
      expect(await after(() => server.channel('c1')['name'] = 'lounge'), 1, reason: 'a channel’s name');
      expect(said('lounge'), findsOneWidget);
      expect(
        await after(() => (server.group['categories'] as List).cast<Json>().first['name'] = 'Chatter'),
        1,
        reason: 'a category’s name',
      );
      expect(said('CHATTER'), findsOneWidget);
      expect(await after(() => server.member('u3')['nickname'] = 'Captain'), 1, reason: 'a nickname');
      expect(said('Captain'), findsOneWidget);
      expect(await after(() => server.member('u3')['roleIds'] = ['red']), 1, reason: 'a role');
      expect(
        tester.widget<RichText>(said('Captain')).text.style?.color,
        const Color(0xffff0000),
      );
      expect(inTree(find.byIcon(Icons.more_horiz)), findsNothing);
      expect(await after(() => server.group['permissions'] = ['manage_channels']), 1, reason: 'you may change them');
      expect(inTree(find.byIcon(Icons.more_horiz)), findsWidgets);
      expect(await after(() => server.room('r0')['inVoice'] = <Json>[]), 1, reason: 'they left');
      expect(said('Captain'), findsNothing);

      expect(await builds(() async => ofTheCall(state)), 1, reason: 'the call you’re in shows here');
      expect(await builds(() async => ofTheApp(state)), 1);
      namesTurn++;
      expect(await after(() => server.member('u4')['status'] = 'dnd'), 1, reason: 'a name learned elsewhere');

      // Folding a category away is its own business, and stays so.
      await tester.tap(said('CHATTER'));
      await frames(tester);
      expect(said('Den'), findsNothing);
      expect(await after(() => server.member('u4')['status'] = 'idle'), 0);
      expect(said('Den'), findsNothing);
      await tester.tap(said('CHATTER'));
      await frames(tester);
      expect(said('Den'), findsOneWidget);
    });
  }, variant: windows);

  testWidgets('what the channel list showed ahead of the server gives way to what the server says', (tester) async {
    addTearDown(() {
      AppState.moveShown = const Duration(seconds: 15);
      VoiceController.leftShown = const Duration(seconds: 15);
    });
    final server = HomeServer();
    server.room('r0')['inVoice'] = [{'id': 'u3', 'username': 'person3#1003'}, {'id': 'u0', 'username': 'person0#1000'}];
    server.channel('c3')['unread'] = 4;
    await withHome(tester, server, (state) async {
      double top(String text) => tester.getTopLeft(said(text)).dy;
      Finder dot() => inTree(
        find.byWidgetPredicate(
          (w) => w is Container && w.decoration == const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
        ),
      );

      // Moved to a room they never went to.
      Future<void> elsewhere(String status) async {
        server.change(() => server.member('u5')['status'] = status);
        await frames(tester);
      }

      await elsewhere('dnd');
      expect(top('person3'), lessThan(top('Room 1')));
      state.showMoved('team', User('u3', 'person3#1003'), 'r1');
      await frames(tester, 3);
      expect(top('person3'), greaterThan(top('Room 1')));
      server.change();
      await frames(tester);
      expect(top('person3'), lessThan(top('Room 1')));

      // Read here, but the server still counts it.
      expect(dot(), findsOneWidget);
      await elsewhere('idle');
      state.openChannel(state.group!.channels[3]);
      await frames(tester);
      state.openChannel(state.group!.channels[1]);
      await frames(tester);
      expect(dot(), findsNothing);
      await elsewhere('dnd');
      expect(dot(), findsOneWidget);

      // You left, and the server still has you in the room (another device) once those seconds are over. (Real time:
      // long enough for a busy computer to look before they are. The timers go by the test's own clock.)
      Future<int> onItsOwn() async {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 1600)));
        final counts = await built({'_ChannelTree', 'HomeScreen'}, () => frames(tester, 32));
        expect(counts['HomeScreen'], isNull);
        return counts['_ChannelTree'] ?? 0;
      }

      expect(said('person0'), findsOneWidget);
      VoiceController.leftShown = const Duration(milliseconds: 1500);
      state.voice.roomId = 'r0';
      await state.voice.leave();
      ofTheCall(state);
      await tester.pump();
      expect(said('person0'), findsNothing);
      expect(await onItsOwn(), greaterThan(0));
      expect(said('person0'), findsOneWidget);
      expect(await onItsOwn(), 0, reason: 'once is enough');

      AppState.moveShown = const Duration(milliseconds: 1500);
      state.showMoved('team', User('u3', 'person3#1003'), 'r1');
      await tester.pump();
      expect(state.movedTo('u3'), 'r1');
      expect(await onItsOwn(), greaterThan(0));
      expect(state.movedTo('u3'), isNull);
      expect(await onItsOwn(), 0);
    });
  }, variant: windows);
}
