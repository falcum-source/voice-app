import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// Retain only a revocation identifier, never the old bearer credential.
/// Each entry stays bound to its original server, even after account changes.
class PendingLogout {
  PendingLogout(this.prefs);
  final SharedPreferences prefs;
  static const prefix = 'logout.pending.';
  Timer? _timer;
  bool _running = false;
  int _delayMinutes = 1;

  Future<void> remember(String server, String token) async {
    final digest = sha256.convert(utf8.encode(token)).toString();
    if (!await prefs.setString('$prefix$digest', server)) throw StateError('Could not queue logout');
    _delayMinutes = 1;
    unawaited(retry());
  }

  Future<void> retry() async {
    if (_running) return;
    _running = true;
    _timer?.cancel();
    try {
      for (final key in prefs.getKeys().where((k) => k.startsWith(prefix))) {
        final server = prefs.getString(key);
        if (server == null) continue;
        final client = http.Client();
        try {
          final uri = Uri.parse('${server.replaceFirst(RegExp(r'/$'), '')}/api/logout-pending');
          final request = http.Request('POST', uri)
            ..followRedirects = false
            ..headers['content-type'] = 'application/json'
            ..body = jsonEncode({'digest': key.substring(prefix.length)});
          final response = await client
              .send(request)
              .then(http.Response.fromStream)
              .timeout(const Duration(seconds: 10));
          if (response.statusCode == 204) await prefs.remove(key);
        } catch (_) {
          // Offline or an older server. Try again without blocking sign-in.
        } finally {
          client.close();
        }
      }
    } finally {
      _running = false;
      if (prefs.getKeys().any((k) => k.startsWith(prefix))) {
        _timer = Timer(Duration(minutes: _delayMinutes), retry);
        if (_delayMinutes < 32) _delayMinutes *= 2;
      }
    }
  }
}
