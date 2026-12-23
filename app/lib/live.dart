// Keeps what's open up to date with one waiting request to the server for all of it: calls ringing for you, the
// open server and the open channel. The website's host only lets a few requests through at once, and a waiting
// request for each of them (three per open app) filled those up, so everything else queued for up to 25 seconds.
import 'dart:async';
import 'dart:math';

import 'package:http/http.dart' as http;

import 'core/core.dart';
import 'api.dart';

class _Followed {
  _Followed(this.refresh, this.mark);

  /// Fetches the thing again and gives its new mark (null if it can't be followed now).
  final Future<String?> Function() refresh;
  String? mark;
  Future<void>? pending;
  bool retryAfterPending = false;

  /// The wait went on without this refresh: it starts again with it once it's done.
  bool late = false;
  Timer? retry;
  int failures = 0;
}

class LiveWatch {
  LiveWatch(this.api);
  final Api api;

  /// True while the app is away on a phone (in the background, e.g. in a call or on Android): then a wait that ends
  /// with nothing changed only fetches the calls again (which also catches a call left by a crash), not the open
  /// server and chat too. A fetch every 25 s of everything kept the phone's radio awake. Changes still come at once.
  static bool Function() away = () => false;

  /// True for a refresh that runs because the server just said the thing changed, false for the first one, a retry and
  /// the ones after a quiet wait. Only while the refresh starts.
  bool announced = false;

  final _followed = <String, _Followed>{};
  http.Client? _client;

  // Set while [_client] is only kept for the next wait, which then needs no new connection to the server: what it
  // belongs to (see Api.keepsConnection), and when it last answered.
  (Object, DateTime)? _kept;
  Timer? _reconnect;
  Timer? _held; // see [_soon]
  int _failures = 0;
  int _run = 0;

  /// Follows [key] ('calls', `group:ID` or `channel:ID`): [refresh] runs now, and again each time it changes on
  /// the server (and at least every 25 seconds, which also catches what isn't announced, like a call left by a crash).
  void follow(String key, Future<String?> Function() refresh) {
    followFrom(key, null, refresh);
  }

  /// A request that opened a server already returned its mark. Start waiting
  /// from there so we don't immediately fetch the entire server a second time.
  void followFrom(String key, String? mark, Future<String?> Function() refresh) {
    _followed[key]?.retry?.cancel();
    _followed[key] = _Followed(refresh, mark);
    _restart();
  }

  /// Try a failed request now, for example when someone taps Retry.
  void retry(String key) {
    final followed = _followed[key];
    if (followed == null) return;
    if (_retry(followed)) _restart();
  }

  /// Resume all open views together after a network change, even if a retry timer was still pending.
  void reconnect() {
    if (_followed.isEmpty) return;
    _failures = 0;
    for (final followed in _followed.values) {
      _retry(followed);
    }
    _restart();
  }

  bool _retry(_Followed followed) {
    // Resuming can close the old socket before its refresh has completed.
    // Coalesce resume events and refresh once the old request settles.
    if (followed.pending != null) {
      followed.retryAfterPending = true;
      return false;
    }
    followed.retry?.cancel();
    followed.retry = null;
    followed.mark = null;
    return true;
  }

  void unfollow(String key) {
    final removed = _followed.remove(key);
    if (removed == null) return;
    removed.retry?.cancel();
    _restart();
  }

  void stop() {
    for (final followed in _followed.values) {
      followed.retry?.cancel();
    }
    _followed.clear();
    _failures = 0;
    _restart();
  }

  // The keys changed: the waiting request is dropped (so it frees its place at once) and a new one starts.
  void _restart() {
    _reconnect?.cancel();
    _reconnect = null;
    _held?.cancel(); // a new loop takes over from the one held up
    _drop(_client);
    final run = ++_run;
    scheduleMicrotask(() => _loop(run));
  }

  void _drop(http.Client? client) {
    client?.close();
    if (!identical(_client, client)) return;
    _client = null;
    _kept = null;
  }

  /// Waits for a change, over the connection of the last wait when that has just answered.
  Future<Map<String, String?>> _wait(Map<String, String> want, int run) async {
    final kept = _kept;
    final again = kept != null && kept.$1 == api.keepsConnection &&
        DateTime.now().difference(kept.$2).abs() < const Duration(seconds: 10);
    if (!again) _drop(_client);
    _kept = null;
    final client = _client ??= api.newClient();
    final took = Stopwatch()..start();
    try {
      final marks = await api.live(want, client);
      final belongs = api.keepsConnection;
      if (run == _run && belongs != null) {
        _kept = (belongs, DateTime.now());
      } else {
        _drop(client);
      }
      return marks;
    } catch (error) {
      _drop(client);
      // The kept connection turned out to be gone (that shows at once): a new one, as if there had been none.
      if (again && run == _run && error is ApiException && error.connectionFailed && took.elapsed < const Duration(seconds: 1)) {
        return _wait(want, run);
      }
      rethrow;
    }
  }

  Future<void> _loop(int run) async {
    var told = false;
    while (run == _run && _followed.isNotEmpty) {
      announced = told;
      // Changing channels can restart this wait while a previous fetch is still running.
      final refreshes = [
        for (final entry in _followed.entries.toList())
          if (entry.value.mark == null && entry.value.retry == null && !entry.value.late)
            entry.value.pending ??= _refresh(entry.key, entry.value),
      ];
      announced = false;
      await _soon(refreshes);
      if (run != _run) return;
      for (final followed in _followed.values) {
        if (followed.pending != null) followed.late = true;
      }
      final want = {
        for (final entry in _followed.entries)
          if (entry.value.mark != null) entry.key: entry.value.mark!,
      };
      if (want.isEmpty) return; // Failed fetches have their own retry timers, late ones start the wait themselves.
      try {
        final marks = await _wait(want, run);
        if (run != _run) return;
        _failures = 0;
        // A quiet long poll refreshes everything, or just calls in the background.
        final keys = want.keys.toList();
        told = keys.any((key) => marks[key] != want[key]);
        final background = away();
        final refresh = CoreOp.refresh.numbers([
          background ? 1 : 0,
          for (final key in keys) marks[key] != want[key] ? 1 : (key == 'calls' ? 2 : 0),
        ]);
        if (refresh != null) {
          for (final i in refresh) {
            _followed[keys[i]]?.mark = null;
          }
        } else {
          final changed = keys.where((key) => marks[key] != want[key]).toList();
          final quiet = background ? keys.where((k) => k == 'calls') : keys;
          for (final key in changed.isEmpty ? quiet : changed) {
            _followed[key]?.mark = null;
          }
        }
      } catch (error) {
        if (run != _run) return;
        // Some networks drop the waiting request even though short reads still work. Catch up with
        // those reads on the existing retry timer, then wait again from the new marks.
        final dropped = error is ApiException && (error.connectionFailed || const {408, 502, 504}.contains(error.status));
        _reconnect = Timer(_backoff(++_failures), () {
          if (dropped) {
            final background = away();
            for (final key in want.keys) {
              if (!background || key == 'calls') _followed[key]?.mark = null;
            }
          }
          _restart();
        });
        return;
      }
    }
  }

  /// How long the next wait is held up for refreshes still on their way.
  static const _patience = Duration(milliseconds: 500);

  /// Until all of [refreshes] are done, or [_patience] is over: one that hangs (each may take up to 40 seconds) mustn't
  /// keep what the others follow from being told of anything new, like messages in the open chat.
  Future<void> _soon(List<Future<void>> refreshes) async {
    if (refreshes.isEmpty) return;
    final done = Completer<void>();
    void go() {
      if (!done.isCompleted) done.complete();
    }

    final timer = _held = Timer(_patience, go);
    unawaited(Future.wait(refreshes).then((_) => go()));
    await done.future;
    timer.cancel();
  }

  Duration _backoff(int failures) => Duration(seconds: min(15, 2 * failures));

  Future<void> _refresh(String key, _Followed followed) async {
    String? mark;
    try {
      mark = await Future.sync(followed.refresh);
    } catch (_) {}
    followed.pending = null;
    final late = followed.late;
    followed.late = false;
    if (!identical(_followed[key], followed)) return;
    if (followed.retryAfterPending) {
      followed.retryAfterPending = false;
      retry(key);
      return;
    }
    followed.mark = mark;
    if (mark != null) {
      followed.failures = 0;
      if (late) _restart();
      return;
    }
    // A healthy long poll for the other keys can last 25 seconds. Wake it as
    // soon as this key is ready to try again, even if nothing else changed.
    followed.retry = Timer(_backoff(++followed.failures), () => retry(key));
  }
}
