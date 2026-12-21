import 'package:destinova/api.dart';
import 'package:destinova/ui/shop_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  final prepared = <bool>[];
  final opened = <Uri>[];

  Future<void> showShop(
    WidgetTester tester, {
    bool stripe = false,
    bool paypalEnabled = true,
    bool failStripe = false,
    String? plan,
  }) async {
    prepared.clear();
    opened.clear();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.push<bool>(
                context,
                MaterialPageRoute<bool>(
                  builder: (_) => ShopCheckoutPage(
                    shop: ShopInfo.fromJson({'paypal': paypalEnabled, 'stripe': stripe, 'stripeTest': !paypalEnabled}),
                    what: plan ?? 'Glow pack',
                    styles: plan != null ? const [] : const ['gold', 'neon', 'holo', 'ember', 'aurora'],
                    perks: plan == 'Supporter' ? const ['Shop cards'] : const ['1440p streaming'],
                    price: plan == 'Streamer' ? 399 : 299,
                    prepare: (paypal) async {
                      prepared.add(paypal);
                      if (!paypal && failStripe) throw ApiException(503, 'Card payments are currently unavailable.');
                      return Uri.https(paypal ? 'www.paypal.com' : 'checkout.stripe.com', '/');
                    },
                    open: (url) async {
                      opened.add(url);
                      return true;
                    },
                  ),
                ),
              ),
              child: const Text('Buy'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Buy'));
    await tester.pumpAndSettle();
  }

  testWidgets('PayPal alone is preselected and cancelling never opens the provider', (tester) async {
    await showShop(tester);
    expect(find.text('Glow pack'), findsOneWidget);
    expect(find.textContaining('€2.99'), findsOneWidget);
    expect(find.textContaining('Stripe'), findsNothing);
    expect(find.text('Continue to PayPal'), findsOneWidget);
    expect(prepared, [true]);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(opened, isEmpty);
  });

  testWidgets('no default when both are available, and a card error leaves PayPal usable', (tester) async {
    await showShop(tester, stripe: true, failStripe: true);
    expect(prepared, isEmpty);
    await tester.tap(find.text('Card via Stripe'));
    await tester.pumpAndSettle();
    expect(find.textContaining('currently unavailable'), findsOneWidget);
    await tester.tap(find.text('PayPal'));
    await tester.pumpAndSettle();
    expect(find.textContaining('currently unavailable'), findsNothing);
    expect(prepared, [false, true]);
    expect(opened, isEmpty);
    await tester.tap(find.text('Continue to PayPal'));
    await tester.pumpAndSettle();
    expect(opened.single.host, 'www.paypal.com');
  });

  testWidgets('a narrow checkout scrolls to the selected provider and opens only on Continue', (tester) async {
    tester.view.physicalSize = const Size(340, 620);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await showShop(tester, stripe: true);
    expect(find.text('Checkout'), findsOneWidget);
    expect(find.text('Aurora'), findsOneWidget);
    expect(find.text('One-time payment'), findsOneWidget);
    final card = find.text('Card via Stripe');
    await tester.ensureVisible(card);
    await tester.tap(card);
    await tester.pumpAndSettle();
    expect(prepared, [false]);
    expect(opened, isEmpty);
    final next = find.text('Continue to Stripe');
    await tester.ensureVisible(next);
    await tester.pumpAndSettle();
    await tester.tap(next);
    await tester.pumpAndSettle();
    expect(opened.single.host, 'checkout.stripe.com');
    expect(find.text('Buy'), findsOneWidget);
  });

  testWidgets('Stripe alone shows test mode and the one-time Streamer terms', (tester) async {
    await showShop(tester, stripe: true, paypalEnabled: false, plan: 'Streamer');
    expect(find.text('Streamer'), findsOneWidget);
    expect(find.text('1440p streaming'), findsOneWidget);
    expect(find.text('Shop cards'), findsNothing);
    expect(prepared, [false]);
    expect(find.text('PayPal'), findsNothing);
    expect(find.textContaining('No automatic renewal'), findsOneWidget);
    expect(find.textContaining('Stripe test mode'), findsOneWidget);
    expect(find.text('€3.99'), findsOneWidget);
    expect(opened, isEmpty);
  });

  testWidgets('Supporter checkout shows the card perks and its own price', (tester) async {
    await showShop(tester, plan: 'Supporter');
    expect(find.text('Supporter'), findsOneWidget);
    expect(find.text('Shop cards'), findsOneWidget);
    expect(find.text('1440p streaming'), findsNothing);
    expect(find.textContaining('No automatic renewal'), findsOneWidget);
    expect(find.text('€2.99'), findsOneWidget);
  });
}
