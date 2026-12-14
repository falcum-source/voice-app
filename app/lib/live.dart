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
}

class LiveWatch {
  LiveWatch(this.api);
  final Api api;

  /// True while the app is away on a phone (in the background, e.g. in a call or on Android): then a wait that ends
  /// with nothing changed only fetches the calls again (which also catches a call left by a crash), not the open
  /// server and chat too. A fetch every 25 s of everything kept the phone's radio awake. Changes still come at once.
  static bool Function() away = () => false;

  final _followed = <String, _Followed>{};
  http.Client? _client;
  int _run = 0;

  /// Follows [key] ('calls', `group:ID` or `channel:ID`): [refresh] runs now, and again each time it changes on
  /// the server (and at least every 25 seconds, which also catches what isn't announced, like a call left by a crash).
  void follow(String key, Future<String?> Function() refresh) {
    followFrom(key, null, refresh);
  }

  /// A request that opened a server already returned its mark. Start waiting
  /// from there so we don't immediately fetch the entire server a second time.
  void followFrom(String key, String? mark, Future<String?> Function() refresh) {
    _followed[key] = _Followed(refresh, mark);
    _restart();
  }

  void unfollow(String key) {
    if (_followed.remove(key) != null) _restart();
  }

  void stop() {
    _followed.clear();
    _restart();
  }

  // The keys changed: the waiting request is dropped (so it frees its place at once) and a new one starts.
  void _restart() {
    _client?.close();
    _client = null;
    final run = ++_run;
    scheduleMicrotask(() => _loop(run));
  }

  Future<void> _loop(int run) async {
    var failures = 0;
    while (run == _run && _followed.isNotEmpty) {
      // Everything without a current mark is fetched first (all at once).
      await Future.wait([
        for (final entry in _followed.entries.toList())
          // Switching channels restarts the poll, but the same subscription
          // can still be fetching its first page (e.g. calls or the server).
          if (entry.value.mark == null) entry.value.pending ??= _refresh(entry.value),
      ]);
      if (run != _run) return;
      final want = {
        for (final entry in _followed.entries)
          if (entry.value.mark != null) entry.key: entry.value.mark!,
      };
      if (want.isEmpty) {
        // Nothing could be fetched (offline?): try again shortly.
        failures++;
        await Future<void>.delayed(Duration(seconds: min(15, 2 * failures)));
        continue;
      }
      final client = _client = http.Client();
      try {
        final marks = await api.live(want, client);
        if (run != _run) return;
        failures = 0;
        // A quiet long poll refreshes everything, or just calls in the background.
        final keys = want.keys.toList();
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
      } on ApiException {
        if (run != _run) return;
        failures++;
        await Future<void>.delayed(Duration(seconds: min(15, 2 * failures)));
      } finally {
        client.close();
        if (identical(_client, client)) _client = null;
      }
    }
  }

  Future<void> _refresh(_Followed followed) async {
    try {
      // Replaced subscriptions have their own _Followed instance.
      followed.mark = await Future.sync(followed.refresh);
    } catch (_) {
      followed.mark = null;
    } finally {
      followed.pending = null;
    }
  }
}
