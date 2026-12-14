// Signing in with Twitch on the phone (iPhone, Settings → Stream to Twitch or YouTube): the stream key comes from
// Twitch, so nobody has to copy it, and the stream's alerts (follows, subs, bits, raids) come straight from Twitch
// (EventSub, in the screen extension: StreamAlerts in ios/Broadcast/SampleHandler.swift).
//
// Twitch's implicit sign-in for a public app (no secret): iOS's sign-in sheet opens Twitch, which sends the browser
// back to <server>/twitch-auth (server/app.mjs) with the sign-in in the address; that page hands it to the app. Kept
// on the phone only.
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'state.dart' show builtInServer;

class TwitchAccount extends ChangeNotifier {
  TwitchAccount._();
  static final instance = TwitchAccount._();

  static const _channel = MethodChannel('destinova/stream');
  static const _prefix = 'streamOut.twitch.';

  /// Destinova's Twitch app (dev.twitch.tv): a public one, with both sites' /twitch-auth as return addresses.
  static const clientId = 'aa7056ogpckirlx59s1rrotp6vl7ze';
  static String get _redirect => '${builtInServer.replaceAll(RegExp(r'/+$'), '')}/twitch-auth';

  // What the stream key and the alerts need.
  static const _scopes = [
    'channel:read:stream_key',
    'moderator:read:followers',
    'channel:read:subscriptions',
    'bits:read',
    'user:read:chat',
  ];

  String? token, userId, login, name;
  bool chatAccess = false;
  bool _loaded = false;

  bool get signedIn => token != null && userId != null;

  Future<void> load() async {
    if (_loaded) return;
    final prefs = await SharedPreferences.getInstance();
    token = prefs.getString('${_prefix}token');
    userId = prefs.getString('${_prefix}id');
    login = prefs.getString('${_prefix}login');
    name = prefs.getString('${_prefix}name');
    chatAccess = prefs.getBool('${_prefix}chat') ?? false;
    _loaded = true;
    notifyListeners();
  }

  Map<String, String> get _headers => {'Client-Id': clientId, 'Authorization': 'Bearer $token'};

  /// Signs in and fetches the stream key. Null when it worked (or was cancelled), else what to tell the person.
  Future<String?> signIn({required Future<void> Function(String key) gotKey}) async {
    final random = math.Random.secure();
    final state = List.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
    final url = Uri.https('id.twitch.tv', '/oauth2/authorize', {
      'client_id': clientId,
      'redirect_uri': _redirect,
      'response_type': 'token',
      'scope': _scopes.join(' '),
      'state': state,
      'force_verify': 'true',
    });
    final String? back;
    try {
      back = await _channel.invokeMethod<String>('webAuth', {'url': '$url', 'scheme': 'destinova-twitch'});
    } catch (e) {
      return 'Twitch’s sign-in didn’t open: $e';
    }
    if (back == null) return null; // cancelled
    final answer = Uri.parse(back).queryParameters;
    if (answer['error'] != null) {
      return answer['error'] == 'access_denied' ? null : 'Twitch said: ${answer['error_description'] ?? answer['error']}';
    }
    if (answer['state'] != state || (answer['access_token'] ?? '').isEmpty) return 'Twitch’s sign-in didn’t go through.';
    token = answer['access_token'];
    try {
      final me = await http.get(Uri.https('api.twitch.tv', '/helix/users'), headers: _headers);
      if (me.statusCode != 200) return 'Twitch didn’t answer (${me.statusCode}).';
      final user = ((jsonDecode(me.body) as Map)['data'] as List).first as Map;
      userId = '${user['id']}';
      login = '${user['login']}';
      name = '${user['display_name'] ?? user['login']}';
      final keyAnswer = await http.get(
        Uri.https('api.twitch.tv', '/helix/streams/key', {'broadcaster_id': userId}),
        headers: _headers,
      );
      if (keyAnswer.statusCode == 200) {
        final key = '${(((jsonDecode(keyAnswer.body) as Map)['data'] as List).first as Map)['stream_key'] ?? ''}';
        if (key.isNotEmpty) await gotKey(key);
      }
    } catch (e) {
      token = userId = null;
      return 'Twitch didn’t answer: $e';
    }
    final prefs = await SharedPreferences.getInstance();
    chatAccess = true;
    await prefs.setBool('${_prefix}chat', true);
    await prefs.setString('${_prefix}token', token!);
    await prefs.setString('${_prefix}id', userId!);
    await prefs.setString('${_prefix}login', login!);
    await prefs.setString('${_prefix}name', name!);
    notifyListeners();
    return null;
  }

  /// Whether the sign-in still works (Twitch ends them after a while); signs out when it doesn't.
  Future<bool> check() async {
    await load();
    if (!signedIn) return false;
    try {
      final r = await http.get(Uri.https('id.twitch.tv', '/oauth2/validate'), headers: {'Authorization': 'OAuth $token'});
      if (r.statusCode == 401) {
        await _forget();
        return false;
      }
    } catch (_) {
      // Offline: try anyway.
    }
    return true;
  }

  Future<void> signOut() async {
    final old = token;
    await _forget();
    if (old != null) {
      try {
        await http.post(Uri.https('id.twitch.tv', '/oauth2/revoke'), body: {'client_id': clientId, 'token': old});
      } catch (_) {}
    }
  }

  Future<void> _forget() async {
    token = userId = login = name = null;
    final prefs = await SharedPreferences.getInstance();
    for (final k in ['token', 'id', 'login', 'name', 'chat']) {
      await prefs.remove('$_prefix$k');
    }
    notifyListeners();
  }

  /// For the screen extension's alerts.
  Map<String, String>? forAlerts() =>
      signedIn ? {'token': token!, 'clientId': clientId, 'userId': userId!} : null;
}
