import 'dart:convert';

import 'package:crypto/crypto.dart' show sha256;
import 'package:cryptography/cryptography.dart'
    show AesGcm, SecretBox, SecretKey;
import 'package:shared_preferences/shared_preferences.dart';

/// Store the prepared request, including the original ciphertext and upload
/// IDs, never the source files or a decrypted copy of an encrypted DM.
/// The extra envelope binds records to this server, session and channel.
/// It isn't a substitute for protecting the local session credentials.
class MessageOutbox {
  MessageOutbox(this.prefs);
  final SharedPreferences? prefs;
  static const _prefix = 'outbox.v1.';
  static const _ttl = Duration(hours: 24);
  static final _aes = AesGcm.with256bits();
  static int _generation = 0;
  final _busy = <String>{};
  Set<String>? _records;
  int _version = _generation;

  Set<String> get _keys {
    if (_version != _generation) {
      _records = null;
      _version = _generation;
    }
    return _records ??=
        prefs?.getKeys().where((k) => k.startsWith(_prefix)).toSet() ?? {};
  }

  bool get empty => _keys.isEmpty;
  bool contains(String scope, String tag) =>
      _keys.any((k) => k.startsWith(scope) && k.endsWith('.$tag'));

  static void clear(SharedPreferences prefs) {
    _generation++;
    for (final key in prefs.getKeys().where((k) => k.startsWith(_prefix))) {
      prefs.remove(key).catchError((Object _) => false);
    }
  }

  static String scope(String base, String session, String channel) =>
      '$_prefix${sha256.convert(utf8.encode(jsonEncode([base, session, channel])))}.';
  static SecretKey _key(String session) =>
      SecretKey(sha256.convert(utf8.encode('message-outbox:$session')).bytes);
  static bool _expired(String storageKey) {
    final at =
        int.tryParse(storageKey.split('.').reversed.elementAtOrNull(1) ?? '') ??
        0;
    final age = DateTime.now().millisecondsSinceEpoch - at;
    return age < 0 || age > _ttl.inMilliseconds;
  }

  void forget(String scope, String tag) {
    for (final key
        in _keys
            .where((k) => k.startsWith(scope) && k.endsWith('.$tag'))
            .toList()) {
      _keys.remove(key);
      prefs!.remove(key).catchError((Object _) => false);
    }
  }

  Future<void> save(
    String scope,
    String session,
    Map<String, dynamic> body,
  ) async {
    final p = prefs;
    if (p == null) return;
    final generation = _generation;
    final tag = body['sendTag'] as String;
    final key = '$scope${DateTime.now().millisecondsSinceEpoch}.$tag';
    try {
      final box = await _aes.encrypt(
        utf8.encode(jsonEncode(body)),
        secretKey: _key(session),
        aad: utf8.encode(key),
      );
      if (generation != _generation) return;
      final keys = _keys.toList();
      for (final k in keys.where(_expired)) {
        _keys.remove(k);
        p.remove(k).catchError((Object _) => false);
      }
      if (_keys.length >= 64 || contains(scope, tag)) return;
      _keys.add(key);
      await p.setString(key, base64Encode(box.concatenation()));
    } catch (_) {
      // A full device or unavailable preferences must not block sending.
    }
  }

  bool begin(String scope, String tag) => _busy.add('$scope$tag');
  void end(String scope, String tag) => _busy.remove('$scope$tag');

  Future<void> resume(
    String scope,
    String session,
    bool Function() current,
    Future<bool> Function(Map<String, dynamic>) send,
  ) async {
    if (prefs == null || !_busy.add(scope)) return;
    final generation = _generation;
    try {
      for (final key
          in _keys.where((k) => k.startsWith(scope)).toList()..sort()) {
        if (!current() || generation != _generation) break;
        final tag = key.split('.').last;
        if (!begin(scope, tag)) continue;
        try {
          late Map<String, dynamic> body;
          try {
            if (_expired(key)) throw const FormatException();
            final box = SecretBox.fromConcatenation(
              base64Decode(prefs!.getString(key)!),
              nonceLength: 12,
              macLength: 16,
            );
            final bytes = await _aes.decrypt(
              box,
              secretKey: _key(session),
              aad: utf8.encode(key),
            );
            body = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
            if (body['sendTag'] != tag) throw const FormatException();
          } catch (_) {
            forget(scope, tag);
            continue;
          }
          if (!current() || generation != _generation) break;
          if (!prefs!.containsKey(key)) continue;
          if (!await send(body)) break;
          forget(scope, tag);
        } finally {
          end(scope, tag);
        }
      }
    } finally {
      _busy.remove(scope);
    }
  }
}
