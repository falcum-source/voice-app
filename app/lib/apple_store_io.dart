// Apple's in-app purchases in the iPhone app (see apple_store.dart). On Android and Windows [available] is false and
// nothing here runs.
import 'dart:async';

import 'package:in_app_purchase_platform_interface/in_app_purchase_platform_interface.dart';
import 'package:in_app_purchase_storekit/in_app_purchase_storekit.dart';

import 'audio_mode.dart' show isIOS;

class AppleStore {
  static bool get available => isIOS;

  static bool _registered = false;
  static StreamSubscription<List<PurchaseDetails>>? _purchases;
  static final _products = <String, ProductDetails>{};
  static final _problems = StreamController<String>.broadcast();

  /// What went wrong with a purchase, for the shop to show.
  static Stream<String> get problems => _problems.stream;

  static InAppPurchasePlatform get _store {
    if (!_registered) {
      InAppPurchaseStoreKitPlatform.registerPlatform();
      _registered = true;
    }
    return InAppPurchasePlatform.instance;
  }

  /// Starts listening for purchases (new ones, restored ones, renewals, and ones that didn't reach the server
  /// before): each goes to [send] (the server), and is marked done with Apple once it got there.
  static void start({required Future<void> Function(List<String> proofs) send}) {
    if (!available || _purchases != null) return;
    _purchases = _store.purchaseStream.listen((list) async {
      final paid = [
        for (final p in list)
          if ((p.status == PurchaseStatus.purchased || p.status == PurchaseStatus.restored) &&
              p.verificationData.serverVerificationData.isNotEmpty)
            p,
      ];
      var sent = true;
      if (paid.isNotEmpty) {
        try {
          await send([for (final p in paid) p.verificationData.serverVerificationData]);
        } catch (e) {
          sent = false; // left open with Apple: it comes back next time
          _problems.add('Your purchase went through, but it couldn\'t be added to your account yet. It will be when '
              'you open the app again. ($e)');
        }
      }
      for (final p in list) {
        if (p.status == PurchaseStatus.error) _problems.add(p.error?.message ?? 'The purchase didn\'t go through.');
        if (!p.pendingCompletePurchase) continue;
        if (paid.contains(p) && !sent) continue;
        await _store.completePurchase(p).catchError((Object _) {});
      }
    }, onError: (Object e) => _problems.add('$e'));
  }

  /// The App Store's prices for these products (in your country's money), by product id. Products the App Store
  /// doesn't have (not set up yet) are left out.
  static Future<Map<String, String>> prices(Set<String> ids) async {
    if (!available) return const {};
    final missing = ids.where((id) => !_products.containsKey(id)).toSet();
    if (missing.isNotEmpty) {
      final found = await _store.queryProductDetails(missing);
      for (final p in found.productDetails) {
        _products[p.id] = p;
      }
    }
    return {for (final id in ids) if (_products[id] case final p?) id: p.price};
  }

  /// Opens Apple's purchase sheet for [productId], bought for the account [accountId] (its id, a UUID).
  static Future<void> buy(String productId, String accountId) async {
    if (!available) return;
    await prices({productId});
    final product = _products[productId];
    if (product == null) throw 'This isn\'t for sale in the App Store yet.';
    await _store.buyNonConsumable(purchaseParam: Sk2PurchaseParam(productDetails: product, applicationUserName: accountId));
  }

  /// Asks Apple for everything bought with this Apple ID; each comes in through [start]'s listener.
  static Future<void> restore() async {
    if (!available) return;
    await _store.restorePurchases();
  }
}
