import 'package:destinova/api.dart';
import 'package:destinova/features.dart';
import 'package:destinova/main.dart' show AppScope;
import 'package:destinova/state.dart';
import 'package:destinova/ui/home_screen.dart' show showInvite;
import 'package:destinova/ui/shop_view.dart';
import 'package:destinova/ui/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Api extends Api {
  _Api() : super('https://example.test', token: 'test');

  bool active = false;
  @override
  Future<Map<String, dynamic>> shopJson() async => {
    'shown': true,
    'test': true,
    'status': active ? 'supporter' : 'basic',
    'supporter': {
      'apple': 'supporter_monthly',
      'price': 299,
      'perks': ['Shop cards', 'Optional Supporter badge', 'Custom link requests under 100 members'],
    },
    'membership': {
      'apple': 'member_monthly',
      'price': 399,
      'perks': ['1440p streaming', 'No watermark'],
    },
    if (active) 'supporterUntil': DateTime.now().add(const Duration(days: 30)).millisecondsSinceEpoch,
    'styles': [
      {'id': 'gold', 'state': 'for-sale', 'usable': active, 'price': 99},
    ],
    'bundles': [
      {
        'id': 'glow',
        'name': 'Glow',
        'styles': ['gold'],
        'price': 299,
      },
    ],
    'stream1440': false,
  };

  @override
  Future<ShopInfo?> testBuy(String kind, [String? item]) async {
    expect(kind, 'supporter');
    active = true;
    return ShopInfo.fromJson(await shopJson());
  }
}

void main() {
  testWidgets('Supporter unlocks cards and the small server request button independently of Streamer', (tester) async {
    for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/audioRoutes', 'destinova/desktop']) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        MethodChannel(name),
        (call) async => call.method == 'getSources' ? <String, Object>{'sources': <Object>[]} : null,
      );
    }
    SharedPreferences.setMockInitialValues({'alerts.notifications': false});
    final api = _Api();
    final state = AppState(await SharedPreferences.getInstance(), api)..user = User('me', 'buyer#0001');
    addTearDown(state.dispose);
    addTearDown(Features.clear);
    addTearDown(tester.view.reset);
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    Features.take(['supporter-subscription']);
    await state.loadShop();
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(theme: buildTheme(), home: const ShopScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(state.shop!.supporterApple, 'supporter_monthly');
    expect(state.shop!.membershipApple, 'member_monthly');
    expect(find.text('Streamer · 30 days'), findsOneWidget);
    expect(find.text('Join · €3.99'), findsOneWidget);
    expect(find.text('Supporter · 30 days'), findsOneWidget);
    expect(shopAllows(state.shop, 'gold'), isFalse);
    await tester.tap(find.text('Join · €2.99'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Buy (test)'));
    await tester.pumpAndSettle();
    expect(state.hasSupporter, isTrue);
    expect(shopAllows(state.shop, 'gold'), isTrue);
    expect(state.shop!.stream1440, isFalse);
    expect(state.noWatermark, isFalse);
    expect(find.text('Profile card and badges'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Glow'), 300, scrollable: find.byType(Scrollable).first);
    // The card previews animate continuously while the shop is on screen.
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Included'), findsNWidgets(2));
    expect(find.text('€0.99'), findsNothing);

    tester.view.physicalSize = const Size(900, 800);
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(theme: buildTheme(), home: const Scaffold()),
      ),
    );
    await tester.pumpAndSettle();
    final group = Group(
      id: 'small',
      name: 'Friends',
      isOwner: true,
      inviteCode: 'CODE',
      rooms: [],
      members: [state.user!],
    );
    Future<void> checkInvite(String label, bool enabled) async {
      final dialog = showInvite(tester.element(find.byType(Scaffold)), state, group);
      await tester.pumpAndSettle();
      final button = tester.widget<TextButton>(find.widgetWithText(TextButton, label));
      expect(button.onPressed != null, enabled);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      await dialog;
    }

    await checkInvite('Request custom link', true);
    api.active = false;
    await state.loadShop();
    await checkInvite('Custom link · 1/100 members or Supporter', false);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));
  }, variant: const TargetPlatformVariant({TargetPlatform.windows}));
}
