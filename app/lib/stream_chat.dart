import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'twitch_sign_in.dart';

/// Fractions of the encoded scene. Type size is in pixels at 1080p.
class StreamChat {
  static const key = 'streamOut.chat';
  static const fonts = ['Sans', 'Serif', 'Mono'];
  bool enabled = true, automatic = true, shadow = true, names = true, sources = false, commands = false, animate = true;
  String twitch = '', youtube = '';
  double x = .025, y = .59, width = .34, height = .35;
  int size = 32, count = 6, seconds = 0, font = 0, weight = 5, background = 0;

  void fit() {
    x = x.clamp(0.0, 1 - width);
    y = y.clamp(0.0, 1 - height);
  }

  Map<String, Object> get feed => {
    'twitch': twitch.trim(),
    'youtube': youtube.trim(),
    'count': count,
    'seconds': seconds,
    'commands': commands,
  };

  Map<String, Object> get style => {
    'x': x,
    'y': y,
    'width': width,
    'height': height,
    'size': size,
    'font': font,
    'weight': weight,
    'shadow': shadow,
    'background': background,
    'names': names,
    'sources': sources,
    'animate': animate,
  };

  // Never save the resolved profile as a manual override. Re-read it at each broadcast
  // so switching accounts, changing a handle or unlinking takes effect immediately.
  static Future<MyChannels?> linkedChannels(Api api) async {
    try {
      final profile = await api.myChannels().timeout(const Duration(seconds: 3));
      final account = TwitchAccount.instance;
      await account.load();
      return MyChannels(twitch: profile.twitch ?? (account.signedIn ? account.login : null), youtube: profile.youtube);
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, Object>?> open(Api api) async {
    if (!enabled) return null;
    final options = feed;
    if (automatic) {
      final linked = await linkedChannels(api);
      if (linked == null || (linked.twitch == null && linked.youtube == null)) return null;
      options['twitch'] = linked.twitch ?? '';
      options['youtube'] = linked.youtube ?? '';
    }
    final String ticket;
    try {
      final request = api.openStreamChat(options);
      ticket = automatic ? await request.timeout(const Duration(seconds: 3)) : await request;
    } catch (_) {
      // An unavailable optional relay shouldn't prevent a normal stream from starting.
      if (automatic) return null;
      rethrow;
    }
    return {...style, 'ticket': ticket, 'url': api.page('/api/stream-chat').toString()};
  }

  Future<void> save() async {
    await (await SharedPreferences.getInstance()).setString(
      key,
      jsonEncode({...feed, ...style, 'enabled': enabled, 'automatic': automatic}),
    );
  }

  static Future<StreamChat> load() async {
    final raw = (await SharedPreferences.getInstance()).getString(key);
    if (raw == null) return StreamChat();
    try {
      final data = jsonDecode(raw) as Map;
      int number(String k, int low, int high) => (data[k] as int).clamp(low, high);
      return StreamChat()
        ..enabled = data['enabled'] == true
        // Existing saved layouts used explicit channels.
        ..automatic = data['automatic'] == true
        ..twitch = data['twitch'] as String
        ..youtube = data['youtube'] as String
        ..width = (data['width'] as num).toDouble().clamp(.2, .95)
        ..height = (data['height'] as num).toDouble().clamp(.15, .95)
        ..x = (data['x'] as num).toDouble()
        ..y = (data['y'] as num).toDouble()
        ..fit()
        ..size = number('size', 18, 60)
        ..font = number('font', 0, 2)
        ..weight = number('weight', 4, 9)
        ..background = number('background', 0, 100)
        ..count = number('count', 1, 15)
        ..seconds = number('seconds', 0, 300)
        ..names = data['names'] == true
        ..sources = data['sources'] == true
        ..commands = data['commands'] == true
        ..animate = data['animate'] == true
        ..shadow = data['shadow'] == true;
    } catch (_) {
      return StreamChat();
    }
  }

  // Read only known settings. Never navigate to, persist or execute an imported page.
  static StreamChat? fromLink(String input) {
    final uri = Uri.tryParse(input.trim());
    if (uri == null || uri.host != 'chat.johnnycyan.com' || !const ['/v2', '/v2/'].contains(uri.path)) return null;
    final q = uri.queryParameters;
    if ((q['channel'] ?? '').isEmpty && (q['yt'] ?? '').isEmpty) return null;
    int value(String key, int fallback) => int.tryParse(q[key] ?? '') ?? fallback;
    return StreamChat()
      ..automatic = false
      ..twitch = q['channel'] ?? ''
      ..youtube = q['yt'] ?? ''
      ..size = (14 + 6 * value('size', 3)).clamp(18, 60)
      ..weight = value('weight', 5).clamp(4, 9)
      ..font = value('font', 0).clamp(0, 2)
      ..shadow = value('shadow', 1) > 0
      ..animate = q['animate'] != 'false';
  }
}
