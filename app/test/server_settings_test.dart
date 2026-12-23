// Server settings: what you change while an earlier change is still being saved isn't lost.
import 'dart:async';
import 'dart:math' as math;

import 'package:destinova/api.dart';
import 'package:destinova/main.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/onboarding.dart';
import 'package:destinova/ui/server_settings.dart';
import 'package:destinova/ui/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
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
}
