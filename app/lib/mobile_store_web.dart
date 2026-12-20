// Browser purchases use Stripe Checkout.
class MobileStore {
  static bool get play => false;
  static String get name => '';
  static bool get available => false;
  static Stream<String> get problems => const Stream.empty();
  static void start({required String? session, required Future<void> Function(String, bool) send}) {}
  static Future<Map<String, String>> prices(Set<String> ids) async => const {};
  static Future<void> buy(String productId, String accountId) async {}
  static Future<void> restore() async {}
}
