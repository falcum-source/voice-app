// The website has no App Store (see apple_store.dart).
class AppleStore {
  static bool get available => false;
  static Stream<String> get problems => const Stream.empty();
  static void start({required Future<void> Function(List<String> proofs) send}) {}
  static Future<Map<String, String>> prices(Set<String> ids) async => const {};
  static Future<void> buy(String productId, String accountId) async {}
  static Future<void> restore() async {}
}
