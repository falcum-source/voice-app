import 'package:destinova/api.dart';
import 'package:destinova/l10n/language.dart';
import 'package:destinova/main.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/notification_settings.dart';
import 'package:destinova/ui/settings_screen.dart';
import 'package:destinova/ui/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Api extends Api {
  _Api() : super('https://example.test');

  @override
  Future<bool> guestsAllowed() async => false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final language = AppLanguage.instance;
  late SharedPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    language.load(prefs);
  });

  test('picker and translation catalogs cover the same languages', () {
    expect(
      AppLanguage.names.keys.map((l) => l.languageCode),
      unorderedEquals(AppLocalizations.supportedLocales.map((l) => l.languageCode)),
    );
    expect(AppLanguage.names.keys.first, const Locale('en'));
  });

  test('stores the regional tag, restores it, and tolerates a stale choice', () async {
    await language.select(const Locale('pt', 'BR'));
    expect(prefs.getString('interfaceLanguage'), 'pt-BR');
    language.value = null;
    language.load(prefs);
    expect(language.value, const Locale('pt', 'BR'));
    await prefs.setString('interfaceLanguage', 'unknown');
    language.load(prefs);
    expect(language.value, isNull);
    await language.select(null);
    expect(prefs.containsKey('interfaceLanguage'), isFalse);
  });

  testWidgets('switch on sign-in, keep typed text, change on a pushed route and follow the device again', (
    tester,
  ) async {
    final platform = tester.binding.platformDispatcher;
    platform.localesTestValue = const [Locale('ja')];
    addTearDown(platform.clearLocalesTestValue);
    final state = AppState(prefs, _Api());
    await tester.pumpWidget(DestinovaApp(state));
    await tester.pumpAndSettle();
    expect(find.text('Welcome back'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'hello@example.com');

    Future<void> tap(String text) async {
      final target = find.text(text);
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tap('Sign in');
    expect(find.text('Enter your password.'), findsOneWidget);
    await tap('Language');
    await tap('Português (Brasil)');
    expect(find.text('Entrar'), findsOneWidget);
    expect(find.text('Digite sua senha.'), findsOneWidget);
    expect(find.text('hello@example.com'), findsOneWidget);
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    nav.push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen()));
    await tester.pumpAndSettle();
    expect(find.text('Voz e áudio'), findsOneWidget);
    expect(find.text('Idioma'), findsNothing);
    await tap('Acessibilidade');
    expect(find.text('Conta do Critical Ops'), findsOneWidget);
    await tap('Idioma');
    await tap('Deutsch');
    expect(find.text('Barrierefreiheit'), findsOneWidget);
    platform.localesTestValue = const [Locale('fr', 'CA')];
    await tester.pumpAndSettle();
    expect(find.text('Barrierefreiheit'), findsOneWidget);
    await tap('Sprache');
    await tap('Gerätesprache verwenden');
    expect(find.text('Accessibilité'), findsOneWidget);
    nav.pop();
    await tester.pumpAndSettle();
    expect(find.text('Paramètres'), findsOneWidget);
    expect(prefs.containsKey('interfaceLanguage'), isFalse);
    nav.pop();
    await tester.pumpAndSettle();
    expect(find.text('Se connecter'), findsOneWidget);
    expect(find.text('hello@example.com'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));
  });

  for (final locale in AppLanguage.names.keys) {
    testWidgets('accessibility, voice and notification settings fit narrow screens in $locale', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 540);
      addTearDown(tester.view.reset);
      for (final name in [
        'FlutterWebRTC.Method',
        'FlutterWebRTC.Event',
        'destinova/audioRoutes',
        'destinova/desktop',
      ]) {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          MethodChannel(name),
          (call) async => call.method == 'getSources' ? <String, Object>{'sources': <Object>[]} : null,
        );
      }
      final state = AppState(prefs, _Api())..user = User('me', 'me#0001');
      Widget host(Widget page) => AppScope(
        state: state,
        child: MaterialApp(
          locale: locale,
          supportedLocales: AppLanguage.names.keys,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          theme: buildTheme(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.4)),
            child: child!,
          ),
          home: page,
        ),
      );
      await tester.pumpWidget(host(const AccessibilitySettings()));
      await tester.pumpAndSettle();
      final strings = tester.element(find.byType(AccessibilitySettings)).l10n;
      expect(find.text(strings.language), findsOneWidget);
      expect(find.text(strings.criticalOpsAccount), findsOneWidget);
      expect(find.byType(AppSwitchTile), findsOneWidget);

      await tester.pumpWidget(host(const VoiceSettings()));
      await tester.pumpAndSettle();
      expect(find.text(strings.voiceAudio), findsOneWidget);
      expect(strings.localeName, startsWith(locale.languageCode));
      final scroll = tester.state<ScrollableState>(find.byType(Scrollable).first).position;
      var sawNoise = false;
      for (var i = 0; i < 80; i++) {
        sawNoise |= find.text(strings.noiseSuppression).evaluate().isNotEmpty;
        if (scroll.extentAfter == 0) break;
        scroll.jumpTo((scroll.pixels + 300).clamp(0, scroll.maxScrollExtent));
        await tester.pumpAndSettle();
      }
      expect(sawNoise, isTrue);
      expect(scroll.extentAfter, 0);

      await tester.pumpWidget(host(const NotificationSettings()));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.descendant(
          of: find.widgetWithText(ListTile, strings.alertDm),
          matching: find.text(strings.alertNotificationOn),
        ),
        160,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.semantics.byLabel('${strings.alertDm}, ${strings.alertNotification.toLowerCase()}'), findsOne);
      expect(find.text(strings.alertSoundOn), findsWidgets);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 3));
    });
  }
}
