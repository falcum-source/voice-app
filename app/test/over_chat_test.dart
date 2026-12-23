// Something opens over a chat, or closes again: a page, a dialog, a menu. Its first frame is also the first of its
// motion, so the chat under it isn't built for it, and what changed around the chat meanwhile still shows.
import 'package:destinova/api.dart';
import 'package:destinova/avatars.dart';
import 'package:destinova/picture_cache.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/chat_view.dart' show ChatScreen, ChatView;
import 'package:destinova/ui/dms_view.dart' show openDm;
import 'package:destinova/ui/home_screen.dart' show HomeScreen, openChannel;
import 'package:destinova/ui/swipe_back.dart' show PhonePageRoute, phonePages;
import 'package:destinova/ui/theme.dart' show showAppDialog;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'home_server.dart';

const _phone = Size(400, 800);

/// Most of what a chat is made of.
const _chat = {'ChatView', '_MessageRow', '_Bubble', 'TextField', '_ChannelTitle'};

/// Whose profile pictures were asked for.
class _Pictures extends Api {
  _Pictures() : super('https://home.invalid', token: 'test');
  final asked = <String>[];

  @override
  Future<(Uint8List?, String?, bool)?> avatarStill(String username, {String? version}) async {
    asked.add(username);
    return (null, null, false);
  }
}

void main() {
  // No pictures are kept on this device. (Looked up once for all the tests, so not in the middle of one.)
  setUpAll(() async {
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (_) async => throw PlatformException(code: 'none'),
    );
    expect(await cachedPicture('https://home.invalid', 'none'), isNull);
  });

  final phones = TargetPlatformVariant({TargetPlatform.iOS, TargetPlatform.android});

  NavigatorState navigator(WidgetTester tester) => Navigator.of(tester.element(find.byType(HomeScreen, skipOffstage: false)));

  HomeServer team() => HomeServer()..also['/api/channels/c0/read'] = () => <String, Object>{};

  void noPictures() => Avatars.instance
    ..clear()
    ..api = null;

  /// [test] with a channel's chat open as a phone's page.
  Future<void> withChat(
    WidgetTester tester,
    HomeServer server,
    Future<void> Function(HomeServer server, AppState state) test,
  ) => withHome(tester, server, size: _phone, (state) async {
    noPictures();
    await frames(tester, 20);
    openChannel(navigator(tester).context, state, state.group!.channels.first);
    await frames(tester, 40);
    expect(find.text(server.newest), findsOneWidget);
    await test(server, state);
  });

  void page(WidgetTester tester) => navigator(tester).push(
    PhonePageRoute<void>(builder: (_) => const Scaffold(body: Text('another page'))),
  );
  void settings(WidgetTester tester) => navigator(tester).push(
    MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('another page'))),
  );
  void dialog(WidgetTester tester) => showAppDialog<void>(
    context: tester.element(find.byType(ChatView)),
    builder: (_) => const AlertDialog(title: Text('a question')),
  );
  void sheet(WidgetTester tester) => showModalBottomSheet<void>(
    context: tester.element(find.byType(ChatView)),
    builder: (_) => const SizedBox(height: 200, child: Text('a menu')),
  );

  for (final (what, open) in [('page', page), ('dialog', dialog), ('menu', sheet)]) {
    testWidgets('a $what opening over a chat and closing again leaves the chat as it is', (tester) async {
      await withChat(tester, team(), (server, state) async {
        expect(await built(_chat, () async {
          open(tester);
          await frames(tester, 30);
        }), isEmpty, reason: 'opening');
        expect(await built(_chat, () async {
          navigator(tester).pop();
          await frames(tester, 30);
        }), isEmpty, reason: 'closing');
        expect(find.text(server.newest), findsOneWidget);
      });
    }, variant: phones);
  }

  testWidgets('what changed around a chat under another page is there as soon as that one goes', (tester) async {
    final server = team();
    await withChat(tester, server, (_, state) async {
      Future<void> covered(Future<void> Function() change) async {
        page(tester);
        await frames(tester, 20);
        expect(find.byType(ChatView), findsNothing, reason: 'under the page');
        await change();
        await frames(tester, 20);
        navigator(tester).pop();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 16));
        expect(find.byType(ChatView), findsOneWidget);
      }

      // Someone's name.
      expect(find.text('Someone Else'), findsNothing);
      await covered(() async => server.change(() => server.member('u4')['displayName'] = 'Someone Else'));
      expect(find.text('Someone Else'), findsWidgets);
      await frames(tester, 20);

      // Whether replies ping, in the one being written (Settings → Notifications).
      final message = find.text(server.newest);
      await tester.tap(message);
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tap(message);
      await frames(tester, 10);
      expect(find.text('ON'), findsOneWidget);
      await covered(() async => state.alerts.setReplyPing(false));
      expect(find.text('OFF'), findsOneWidget);
      await frames(tester, 20);

      // The channel's name, and that you can't write in it any more.
      expect(find.byType(TextField), findsOneWidget);
      await covered(() async => server.change(() => server.channel('c0')
        ..['name'] = 'renamed'
        ..['canSend'] = false));
      expect(find.text('renamed'), findsWidgets);
      expect(find.byType(TextField), findsNothing);
    });
  }, variant: phones);

  testWidgets('a chat closed under another page closes its page once you are back on it', (tester) async {
    await withChat(tester, team(), (server, state) async {
      page(tester);
      await frames(tester, 20);
      state.closeChannel();
      await frames(tester, 20);
      expect(find.byType(ChatScreen, skipOffstage: false), findsOneWidget);
      navigator(tester).pop();
      await frames(tester, 40);
      expect(find.byType(ChatScreen, skipOffstage: false), findsNothing);
      expect(phonePages.moving, isFalse);
    });
  }, variant: phones);

  testWidgets('a chat opened again under another page takes its place on its page', (tester) async {
    await withChat(tester, team(), (server, state) async {
      final before = state.chat;
      page(tester);
      await frames(tester, 20);
      state.closeChannel(notify: false);
      state.openChannel(state.group!.channels.first);
      await frames(tester, 20);
      navigator(tester).pop();
      await frames(tester, 40);
      expect(state.chat, isNot(same(before)));
      expect(tester.widget<ChatView>(find.byType(ChatView)).chat, same(state.chat));
      expect(find.text(server.newest), findsOneWidget);
    });
  }, variant: phones);

  testWidgets('back in a chat, the pictures of who wrote in it are looked up again', (tester) async {
    await withChat(tester, team(), (server, state) async {
      page(tester);
      await frames(tester, 20);
      final pictures = _Pictures();
      Avatars.instance.api = pictures;
      await frames(tester, 20);
      navigator(tester).pop();
      for (var i = 0; pictures.asked.length < 4 && i < 1000; i++) {
        await frames(tester, 1);
        await tester.runAsync(() => Future<void>.delayed(Duration.zero)); // (this device is looked at first)
      }
      expect(pictures.asked, unorderedEquals([for (var i = 1; i < 5; i++) 'person$i#100$i']));
    });
  }, variant: phones);

  final windows = TargetPlatformVariant.only(TargetPlatform.windows);
  Finder box() => find.descendant(of: find.byType(ChatView), matching: find.byType(TextField));
  EditableTextState typing(WidgetTester tester) =>
      tester.state(find.descendant(of: box(), matching: find.byType(EditableText)));

  /// [test] with a channel's chat open beside the lists, as on a PC.
  Future<void> beside(WidgetTester tester, Future<void> Function(AppState state) test) =>
      withHome(tester, team(), (state) async {
        noPictures();
        await frames(tester, 40);
        expect(typing(tester).widget.focusNode.hasFocus, isTrue, reason: 'ready to type in');
        await test(state);
      });

  testWidgets('on a PC the chat beside the lists stays as it is too', (tester) async {
    await beside(tester, (state) async {
      // Used once: the message box, and a key while nothing has the keys.
      await tester.tap(box());
      await frames(tester);
      typing(tester).widget.focusNode.unfocus();
      await frames(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      await frames(tester);
      expect(typing(tester).widget.controller.text, 'a');

      for (final open in [dialog, settings, sheet]) {
        final counts = await built({'ChatView', '_MessageRow', '_Bubble', '_ChannelTitle'}, () async {
          open(tester);
          await frames(tester, 30);
          navigator(tester).pop();
          await frames(tester, 30);
        });
        expect(counts, isEmpty);
      }
    });
  }, variant: windows);

  testWidgets('a group chat that gets another name says so in its message box', (tester) async {
    final server = team();
    final crew = {
      'id': 'crew',
      'kind': 'group',
      'title': 'Old crew',
      'ownerId': 'u3',
      'members': [server.member('u0'), server.member('u3'), server.member('u4')],
      'channelId': 'd1',
      'unread': 0,
    };
    server
      ..also['/api/dms'] = (() => {'dms': [crew]})
      ..also['/api/channels/d1/read'] = () => <String, Object>{};
    await withHome(tester, server, (state) async {
      noPictures();
      await state.loadDms();
      openDm(navigator(tester).context, state, state.dms.single);
      await frames(tester, 40);
      state.chat!.kind = 'group'; // (every chat of this server comes as a channel)
      await state.loadDms();
      await frames(tester);
      expect(find.text('Message Old crew'), findsOneWidget);
      dialog(tester);
      await frames(tester);
      crew['title'] = 'New crew';
      await state.loadDms();
      navigator(tester).pop();
      await frames(tester);
      expect(find.text('Message New crew'), findsOneWidget);
    });
  }, variant: windows);

  testWidgets('the empty message box is not laid out all along while something opens and takes the keys', (tester) async {
    await beside(tester, (state) async {
      final counts = await built({'InputDecorator', 'TextField'}, () async {
        dialog(tester);
        await tester.pump();
        await tester.pump();
        expect(typing(tester).widget.focusNode.hasFocus, isFalse);
      });
      expect(counts, isNotEmpty, reason: 'not marked as having them any more');
      expect(await built({'InputDecorator'}, () => frames(tester, 30)), isEmpty);
      navigator(tester).pop();
      await tester.pump();
      await tester.pump();
      expect(typing(tester).widget.focusNode.hasFocus, isTrue);
      expect(await built({'InputDecorator'}, () async {
        for (var i = 0; i < 30; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
      }), isEmpty);
      expect(find.text('Message #channel0'), findsOneWidget);
    });
  }, variant: windows);

  final search = find.byWidgetPredicate((w) => '${w.runtimeType}' == '_Search', skipOffstage: false);

  testWidgets('on a PC keys only go to the chat while nothing is open over it', (tester) async {
    await beside(tester, (state) async {
      Future<void> ctrlF() async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await frames(tester);
      }

      for (final open in [dialog, settings]) {
        open(tester);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.keyX);
        await frames(tester);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyX);
        await ctrlF();
        expect(search, findsNothing);
        if (open == dialog) {
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        } else {
          navigator(tester).pop();
        }
        await tester.pump();
        expect(find.byType(ChatView), findsOneWidget);
        final node = typing(tester).widget.focusNode;
        expect(typing(tester).widget.controller.text, isEmpty);

        // And at once after it closed.
        node.unfocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.keyH);
        await tester.pump();
        expect(node.hasFocus, isTrue);
        expect(typing(tester).widget.controller.text, 'h');
        await frames(tester);
        expect(find.text('a question'), findsNothing);
        typing(tester).widget.controller.clear();
        await frames(tester);
      }
      await ctrlF();
      await frames(tester);
      expect(search, findsOneWidget);
    });
  }, variant: windows);
}
