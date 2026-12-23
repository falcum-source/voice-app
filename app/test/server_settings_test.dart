// Server settings: what you change while an earlier change is still being saved isn't lost.
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:destinova/api.dart';
import 'package:destinova/main.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/onboarding.dart';
import 'package:destinova/ui/server_settings.dart';
import 'package:destinova/ui/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Saves that wait until the test answers them.
class _Api extends Api {
  _Api() : super('http://test', token: 'test');
  final saves = <Completer<void>>[];
  final orders = <List<String>>[];
  List<Role> roles = [for (final (i, name) in ['A', 'B', 'C', 'D'].indexed) Role(name, 'Role $name', 0x100000 * i)];
  List<String> words = [];
  Onboarding onboarding = const Onboarding();
  Map<String, List<String>> answers = const {};
  List<TextChannel> channels = [];
  List<User> members = [User('me', 'me#0001')];
  List<User> banned = [];
  ServerSettings? settings;

  Group get server => Group(
    id: 'g',
    name: 'Server',
    isOwner: true,
    ownerId: 'me',
    inviteCode: 'test',
    rooms: [],
    channels: channels,
    members: members,
    roles: roles,
    settings: settings ?? ServerSettings(blockedWords: words),
    onboarding: onboarding,
    onboardingAnswers: answers,
  );

  Future<void> _answer() {
    final save = Completer<void>();
    saves.add(save);
    return save.future;
  }

  @override
  Future<Group> orderRoles(String groupId, List<String> roleIds) async {
    orders.add(roleIds);
    await _answer();
    roles = [for (final id in roleIds) roles.firstWhere((r) => r.id == id)];
    return server;
  }

  @override
  Future<List<User>> bans(String groupId) async => banned;

  @override
  Future<List<User>> unban(String groupId, String userId) async => banned = [
    for (final u in banned)
      if (u.id != userId) u,
  ];

  /// The next role to make or change isn't saved.
  bool refusing = false;

  Future<Group> _role(void Function() save) async {
    if (refusing) {
      refusing = false;
      throw ApiException.unreachable();
    }
    save();
    return server;
  }

  @override
  Future<Group> createRole(
    String groupId,
    String name,
    int color, {
    bool auto = false,
    List<String> permissions = const [],
    int? color2,
    bool animated = false,
    bool hidden = false,
    bool plain = false,
    bool mentionable = true,
    bool noLinks = false,
    bool noEmbeds = false,
  }) => _role(() => roles = [...roles, Role('new', name, color, hidden: hidden)]);

  @override
  Future<Group> updateRole(
    String roleId, {
    String? name,
    int? color,
    bool? auto,
    List<String>? permissions,
    required int? color2,
    bool animated = false,
    bool? hidden,
    bool? plain,
    bool? mentionable,
    bool? noLinks,
    bool? noEmbeds,
  }) => _role(() => roles = [for (final r in roles) r.id == roleId ? Role(r.id, name!, color!) : r]);

  final icons = <(String, Uint8List, String)>[]; // what of, its bytes and type
  @override
  Future<Group> setGroupIcon(String groupId, Uint8List bytes, String type) async {
    icons.add((groupId, bytes, type));
    await _answer();
    return server;
  }

  @override
  Future<Group> setRolePicture(String roleId, Uint8List bytes, String type) async {
    icons.add((roleId, bytes, type));
    return server;
  }

  @override
  Future<Group> saveOnboarding(String groupId, Onboarding changed) async {
    await _answer();
    onboarding = changed;
    return server;
  }

  @override
  Future<Group> saveServerSettings(String groupId, Map<String, Object?> changes) async {
    await _answer();
    words = [...changes['blockedWords']! as List<String>];
    return server;
  }
}

Future<_Api> _open(WidgetTester tester, String page, {_Api? server, Size size = const Size(900, 1600), double text = 1}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});
  for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/audioRoutes', 'destinova/desktop']) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      MethodChannel(name),
      (call) async => call.method == 'getSources' ? <String, Object>{'sources': <Object>[]} : null,
    );
  }
  final api = server ?? _Api();
  final state = AppState(await SharedPreferences.getInstance(), api)
    ..user = User('me', 'me#0001')
    ..group = api.server;
  addTearDown(state.dispose);
  await tester.pumpWidget(
    AppScope(
      state: state,
      child: MaterialApp(
        theme: buildTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(text)),
          child: child!,
        ),
        home: const ServerSettingsScreen(),
      ),
    ),
  );
  await tester.pump(const Duration(seconds: 1));
  await tester.ensureVisible(find.text(page));
  await tester.pumpAndSettle();
  await tester.tap(find.text(page));
  await tester.pumpAndSettle();
  return api;
}

/// [n] people, person001 and up.
List<User> _people(int n) => [for (var i = 1; i <= n; i++) User('u$i', 'person${'$i'.padLeft(3, '0')}#0001')];

void main() {
  testWidgets('a role moved while the last move is being saved is the one that moves', (tester) async {
    final api = await _open(tester, 'Roles');
    ReorderableListView list() => tester.widget(find.byType(ReorderableListView));
    double top(String id) => tester.getTopLeft(find.text('Role $id')).dy;
    List<String> order() => ['A', 'B', 'C', 'D']..sort((a, b) => top(a).compareTo(top(b)));

    list().onReorderItem!(0, 1);
    await tester.pumpAndSettle();
    expect(order(), ['B', 'A', 'C', 'D']);
    list().onReorderItem!(0, 3); // B to the end
    await tester.pumpAndSettle();
    expect(order(), ['A', 'C', 'D', 'B']);
    api.saves.removeAt(0).complete();
    await tester.pumpAndSettle();
    expect(order(), ['A', 'C', 'D', 'B']); // (the first answer doesn't undo the second move)
    api.saves.removeAt(0).complete();
    await tester.pumpAndSettle();
    expect(order(), ['A', 'C', 'D', 'B']);
    expect(api.orders, [
      ['B', 'A', 'C', 'D'],
      ['A', 'C', 'D', 'B'],
    ]);

    // Two steps up from the menu, the second before the first is saved.
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.byTooltip('Role options').at(3 - i));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Move up'));
      await tester.pumpAndSettle();
    }
    while (api.saves.isNotEmpty) {
      api.saves.removeAt(0).complete();
      await tester.pumpAndSettle();
    }
    expect(order(), ['A', 'B', 'C', 'D']);
    expect([for (final r in api.roles) r.id], ['A', 'B', 'C', 'D']);
  });

  testWidgets('words typed while the word filter saves are kept', (tester) async {
    final api = await _open(tester, 'Word filter');
    await tester.enterText(find.byType(TextField), 'one');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'one\ntwo');
    api.saves.removeAt(0).complete();
    await tester.pumpAndSettle();
    expect(find.text('one\ntwo'), findsOneWidget);
    await tester.tap(find.text('Save'));
    await tester.pump();
    api.saves.removeAt(0).complete();
    await tester.pumpAndSettle();
    expect(api.words, ['one', 'two']);
    await tester.pump(const Duration(seconds: 8));
  });

  testWidgets('onboarding changed while it saves can be saved again', (tester) async {
    final api = await _open(tester, 'Onboarding');
    final button = find.ancestor(of: find.text('Save'), matching: find.byType(FilledButton));
    bool canSave() => tester.widget<FilledButton>(button).onPressed != null;
    final title = find.byWidgetPredicate((w) => w is TextField && w.decoration?.labelText == 'Title');
    await tester.enterText(title, 'Hello');
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pump();
    await tester.enterText(title, 'Hello there');
    api.saves.removeAt(0).complete();
    await tester.pumpAndSettle();
    expect(api.onboarding.title, 'Hello');
    expect(canSave(), isTrue);
    await tester.tap(button);
    await tester.pump();
    api.saves.removeAt(0).complete();
    await tester.pumpAndSettle();
    expect(api.onboarding.title, 'Hello there');
    expect(canSave(), isFalse);
    await tester.pump(const Duration(seconds: 8));
  });

  testWidgets('an answer that’s gone from the onboarding doesn’t count as answering it', (tester) async {
    final api = await _open(tester, 'Onboarding');
    api
      ..onboarding = const Onboarding(
        enabled: true,
        questions: [
          OnboardingQuestion(
            id: 'q',
            title: 'What do you play?',
            required: true,
            options: [OnboardingOption(id: 'new', label: 'Critical Ops')],
          ),
        ],
      )
      ..answers = {
        'q': ['gone'],
      };
    final context = tester.element(find.text('Save'));
    unawaited(showOnboarding(context, AppScope.of(context), api.server));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Get started'));
    await tester.pumpAndSettle();
    final finish = find.widgetWithText(FilledButton, 'Finish');
    expect(tester.widget<FilledButton>(finish).onPressed, isNull);
    await tester.tap(find.text('Critical Ops'));
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(finish).onPressed, isNotNull);
  });

  for (final page in ['Members', 'Welcome & goodbye', 'Levels', 'Word filter', 'Onboarding']) {
    testWidgets('$page fits a narrow phone with large text and long names', (tester) async {
      const name = 'announcements-and-server-updates'; // (as long as they can be)
      final api = _Api()
        ..roles = [Role('A', name, 0x3FB950)]
        ..members = [
          User('me', 'me#0001', roleIds: ['A'], mutedUntil: DateTime.now().add(const Duration(days: 20))),
        ]
        ..channels = [TextChannel('c', name)]
        ..settings = ServerSettings(
          welcomeChannelId: 'c',
          welcomeText: 'Hi {user}',
          levelsOn: true,
          levelChannelId: 'c',
          filterPunish: const FilterPunishment(mute: true, kickAfter: 2),
        )
        ..onboarding = const Onboarding(enabled: true, questions: [OnboardingQuestion(id: 'q', title: 'What do you play?')]);
      await _open(tester, page, server: api, size: const Size(360, 640), text: 1.5);
      final scroll = tester
          .state<ScrollableState>(find.descendant(of: find.byType(Scaffold).last, matching: find.byType(Scrollable)).first)
          .position;
      while (scroll.extentAfter > 0) {
        scroll.jumpTo(math.min(scroll.pixels + 400, scroll.maxScrollExtent));
        await tester.pump();
      }
      expect(tester.takeException(), isNull);
      if (page == 'Levels') {
        await tester.ensureVisible(find.text('Add a role reward'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Add a role reward'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
    });
  }

  testWidgets('the colour picker fits a phone with the keyboard up', (tester) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(360, 640)
      ..viewInsets = const FakeViewPadding(bottom: 280);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(theme: buildTheme(), home: const Scaffold(body: Text('home'))));
    final picked = pickColor(tester.element(find.text('home')), 0x3FB950);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.enterText(find.byType(TextField), 'FF0000');
    await tester.tap(find.text('Use colour'));
    await tester.pumpAndSettle();
    expect(await picked, 0xFF0000);
  });

  testWidgets('a role that couldn’t be saved is there to try again, as it was entered', (tester) async {
    final api = await _open(tester, 'Roles');
    final name = find.widgetWithText(TextField, 'Role name');
    // A new one.
    await tester.ensureVisible(find.text('Create a role'));
    await tester.tap(find.text('Create a role'));
    await tester.pumpAndSettle();
    await tester.enterText(name, 'Helpers');
    await tester.pump();
    api.refusing = true;
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();
    expect(find.text(ApiException.unreachable().toString()), findsOneWidget);
    expect(tester.widget<TextField>(name).controller!.text, 'Helpers');
    expect(api.roles, hasLength(4));
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();
    expect(name, findsNothing);
    expect(api.roles.last.name, 'Helpers');

    // One that's there.
    await tester.tap(find.text('Role B'));
    await tester.pumpAndSettle();
    await tester.enterText(name, 'Role B2');
    await tester.pump();
    api.refusing = true;
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(name).controller!.text, 'Role B2');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(name, findsNothing);
    expect(api.roles[1].name, 'Role B2');
    await tester.pump(const Duration(seconds: 8));
  });

  group('a server with hundreds of members', () {
    final rows = find.descendant(of: find.byType(Scaffold).last, matching: find.byType(ListTile));
    Finder person(int i) => find.descendant(of: rows, matching: find.text('person${'$i'.padLeft(3, '0')}'));
    ScrollPosition position(WidgetTester tester) => tester
        .state<ScrollableState>(find.descendant(of: find.byType(Scaffold).last, matching: find.byType(Scrollable)).first)
        .position;
    AppState appState(WidgetTester tester) => AppScope.of(tester.element(find.byType(Scaffold).last));

    testWidgets('only makes the rows on screen, down to the last one', (tester) async {
      await _open(tester, 'Members', server: _Api()..members = [User('me', 'me#0001'), ..._people(300)], size: const Size(900, 700));
      expect(find.text('Members — 301 · tap someone to manage them'), findsOneWidget);
      expect(rows.evaluate().length, inInclusiveRange(8, 25));
      expect(person(1), findsOneWidget);
      final seen = <int>{};
      final scroll = position(tester);
      while (true) {
        for (final e in find.descendant(of: rows, matching: find.byType(Text)).hitTestable().evaluate()) {
          if (((e.widget as Text).data ?? '').startsWith('person')) seen.add(int.parse((e.widget as Text).data!.substring(6)));
        }
        if (scroll.extentAfter == 0) break;
        scroll.jumpTo(math.min(scroll.pixels + 400, scroll.maxScrollExtent));
        await tester.pump();
        expect(rows.evaluate().length, lessThan(30));
      }
      expect(seen, [for (var i = 1; i <= 300; i++) i]);
      // The card ends right under its last row, and the page 36 further down as every settings page does.
      expect(tester.getBottomLeft(rows.last).dy, closeTo(700 - 36, .5));
      expect(tester.takeException(), isNull);
    });

    testWidgets('finds someone far down, and typing goes on where the list turns short', (tester) async {
      await _open(tester, 'Members', server: _Api()..members = [User('me', 'me#0001'), ..._people(300)], size: const Size(900, 700));
      await tester.tap(find.byType(TextField));
      await tester.pumpAndSettle();
      final field = tester.state<EditableTextState>(find.byType(EditableText));
      Future<void> type(String text) async {
        tester.testTextInput.enterText(text);
        await tester.pump();
      }

      await type('person2'); // person200 to person299
      expect(find.text('Found 100 of 301'), findsOneWidget);
      expect(person(200), findsOneWidget);
      await type('person29');
      expect(find.text('Found 10 of 301'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(rows, findsNWidgets(10));
      await type('person299');
      expect(find.text('Found 1 of 301'), findsOneWidget);
      await type('nobody');
      expect(find.text('Nobody matches'), findsOneWidget);
      await type('');
      expect(find.text('Members — 301 · tap someone to manage them'), findsOneWidget);
      // The same field all along, still being typed in.
      expect(tester.state<EditableTextState>(find.byType(EditableText)), same(field));
      expect(field.widget.focusNode.hasFocus, isTrue);
    });

    testWidgets('shows what changes in someone’s row, and stays where it was scrolled to', (tester) async {
      final api = await _open(tester, 'Members', server: _Api()..members = [User('me', 'me#0001'), ..._people(300)], size: const Size(900, 700));
      final state = appState(tester);
      final scroll = position(tester)..jumpTo(8000);
      await tester.pump();
      final at = [for (var i = 1; i <= 300; i++) if (person(i).evaluate().isNotEmpty) i];
      final one = at[at.length ~/ 2];
      final top = tester.getTopLeft(person(one)).dy;
      Future<void> change(User Function(User) to) async {
        api.members = [for (final m in api.members) m.id == 'u$one' ? to(m) : m];
        state.setGroup(api.server);
        await tester.pump();
      }

      await change((m) => User(m.id, m.username, roleIds: ['A']));
      expect(find.text('Role A'), findsOneWidget);
      await change((m) => User(m.id, m.username, nickname: 'Renamed', roleIds: ['A']));
      expect(find.text('Renamed'), findsOneWidget);
      await change((m) => User(m.id, m.username, nickname: 'Renamed', mutedUntil: DateTime.now().add(const Duration(days: 1))));
      expect(find.text('Role A'), findsNothing);
      expect(find.descendant(of: rows, matching: find.byIcon(Icons.volume_off_outlined)), findsOneWidget);
      expect(scroll.pixels, 8000);
      expect(tester.getTopLeft(find.text('Renamed')).dy, closeTo(top, 20)); // (a row with a role or mute is taller)
      // Someone else leaves: the page says so, and it's still there.
      api.members = [for (final m in api.members) if (m.id != 'u300') m];
      state.setGroup(api.server);
      await tester.pump();
      scroll.jumpTo(0);
      await tester.pump();
      expect(find.text('Members — 300 · tap someone to manage them'), findsOneWidget);
    });

    testWidgets('a role is picked for someone whose row went out of sight meanwhile', (tester) async {
      await _open(tester, 'Members', server: _Api()..members = [User('me', 'me#0001'), ..._people(300)], size: const Size(900, 1400));
      await tester.tap(person(14));
      await tester.pumpAndSettle();
      // The screen is turned: far fewer rows are on it.
      tester.view.physicalSize = const Size(1400, 400);
      await tester.pumpAndSettle();
      expect(person(14), findsNothing);
      await tester.tap(find.text('Roles…'));
      await tester.pumpAndSettle();
      expect(find.byType(CheckboxListTile), findsNWidgets(4));
    });

    testWidgets('the row the keyboard is on is still the one after scrolling away from it', (tester) async {
      final api = await _open(tester, 'Members', server: _Api()..members = [User('me', 'me#0001'), ..._people(300)], size: const Size(900, 700));
      bool on(int i) => Focus.of(tester.element(person(i))).hasFocus;
      for (var i = 0; i < 40 && !(person(3).evaluate().isNotEmpty && on(3)); i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      expect(on(3), isTrue);
      position(tester).jumpTo(6000);
      await tester.pump();
      expect(person(3).hitTestable(), findsNothing);
      position(tester).jumpTo(0);
      await tester.pump();
      expect(on(3), isTrue);
      // Someone comes in above it: it's still the same person's.
      api.members = [User('new', 'new#0001'), ...api.members];
      appState(tester).setGroup(api.server);
      await tester.pump();
      expect(find.text('Members — 302 · tap someone to manage them'), findsOneWidget);
      expect(on(3), isTrue);
      // And Tab walks on through the list, further than the rows there were.
      for (var i = 4; i <= 40; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
        expect(on(i), isTrue, reason: 'person $i');
        expect(person(i).hitTestable(), findsOneWidget);
      }
    });

    testWidgets('is read out in the order it’s shown', (tester) async {
      final semantics = tester.ensureSemantics();
      await _open(tester, 'Members', server: _Api()..members = [User('me', 'me#0001'), ..._people(300)], size: const Size(900, 700));
      final heading = find.semantics.byLabel('Members — 301 · tap someone to manage them');
      final read = [
        for (final node in tester.semantics.simulatedAccessibilityTraversal(startNode: heading))
          ?RegExp('person([0-9]+)').firstMatch(node.label)?[1],
      ];
      expect(read.take(6), ['001', '002', '003', '004', '005', '006']);
      semantics.dispose();
    });

    testWidgets('and its bans, where someone can be let back in', (tester) async {
      final api = await _open(tester, 'Bans', server: _Api()..banned = _people(200), size: const Size(900, 700));
      expect(find.text('Banned — 200'), findsOneWidget);
      expect(rows.evaluate().length, inInclusiveRange(8, 25));
      final scroll = position(tester);
      while (scroll.extentAfter > 0) {
        scroll.jumpTo(scroll.maxScrollExtent);
        await tester.pump();
      }
      expect(person(200), findsOneWidget);
      await tester.tap(find.text('Unban').last);
      await tester.pumpAndSettle();
      expect(find.text('Unban person200?'), findsOneWidget);
      await tester.tap(find.text('Unban').last);
      await tester.pumpAndSettle();
      expect(api.banned, hasLength(199));
      expect(person(200), findsNothing);
      expect(person(199), findsOneWidget);
    });
  });

  testWidgets('a short list of bans is one whole section', (tester) async {
    await _open(tester, 'Bans', server: _Api()..banned = _people(3));
    expect(find.text('Unban'), findsNWidgets(3));
    await tester.tap(find.text('Unban').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Unban').last);
    await tester.pumpAndSettle();
    expect(find.text('Banned — 2'), findsOneWidget);
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.text('Unban').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Unban').last);
      await tester.pumpAndSettle();
    }
    expect(find.text('Nobody is banned'), findsOneWidget);
  });

  group('a wide GIF picked as an icon', () {
    final folder = Directory.systemTemp.createTempSync('icon_test');
    final wide = File('${folder.path}/wide.gif');
    setUpAll(() {
      final random = math.Random(3);
      final gif = img.Image(width: 200, height: 100);
      for (var f = 0; f < 3; f++) {
        final frame = f == 0 ? gif : gif.addFrame(img.Image(width: 200, height: 100));
        for (final p in frame..frameDuration = 80) {
          p.setRgb(random.nextInt(256), random.nextInt(256), random.nextInt(256));
        }
      }
      wide.writeAsBytesSync(img.encodeGif(gif, samplingFactor: 100));
    });
    tearDownAll(() => folder.deleteSync(recursive: true));
    void pickWide(WidgetTester tester) => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/image_picker'),
      (call) async => wide.path,
    );
    Future<void> until(WidgetTester tester, bool Function() done) async {
      final last = DateTime.now().add(const Duration(minutes: 1));
      while (!done()) {
        if (DateTime.now().isAfter(last)) fail('not in time');
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump(const Duration(milliseconds: 10));
      }
    }

    // What it goes up as: its middle, no bigger than [size], still moving.
    void expectSquare((String, Uint8List, String) icon, String of, int size) {
      final gif = img.decodeGif(icon.$2)!;
      expect((icon.$1, icon.$3, gif.width, gif.height, gif.numFrames), (of, 'image/gif', size, size, 3));
      expect(icon.$2.length, lessThan(wide.lengthSync()));
    }

    testWidgets('goes up as its middle for a server, and says it’s busy meanwhile', (tester) async {
      pickWide(tester);
      final api = await _open(tester, 'Overview');
      final row = find.widgetWithText(ListTile, 'Server icon');
      Finder busy() => find.descendant(of: row, matching: find.byType(CircularProgressIndicator));
      expect(busy(), findsNothing);
      await tester.tap(row);
      await until(tester, () => busy().evaluate().isNotEmpty);
      expect(api.icons, isEmpty);
      expect(tester.widget<ListTile>(row).onTap, isNull);
      await until(tester, () => api.icons.isNotEmpty);
      expectSquare(api.icons.single, 'g', 100);
      expect(busy(), findsOneWidget);
      api.saves.single.complete();
      await until(tester, () => busy().evaluate().isEmpty);
    });

    testWidgets('goes with a role, which can’t be saved without it while it’s being made ready', (tester) async {
      pickWide(tester);
      final api = await _open(tester, 'Roles');
      await tester.tap(find.text('Role A'));
      await tester.pumpAndSettle();
      final save = find.widgetWithText(FilledButton, 'Save').first, picture = find.widgetWithText(OutlinedButton, 'Picture');
      await tester.ensureVisible(picture);
      await tester.pumpAndSettle();
      await tester.tap(picture);
      await until(tester, () => tester.widget<FilledButton>(save).onPressed == null);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(tester.widget<OutlinedButton>(picture).onPressed, isNull);
      await until(tester, () => tester.widget<FilledButton>(save).onPressed != null);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await tester.tap(save);
      await until(tester, () => api.icons.isNotEmpty);
      expectSquare(api.icons.single, 'A', 100);
      await tester.pumpAndSettle();
    });
  });
}
