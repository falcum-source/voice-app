import 'dart:async';

import 'package:in_app_purchase_android/in_app_purchase_android.dart';
import 'package:in_app_purchase_platform_interface/in_app_purchase_platform_interface.dart';
import 'package:in_app_purchase_storekit/in_app_purchase_storekit.dart';

import 'audio_mode.dart' show isAndroid, isIOS;

class MobileStore {
  static bool get available => isIOS || isAndroid;
  static bool get play => isAndroid;
  static String get name => play ? 'Google Play' : 'App Store';
  static const _subscriptions = {'member_monthly', 'supporter_monthly'};

  static bool _registered = false;
  static StreamSubscription<List<PurchaseDetails>>? _purchases;
  static final _products = <String, ProductDetails>{};
  static final _problems = StreamController<String>.broadcast();
  static Stream<String> get problems => _problems.stream;
  static late Future<void> Function(String proof, bool subscription) _send;
  static String? _restored;

  static InAppPurchasePlatform get _store {
    if (!_registered) {
      if (play) {
        InAppPurchaseAndroidPlatform.registerPlatform();
      } else {
        InAppPurchaseStoreKitPlatform.registerPlatform();
      }
      _registered = true;
    }
    return InAppPurchasePlatform.instance;
  }

  static void start({required String? session, required Future<void> Function(String, bool) send}) {
    if (!available) return;
    _send = send;
    _purchases ??= _store.purchaseStream.listen(_receive, onError: (Object e) => _problems.add('$e'));
    if (play && session != _restored) {
      _restored = session;
      unawaited(restore().catchError((Object _) { _restored = null; }));
    }
  }

  static Future<void> _receive(List<PurchaseDetails> list) async {
    for (final p in list) {
      if (p.status == PurchaseStatus.error) _problems.add(p.error?.message ?? 'Purchase failed.');
      if (p.status == PurchaseStatus.pending) {
        _problems.add('Waiting for payment confirmation from $name.');
        continue;
      }
      try {
        if (p.status == PurchaseStatus.purchased || p.status == PurchaseStatus.restored) {
          final proof = p.verificationData.serverVerificationData;
          if (proof.isEmpty) throw 'Missing purchase details.';
          await _send(proof, _subscriptions.contains(p.productID));
        }
        // Play is acknowledged by the server after verification and recording.
        if (!play && p.pendingCompletePurchase) await _store.completePurchase(p);
      } catch (e) {
        _problems.add('Could not confirm this purchase. Try Restore purchases on the original account. ($e)');
      }
    }
  }

  static Future<Map<String, String>> prices(Set<String> ids) async {
    if (!available) return const {};
    final missing = ids.where((id) => !_products.containsKey(id)).toList();
    for (var i = 0; i < missing.length; i += 20) {
      final result = await _store.queryProductDetails(missing.skip(i).take(20).toSet());
      for (final p in result.productDetails) {
        if (p is GooglePlayProductDetails) {
          final index = p.subscriptionIndex;
          if (_subscriptions.contains(p.id) != (index != null)) continue;
          if (index != null) {
            final offer = p.productDetails.subscriptionOfferDetails![index];
            if (offer.basePlanId != 'monthly' || offer.offerId != null) continue;
          }
        }
        _products[p.id] = p;
      }
    }
    return {for (final id in ids) if (_products[id] case final p?) id: p.price};
  }

  static Future<void> buy(String productId, String accountId) async {
    if (!available) return;
    await prices({productId});
    final product = _products[productId];
    if (product == null) throw 'This item is unavailable on $name.';
    final param = play
        ? GooglePlayPurchaseParam(productDetails: product, applicationUserName: accountId)
        : Sk2PurchaseParam(productDetails: product, applicationUserName: accountId);
    if (!await _store.buyNonConsumable(purchaseParam: param)) throw 'Could not open $name.';
  }

  static Future<void> restore() async {
    if (available) await _store.restorePurchases();
  }
}
