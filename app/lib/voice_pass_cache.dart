import 'api.dart';

/// Share an in-flight warm-up with a join. Removing the entry before awaiting
/// consumes it exactly once. A late response cannot refill an invalidated room.
class VoicePassCache {
  final _entries = <String, (Future<VoicePass>, DateTime)>{};
  (String, String?, String)? _session;

  void _scope(Api api) {
    final session = (api.baseUrl, api.token, api.device);
    if (session != _session) {
      _entries.clear();
      _session = session;
    }
    final now = DateTime.now();
    _entries.removeWhere((_, entry) => now.difference(entry.$2) >= const Duration(minutes: 10));
  }

  void drop(String id) => _entries.remove(id);

  Future<VoicePass?> warm(Api api, Iterable<String> rooms) async {
    _scope(api);
    final session = _session;
    final ids = rooms.toSet();
    final ready = await Future.wait(
      ids.map((id) async {
        final entry = _entries.putIfAbsent(id, () => (api.voicePass(id), DateTime.now()));
        try {
          final pass = await entry.$1;
          return _entries[id] == entry ? pass : null;
        } catch (_) {
          if (_entries[id] == entry) drop(id);
          return null;
        }
      }),
    );
    if (_session != session || session != (api.baseUrl, api.token, api.device)) {
      return null;
    }
    return ready.nonNulls.firstOrNull;
  }

  Future<VoicePass> take(Api api, String id) async {
    _scope(api);
    final entry = _entries.remove(id);
    if (entry == null) return api.voicePass(id);
    final session = _session;
    try {
      return await entry.$1;
    } catch (_) {
      // A speculative request may have started while offline. Retain the
      // normal join attempt, but never retry under a different account.
      if (_session != session || session != (api.baseUrl, api.token, api.device)) {
        rethrow;
      }
      return api.voicePass(id);
    }
  }
}
