import 'dart:async';
import 'dart:math' as math;

import 'package:destinova/alerts.dart';
import 'package:destinova/api.dart';
import 'package:destinova/avatars.dart';
import 'package:destinova/l10n/language.dart';
import 'package:destinova/main.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/card_styles.dart';
import 'package:destinova/ui/font_choices.dart';
import 'package:destinova/ui/notification_settings.dart';
import 'package:destinova/ui/performance_view.dart';
import 'package:destinova/ui/settings_screen.dart';
import 'package:destinova/ui/theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Api extends Api {
  _Api() : super('https://example.test', token: 'test');

  bool enabled = false;
  final attempts = <String>[];
  String? password;
  String? bannerVersion;
  int loads = 0;

  @override
  Future<bool> twoFactorEnabled() async {
    loads++;
    return enabled;
  }

  @override
  Future<({String secret, String recovery})> startTwoFactor(String password) async {
    this.password = password;
    return (secret: 'JBSWY3DPEHPK3PXP', recovery: 'test-recovery');
  }

  @override
  Future<void> confirmTwoFactor(String factor) async {
    attempts.add(factor);
    if (factor != '023456') throw ApiException(400, 'Check the authenticator code and try again.');
    enabled = true;
  }

  @override
  Future<void> disableTwoFactor(String password, String factor) async {
    if (this.password != password || factor != '654321') throw ApiException(400, 'Try again.');
    enabled = false;
  }

  @override
  Future<String> dmMode() async => 'requests';

  @override
  Future<(List<MyReport>, List<RemovedPicture>)> myReportsAndRemoved() async => (<MyReport>[], <RemovedPicture>[]);

  @override
  Future<MyEmojis> myEmojis() async => const MyEmojis();

  @override
  Future<(ProfileLook, Map<String, dynamic>)> myProfileAndSettings() async =>
      (ProfileLook(bio: 'This is my profile.', banner: bannerVersion), <String, dynamic>{});

  @override
  Future<({List<String> available, List<String> shown})> myBadges() async =>
      (available: ['supporter', 'tester'], shown: ['supporter']);

  @override
  Future<(List<ProfileSave>, int, int?)> profileSaves() async => (<ProfileSave>[], 5, null);

  @override
  Future<MyChannels> myChannels() async => const MyChannels(twitch: 'stream', youtube: 'longchannelname');
}

/// Saves that wait until the test answers them.
class _SlowApi extends _Api {
  final saves = <Completer<void>>[];
  var saved = const ProfileLook(bio: 'This is my profile.');
  var badges = (available: ['supporter', 'tester'], shown: ['supporter', 'tester']);

  Future<void> _answer() {
    final save = Completer<void>();
    saves.add(save);
    return save.future;
  }

  @override
  Future<(ProfileLook, Map<String, dynamic>)> myProfileAndSettings() async => (saved, <String, dynamic>{});

  @override
  Future<ProfileLook> setProfile({required String bio, int? bannerColor}) async {
    await _answer();
    return saved = saved.withBioAndColor(bio.trim(), bannerColor);
  }

  @override
  Future<User> setDisplayName(String displayName) async {
    await _answer();
    return User('me', 'longusername#0001', displayName: displayName.trim());
  }

  @override
  Future<User> setName(String name, {String? tag}) async {
    await _answer();
    return User('me', '${name.trim()}#${tag ?? '0001'}');
  }

  @override
  Future<ProfileLook> setCardStyle(String? style, {bool? keepBannerEffect}) async {
    await _answer();
    return saved = ProfileLook(bio: saved.bio, cardStyle: style, keepBannerEffect: keepBannerEffect ?? false);
  }

  @override
  Future<({List<String> available, List<String> shown})> myBadges() async => badges;

  @override
  Future<({List<String> available, List<String> shown})> setBadges(List<String> shown) async {
    await _answer();
    return badges = (available: badges.available, shown: shown);
  }
}

/// The linked channels fail to load the first time.
class _ChannelsApi extends _Api {
  var channels = const MyChannels(youtube: '@mine');
  bool offline = true;

  @override
  Future<MyChannels> myChannels() async => offline ? throw ApiException(0, 'offline') : channels;

  @override
  Future<MyChannels> setMyChannels({String? twitch, String? youtube, bool? show}) async =>
      channels = MyChannels(twitch: twitch, youtube: youtube, show: show ?? channels.show);
}

/// The address to link Spotify at comes when the test says.
class _SpotifyApi extends _Api {
  final link = Completer<String>();
  int looks = 0;

  @override
  Future<MySpotify> mySpotify() async {
    looks++;
    return const MySpotify(ready: true);
  }

  @override
  Future<String> spotifyLinkUrl() => link.future;
}

Future<AppState> _state(WidgetTester tester, [_Api? api]) async {
  for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/audioRoutes', 'destinova/desktop']) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      MethodChannel(name),
      (call) async => call.method == 'getSources' ? <String, Object>{'sources': <Object>[]} : null,
    );
  }
  SharedPreferences.setMockInitialValues({'alerts.notifications': false});
  final state = AppState(await SharedPreferences.getInstance(), api ?? _Api())
    ..user = User(
      'me',
      'longusername#0001',
      email: 'averylongemailaddress@example.test',
      displayName: 'A very long display name',
      status: 'dnd',
    );
  await tester.pump(const Duration(seconds: 1));
  return state;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await Future.wait(nameFonts.map(loadNameFont));
  });
  const versions = TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS, TargetPlatform.windows});
  testWidgets('a keyboard sliding up moves a settings page without building its sections again', (tester) async {
    final state = await _state(tester);
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    final typed = TextEditingController();
    addTearDown(typed.dispose);
    var made = 0;
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(
          theme: buildTheme(),
          home: SettingsPage(
            title: 'Page',
            builder: () {
              made++;
              return [Text('Hello ${shownName(state.user!.username)}'), for (var i = 0; i < 30; i++) Text('Row $i'), TextField(controller: typed)];
            },
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));
    double room() => tester.getSize(find.byType(ListView)).height;
    final tall = room();
    made = 0;
    for (var up = 30.0; up <= 300; up += 30) {
      tester.view.viewInsets = FakeViewPadding(bottom: up);
      await tester.pump(const Duration(milliseconds: 16));
      expect(room(), tall - up);
    }
    expect(made, 0);
    // Turned on its side: only the space at the sides is new.
    tester.view.viewInsets = FakeViewPadding.zero;
    tester.view.physicalSize = const Size(1000, 390);
    await tester.pump();
    expect(tester.getTopLeft(find.text('Row 0')).dx, 140);
    made = 0;
    state.user = User('me', 'other#0001');
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    state.notifyListeners();
    await tester.pump();
    expect(made, 1);
    expect(find.text('Hello other'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('profile and banner buttons line up and share the same shape', (tester) async {
    final state = await _state(tester);
    (state.api as _Api).bannerVersion = '1';
    Avatars.instance.put(state.user!.username, img.encodePng(img.Image(width: 32, height: 32)));
    addTearDown(Avatars.instance.clear);
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(theme: buildTheme(), home: const AccountSettings()),
      ),
    );
    await tester.pumpAndSettle();

    // Measure the visible buttons, since tap targets can include invisible padding on phones.
    Finder surface(Finder label) => find.ancestor(of: label, matching: find.byType(Material)).first;
    for (final (i, label) in ['Change picture', 'Change banner picture'].indexed) {
      final change = surface(find.text(label));
      final remove = surface(find.text('Remove').at(i));
      final left = tester.getRect(change);
      final right = tester.getRect(remove);
      expect(left.height, greaterThanOrEqualTo(40));
      expect(right.top, left.top);
      expect(right.bottom, left.bottom);
      expect(right.left - left.right, closeTo(8, .01));
      expect(tester.widget<Material>(remove).shape, tester.widget<Material>(change).shape);
    }
    state.settingsSync.stop();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));
  }, variant: versions);

  testWidgets('what is typed while the profile saves is kept', (tester) async {
    final api = _SlowApi();
    final state = await _state(tester, api);
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 3000);
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(theme: buildTheme(), home: const AccountSettings()),
      ),
    );
    await tester.pumpAndSettle();

    Future<void> saveAndType(Finder field, String text, String more, Finder button) async {
      await tester.enterText(field, text);
      await tester.pump();
      await tester.tap(button);
      await tester.pump();
      expect(api.saves, hasLength(1));
      await tester.enterText(field, more);
      api.saves.removeAt(0).complete();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.widgetWithText(TextField, more), findsOneWidget);
    }

    Finder field(String label) =>
        find.byWidgetPredicate((w) => w is TextField && (w.decoration?.labelText ?? w.decoration?.hintText) == label);
    final bio = field('A few words about you, for your profile card');
    await saveAndType(bio, 'Hello', 'Hello there', find.text('Save bio'));
    expect(api.saved.bio, 'Hello');
    final save = find.widgetWithText(FilledButton, 'Save');
    await saveAndType(field('Display name'), 'Robin', 'Robin K', save.first);
    await saveAndType(field('Username'), 'robin', 'robin_k', save.at(1));

    // Untouched since, the field shows the name as the server tidied it.
    await tester.enterText(field('Display name'), ' Sam ');
    await tester.pump();
    await tester.tap(save.first);
    await tester.pump();
    api.saves.removeAt(0).complete();
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'Sam'), findsOneWidget);
    state.settingsSync.stop();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 8));
  });

  testWidgets('quick profile changes that fail go back to what is saved', (tester) async {
    final api = _SlowApi();
    api.saved = ProfileLook(cardStyle: allCardStyles.firstWhere((s) => s.decor.scene && !s.decor.isCom).id);
    final state = await _state(tester, api);
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 3000);
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(
          theme: buildTheme(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const AccountSettings(),
        ),
      ),
    );
    Future<void> settle() async {
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    await settle();
    Finder row(Type type, String title) => find.ancestor(of: find.text(title), matching: find.byType(type));
    bool cover() => tester.widget<SwitchListTile>(row(SwitchListTile, 'Keep banner effect visible')).value;
    bool badge(String name) => tester.widget<AppSwitchTile>(row(AppSwitchTile, name)).value;
    Future<void> tap(String title) async {
      await tester.ensureVisible(find.text(title));
      await tester.tap(find.text(title));
      await settle();
    }

    // On and off again, with neither saved: it's off, as it was.
    expect(cover(), isFalse);
    await tap('Keep banner effect visible');
    await tap('Keep banner effect visible');
    api.saves.removeAt(0).completeError(ApiException(0, 'offline'));
    await settle();
    api.saves.removeAt(0).completeError(ApiException(0, 'offline'));
    await settle();
    expect(cover(), isFalse);

    // Two badges turned off, with neither saved: both still show.
    await tap('Supporter');
    await tap('Tester');
    api.saves.removeAt(0).completeError(ApiException(0, 'offline'));
    await settle();
    api.saves.removeAt(0).completeError(ApiException(0, 'offline'));
    await settle();
    expect((badge('Supporter'), badge('Tester')), (true, true));

    // The answer to the first doesn't undo the second, still on its way.
    await tap('Supporter');
    await tap('Tester');
    api.saves.removeAt(0).complete();
    await settle();
    expect((badge('Supporter'), badge('Tester')), (false, false));
    api.saves.removeAt(0).complete();
    await settle();
    expect(api.badges.shown, isEmpty);
    state.settingsSync.stop();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 8));
  });

  testWidgets('linking a channel that couldn’t be loaded first keeps the other one', (tester) async {
    final api = _ChannelsApi();
    final state = await _state(tester, api);
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 3000);
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(theme: buildTheme(), home: const SafetySettings()),
      ),
    );
    await tester.pumpAndSettle();

    // Still offline: nothing to change yet.
    await tester.tap(find.text('Twitch channel'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('offline'), findsOneWidget);

    api.offline = false;
    await tester.tap(find.text('Twitch channel'));
    await tester.pumpAndSettle();
    await tester.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), 'me');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect((api.channels.twitch, api.channels.youtube), ('me', '@mine'));
    expect(find.text('@mine'), findsOneWidget);
    state.settingsSync.stop();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 8));
  });

  testWidgets('linking Spotify stops looking once its page is closed', (tester) async {
    final api = _SpotifyApi();
    final state = await _state(tester, api);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/url_launcher'),
      (call) async => true,
    );
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 3000);
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(theme: buildTheme(), home: const SafetySettings()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Link'));
    await tester.pump();
    state.settingsSync.stop();
    await tester.pumpWidget(const SizedBox.shrink());
    final before = api.looks;
    api.link.complete('https://accounts.example.test');
    await tester.pump();
    await tester.pump(const Duration(seconds: 30));
    expect(api.looks, before);
  });

  testWidgets('resetting the appearance puts the font’s menu back too', (tester) async {
    final state = await _state(tester);
    await Appearance.instance.load();
    addTearDown(Appearance.instance.reset);
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 4000);
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(theme: buildTheme(), home: const AppearanceSettings()),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    String font() => tester
        .widgetList<DropdownBox<String>>(find.byType(DropdownBox<String>))
        .singleWhere((box) => box.items.any((i) => i.value == 'inter'))
        .value;
    expect(font(), 'inter');
    await tester.tap(find.text('Inter').hitTestable());
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('System font').hitTestable());
    await tester.pump(const Duration(seconds: 1));
    expect((font(), Appearance.instance.appFont), ('system', 'system'));
    await tester.ensureVisible(find.text('Reset appearance'));
    await tester.tap(find.text('Reset appearance'));
    await tester.pump(const Duration(seconds: 1));
    expect((font(), Appearance.instance.appFont), ('inter', 'inter'));
    state.settingsSync.stop();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('set up, verify and disable optional 2FA in Privacy & Security', (tester) async {
    final state = await _state(tester);
    final api = state.api as _Api;
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = defaultTargetPlatform == TargetPlatform.windows
        ? const Size(1024, 700)
        : const Size(320, 540);
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(
          theme: buildTheme(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.5)),
            child: child!,
          ),
          home: const SettingsScreen(),
        ),
      ),
    );
    Future<void> tap(String label) async {
      final hit = find.text(label);
      await tester.ensureVisible(hit);
      await tester.pumpAndSettle();
      await tester.tap(hit);
      await tester.pumpAndSettle();
    }

    Future<void> enter(String text) async {
      final field = find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField));
      await tester.ensureVisible(field);
      await tester.enterText(field, text);
      await tester.pumpAndSettle();
    }

    const option = 'Two-factor authentication (2FA)';
    const password = ' test password ';
    await tap('Privacy & Security');
    expect(find.text('Off · Set up an authenticator app'), findsOneWidget);
    await tap(option);
    await tap('Cancel');
    expect(api.password, isNull);
    await tap(option);
    await enter(password);
    await tap('Continue');
    expect(api.password, password);
    expect(find.bySemanticsLabel('Destinova authenticator QR code'), findsOneWidget);
    expect(find.text('test-recovery'), findsOneWidget);
    await tap('Cancel');
    expect(api.enabled, isFalse);
    await tap(option);
    await enter(password);
    await tap('Continue');
    FilledButton confirm() => tester.widget(find.widgetWithText(FilledButton, 'Turn on'));
    if (defaultTargetPlatform != TargetPlatform.windows) {
      tester.view.viewInsets = const FakeViewPadding(bottom: 230);
      await tester.pumpAndSettle();
    }
    await enter('123456');
    expect(confirm().onPressed, isNull);
    await tap('I saved my recovery code');
    await enter('12');
    expect(confirm().onPressed, isNull);
    expect(api.attempts, isEmpty);
    await enter('123 456');
    await tap('Turn on');
    expect(find.text('Check the authenticator code and try again.'), findsOneWidget);
    expect(api.enabled, isFalse);
    await enter('023456');
    await tap('Turn on');
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(api.attempts, ['123456', '023456']);
    expect(api.enabled, isTrue);
    expect(find.text('On · Tap to turn off'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tap('Privacy & Security');
    expect(find.text('On · Tap to turn off'), findsOneWidget);
    await tap(option);
    await enter(password);
    await tap('Continue');
    expect(find.byTooltip('Show code'), findsOneWidget);
    await enter('654321');
    await tap('Turn off');
    expect(api.enabled, isFalse);
    expect(find.text('Off · Set up an authenticator app'), findsOneWidget);
    state.settingsSync.stop();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 5));
  }, variant: versions);

  testWidgets('guest accounts and review accounts cannot start authenticator setup', (tester) async {
    final state = await _state(tester);
    for (final email in ['guest@guest.test', 'demo@review.invalid']) {
      state.user = User('guest', 'guest#0001', email: email);
      await tester.pumpWidget(
        AppScope(
          state: state,
          child: MaterialApp(key: ValueKey(email), theme: buildTheme(), home: const SafetySettings()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Two-factor authentication (2FA)'), findsNothing);
    }
    expect((state.api as _Api).loads, 0);
    state.settingsSync.stop();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a screen reader can change one notification type without muting sound', (tester) async {
    final state = await _state(tester);
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(theme: buildTheme(), home: const NotificationSettings()),
      ),
    );
    await tester.scrollUntilVisible(find.text('Notification on').first, 160, scrollable: find.byType(Scrollable).first);
    await tester.pump();
    final notification = find.semantics.byLabel('Direct messages, notification');
    tester.semantics.tap(notification);
    await tester.pump();
    expect(state.alerts.choice(AlertKind.dm).notify, isFalse);
    expect(state.alerts.choice(AlertKind.dm).sound, isTrue);
    expect(state.alerts.choice(AlertKind.groupChat).notify, isTrue);
    tester.semantics.tap(notification);
    await tester.pump();
    expect(state.alerts.choice(AlertKind.dm).notify, isTrue);
    state.settingsSync.stop();
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: versions);

  testWidgets('a blocked phone can open settings and update without another prompt', (tester) async {
    final state = await _state(tester);
    final android = defaultTargetPlatform == TargetPlatform.android;
    if (android) {
      AndroidFlutterLocalNotificationsPlugin.registerWith();
    } else {
      IOSFlutterLocalNotificationsPlugin.registerWith();
    }
    var opened = 0;
    var prompts = 0;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('dexterous.com/flutter/local_notifications'), (call) async {
      if (call.method == 'requestPermissions') {
        prompts++;
        return false;
      }
      if (call.method == 'checkPermissions') return {'isEnabled': opened > 0};
      if (call.method == 'getNotificationAppLaunchDetails') return null;
      return true;
    });
    messenger.setMockMethodCallHandler(const MethodChannel('flutter.baseflow.com/permissions/methods'), (call) async {
      if (call.method == 'openAppSettings') {
        opened++;
        return true;
      }
      if (call.method == 'requestPermissions') {
        prompts++;
        return {17: 0};
      }
      return opened > 0 ? 1 : 0;
    });
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(theme: buildTheme(), home: const NotificationSettings()),
      ),
    );
    final setting = find.text(android ? 'Device notifications' : 'Push notifications');
    await tester.tap(setting);
    await tester.pump();
    expect(state.alerts.notificationsOn, isFalse);
    await tester.tap(find.text('Open phone settings'));
    await tester.pump();
    expect(opened, 1);
    await state.alerts.checkPhonePermission();
    await tester.pump();
    expect(state.alerts.notificationsOn, isTrue);
    expect(prompts, 1);
    expect(find.text('Open phone settings'), findsNothing);
    state.settingsSync.stop();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 5));
  }, variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}));

  const pages = [
    SettingsScreen(),
    AccountSettings(),
    VoiceSettings(),
    ShortcutSettings(),
    SafetySettings(),
    AppearanceSettings(),
    NotificationSettings(),
    PerformanceScreen(),
  ];
  for (final page in pages) {
    testWidgets('scroll through ${page.runtimeType} with large text', (tester) async {
      final state = await _state(tester);
      final desktop = defaultTargetPlatform == TargetPlatform.windows;
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = desktop ? const Size(820, 560) : const Size(320, 520);
      try {
        await tester.pumpWidget(
          AppScope(
            state: state,
            child: MaterialApp(
              theme: buildTheme(),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(desktop ? 1.3 : 1.5)),
                child: child!,
              ),
              home: page,
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(tester.takeException(), isNull);
        final scroll = tester.state<ScrollableState>(find.byType(Scrollable).first).position;
        for (var i = 0; i < 80 && scroll.extentAfter > 0; i++) {
          scroll.jumpTo(math.min(scroll.pixels + scroll.viewportDimension * .85, scroll.maxScrollExtent));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 150));
        }
        expect(scroll.extentAfter, 0);
        if (!desktop) {
          tester.view.physicalSize = const Size(568, 280);
          await tester.pump();
          scroll.jumpTo(0);
          await tester.pump();
          expect(tester.takeException(), isNull);
        }
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 3));
      }
    }, variant: versions);
  }
}
