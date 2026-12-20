import 'package:destinova/api.dart';
import 'package:destinova/ui/shop_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  final prepared = <bool>[];
  final opened = <Uri>[];

  Future<void> showShop(WidgetTester tester, {bool stripe = false, bool failStripe = false}) async {
    prepared.clear();
    opened.clear();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDialog<bool>(
              context: context,
              builder: (_) => ShopCheckoutDialog(
                shop: ShopInfo.fromJson({'paypal': true, 'stripe': stripe}),
                what: 'the Glow pack',
                price: 299,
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
            child: const Text('Buy'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('Buy'));
    await tester.pumpAndSettle();
  }

  testWidgets('PayPal alone has no selector and cancelling never opens the provider', (tester) async {
    await showShop(tester);
    expect(find.text('Buy the Glow pack?'), findsOneWidget);
    expect(find.textContaining('€2.99'), findsOneWidget);
    expect(find.textContaining('Stripe'), findsNothing);
    expect(find.text('Continue to PayPal'), findsOneWidget);
    expect(prepared, [true]);
    await tester.tap(find.text('Cancel'));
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
}
