// When a beta tester is thanked (AppState.betaThanksDue, onBetaThanks): once per account on a device, only with the
// 'beta-claims' switch on and free cards from the server, and not once they've used one.
import 'package:destinova/api.dart';
import 'package:destinova/beta_claims.dart';
import 'package:destinova/e2ee.dart';
import 'package:destinova/features.dart';
import 'package:destinova/state.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Keys extends E2ee {
  _Keys() : super(null);
  @override
  Future<void> start({String? password}) async {}
}

class _Api extends Api {
  _Api() : super('https://example.com', token: 'first');
  final _keys = _Keys();
  @override
  E2ee get e2ee => _keys;

  Map<String, dynamic>? beta;
  @override
  Future<Map<String, dynamic>> shopJson() async => {
    'shown': false,
    'noWatermark': false,
    'cards': {
      'all': false,
      'manage': false,
      'hidden': <String>[],
      'added': <String>[],
    },
    'beta': ?beta,
  };
}

Map<String, dynamic> _beta({int left = 10, List<String> claimed = const []}) =>
    {
      'claims': 10,
      'left': left,
      'claimed': claimed,
      'betaOnly': <String>[],
      'owned': <String>[],
      'unreleased': ['holo'],
      'claimable': ['holo'],
    };

Future<(AppState, _Api)> _open(
  WidgetTester tester, {
  Map<String, Object> saved = const {},
}) async {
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
  FlutterSecureStorage.setMockInitialValues({});
  SharedPreferences.setMockInitialValues({
    'alerts.notifications': false,
    ...saved,
  });
  final api = _Api();
  final state = AppState(await SharedPreferences.getInstance(), api)
    ..user = User('me', 'me#0001');
  await tester.pump(const Duration(seconds: 1)); // Initial audio device check.
  return (state, api);
}

void main() {
  tearDown(() {
    BetaClaims.clear();
    Features.clear();
  });

  testWidgets('a tester is thanked once, when the free cards are on for them', (
    tester,
  ) async {
    final (state, api) = await _open(tester);
    addTearDown(state.dispose);
    var asked = 0;
    var showing = true;
    state.onBetaThanks = () {
      asked++;
      return showing;
    };
    // Not a tester (the server says nothing): never.
    Features.take([betaClaimsFeature]);
    await state.loadShop();
    expect((state.betaThanksDue, asked), (false, 0));
    // A tester, but the switch isn't on for them: not yet.
    Features.clear();
    api.beta = _beta();
    await state.loadShop();
    expect((state.betaThanksDue, asked), (false, 0));
    // The owner turns the switch on while the app is open, but there's no page to show it on yet: asked again later.
    showing = false;
    Features.take([betaClaimsFeature]);
    expect((state.betaThanksDue, asked), (true, 1));
    showing = true;
    await state.loadShop();
    expect((state.betaThanksDue, asked), (false, 2));
    // Shown: not again, on this device.
    await state.loadShop();
    expect(asked, 2);
    expect(
      (await SharedPreferences.getInstance()).getBool('betaThanks.me'),
      true,
    );
    // Someone else signing in on this device is thanked too.
    state.user = User('other', 'other#0002');
    await state.loadShop();
    expect(asked, 3);
  });

  testWidgets(
    'a tester who already used a free card (on another device) is not asked',
    (tester) async {
      final (state, api) = await _open(tester);
      addTearDown(state.dispose);
      var asked = 0;
      state.onBetaThanks = () {
        asked++;
        return true;
      };
      Features.take([betaClaimsFeature]);
      api.beta = _beta(left: 9, claimed: ['gold']);
      await state.loadShop();
      expect((state.betaThanksDue, asked), (false, 0));
    },
  );

  testWidgets('a new tester sees the welcome tour first, then the thanks', (
    tester,
  ) async {
    final (state, api) = await _open(tester, saved: {'tutorialPending': true});
    addTearDown(state.dispose);
    var asked = 0;
    state.onBetaThanks = () {
      asked++;
      return true;
    };
    Features.take([betaClaimsFeature]);
    api.beta = _beta();
    await state.loadShop();
    expect((state.betaThanksDue, asked), (false, 0));
    await state.tutorialDone();
    expect(asked, 1);
  });
}
