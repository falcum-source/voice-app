import 'dart:async';

import 'api.dart';

/// Share an in-flight warm-up with a join. Removing the entry before awaiting
/// consumes it exactly once. A late response cannot refill an invalidated room.
class VoicePassCache {
  VoicePassCache({DateTime Function()? now}) : _now = now ?? DateTime.now;

  final DateTime Function() _now;
  static const _ttl = Duration(minutes: 10);
  final _entries = <String, (Future<VoicePass>, DateTime)>{};
  (String, String?, String)? _session;

  void _scope(Api api) {
    final session = (api.baseUrl, api.token, api.device);
    if (session != _session) {
      _entries.clear();
      _session = session;
    }
  }

  void clear() {
    _entries.clear();
    _session = null;
  }

  void drop(String id) => _entries.remove(id);

  Future<VoicePass?> warm(Api api, Iterable<String> rooms) async {
    _scope(api);
    final session = _session;
    // Prune other rooms during background preparation. A join only needs
    // to check the pass for the selected room.
    final now = _now();
    _entries.removeWhere((_, entry) => now.difference(entry.$2) >= _ttl);
    final ids = rooms.toSet();
    if (ids.isEmpty) return null;
    // All rooms share the voice endpoint. Prepare it as soon as one pass
    // arrives, leaving the other requests available for their own joins.
    final first = Completer<VoicePass?>();
    var remaining = ids.length;
    for (final id in ids) {
      final entry = _entries.putIfAbsent(id, () => (Future.sync(() => api.voicePass(id)), now));
      entry.$1
          .then(
            (pass) {
              if (!first.isCompleted && _entries[id] == entry) first.complete(pass);
            },
            onError: (Object _) {
              if (_entries[id] == entry) drop(id);
            },
          )
          .whenComplete(() {
            if (--remaining == 0 && !first.isCompleted) first.complete(null);
          });
    }
    final ready = await first.future;
    if (_session != session || session != (api.baseUrl, api.token, api.device)) {
      return null;
    }
    return ready;
  }

  Future<VoicePass> take(Api api, String id, {bool Function()? canRetry}) async {
    _scope(api);
    final entry = _entries.remove(id);
    if (entry == null || _now().difference(entry.$2) >= _ttl) return api.voicePass(id);
    final session = _session;
    try {
      return await entry.$1;
    } catch (_) {
      // A speculative request may have started while offline. Retain the
      // normal join attempt, but never retry under a different account.
      if (_session != session || session != (api.baseUrl, api.token, api.device) || canRetry?.call() == false) {
        rethrow;
      }
      return api.voicePass(id);
    }
  }
}
