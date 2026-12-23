/// The website keeps its chats with its settings (see ChatCache).
abstract final class ChatFiles {
  static Future<ChatFiles?> open() async => null;

  bool has(String channelId);
  String? read(String channelId);
  Future<void> write(String channelId, String page, {required int keep, DateTime? at});
  String? readLinks();
  Future<void> writeLinks(String text);
  void forget(String channelId);
  void clear();
}
