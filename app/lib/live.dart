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
  Timer? _reconnect;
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
    _client?.close();
    _client = null;
    final run = ++_run;
    scheduleMicrotask(() => _loop(run));
  }

  Future<void> _loop(int run) async {
    var told = false;
    while (run == _run && _followed.isNotEmpty) {
      announced = told;
      // Changing channels can restart this wait while a previous fetch is still running.
      final refreshes = [
        for (final entry in _followed.entries.toList())
          if (entry.value.mark == null && entry.value.retry == null)
            entry.value.pending ??= _refresh(entry.key, entry.value),
      ];
      announced = false;
      await Future.wait(refreshes);
      if (run != _run) return;
      final want = {
        for (final entry in _followed.entries)
          if (entry.value.mark != null) entry.key: entry.value.mark!,
      };
      if (want.isEmpty) return; // Failed fetches have their own retry timers.
      final client = _client = api.newClient();
      try {
        final marks = await api.live(want, client);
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
      } finally {
        client.close();
        if (identical(_client, client)) _client = null;
      }
    }
  }

  Duration _backoff(int failures) => Duration(seconds: min(15, 2 * failures));

  Future<void> _refresh(String key, _Followed followed) async {
    String? mark;
    try {
      mark = await Future.sync(followed.refresh);
    } catch (_) {}
    followed.pending = null;
    if (!identical(_followed[key], followed)) return;
    if (followed.retryAfterPending) {
      followed.retryAfterPending = false;
      retry(key);
      return;
    }
    followed.mark = mark;
    if (mark != null) {
      followed.failures = 0;
      return;
    }
    // A healthy long poll for the other keys can last 25 seconds. Wake it as
    // soon as this key is ready to try again, even if nothing else changed.
    followed.retry = Timer(_backoff(++followed.failures), () => retry(key));
  }
}
