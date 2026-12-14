import 'dart:async';

/// Single-use passes, including requests still in flight when a room is picked.
class VoicePassCache<T extends Object> {
  final _entries = <String, (Future<T>, DateTime)>{};
  static const _ttl = Duration(minutes: 10);
  String? _session;

  void drop(String id) => _entries.remove(id);

  void _selectSession(String? session) {
    if (_session == session) return;
    _entries.clear();
    _session = session;
  }

  /// Any room can warm the shared voice endpoint. Keep fetching the others
  /// without holding up preparation for a slow or inaccessible room.
  Future<T?> warm(String? session, Iterable<String> ids, Future<T> Function(String) fetch) {
    _selectSession(session);
    final now = DateTime.now();
    _entries.removeWhere((_, entry) => now.difference(entry.$2) >= _ttl);
    final first = Completer<T?>();
    var remaining = 0;
    for (final id in ids) {
      remaining++;
      final (request, _) = _entries[id] ??= (Future.sync(() => fetch(id)), now);
      request
          .then(
            (pass) {
              if (!first.isCompleted && identical(_entries[id]?.$1, request)) first.complete(pass);
            },
            onError: (Object _) {
              if (identical(_entries[id]?.$1, request)) drop(id);
            },
          )
          .whenComplete(() {
            if (--remaining == 0 && !first.isCompleted) first.complete(null);
          });
    }
    if (remaining == 0) first.complete(null);
    return first.future;
  }

  Future<T> take(String? session, String id, Future<T> Function(String) fetch, {bool Function()? canRetry}) async {
    _selectSession(session);
    final saved = _entries.remove(id);
    if (saved != null && DateTime.now().difference(saved.$2) < _ttl) {
      try {
        return await saved.$1;
      } catch (_) {
        // A speculative request failed. Give the actual join its normal attempt.
        if (_session != session || canRetry?.call() == false) rethrow;
      }
    }
    return fetch(id);
  }
}
