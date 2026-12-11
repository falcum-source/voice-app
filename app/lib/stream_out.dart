// Streaming your phone's screen to Twitch, YouTube or another site that takes RTMP (Android for now), straight from
// the phone: Destinova's server isn't involved and the stream key never leaves the phone (it's kept in the app's own
// settings). The native side is StreamService.kt and StreamSound.kt: the screen, the phone's sound (the game, and
// friends in the call in game audio mode) and your voice.
//
// It uses Android's screen recording, which only one thing can use at a time, so it can't run while you share your
// screen in a call (and the other way round).
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'audio_mode.dart' show isAndroid;

/// Where to stream to.
enum StreamSite {
  twitch('Twitch', 'rtmp://live.twitch.tv/app'),
  youtube('YouTube', 'rtmps://a.rtmps.youtube.com:443/live2'),
  other('your server', '');

  const StreamSite(this.label, this.server);
  final String label;

  /// The site's RTMP address, without the stream key ('' for [other]: you type it).
  final String server;
}

/// How the stream is sent: size, frames per second and the most it sends (it sends less on slow internet).
enum StreamQuality {
  p720('720p, 30 fps', 1280, 720, 30, 3500000),
  p720fps60('720p, 60 fps', 1280, 720, 60, 4500000),
  p1080('1080p, 30 fps', 1920, 1080, 30, 6000000);

  const StreamQuality(this.label, this.width, this.height, this.fps, this.bitrate);
  final String label;
  final int width, height, fps, bitrate;
}

class StreamOut extends ChangeNotifier {
  StreamOut._() {
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'state') return;
      final map = Map<String, Object?>.from(call.arguments as Map);
      final next = map['state'] as String? ?? 'off';
      if (next == 'off') {
        error = map['error'] as String?;
        since = null;
        bitrate = null;
      } else {
        if (next == 'live' && state != 'live') since ??= DateTime.now();
        if (map['bitrate'] case final num b) bitrate = b.toInt();
      }
      state = next;
      notifyListeners();
    });
  }

  static final instance = StreamOut._();
  static const _channel = MethodChannel('destinova/stream');

  /// Only in the Android app for now.
  static bool get available => isAndroid;

  /// 'off', 'starting' (Android's prompt), 'connecting', 'live' or 'reconnecting'.
  String state = 'off';
  bool get on => state != 'off';

  /// Why the last stream stopped by itself (a wrong key, the connection lost); null when you stopped it.
  String? error;

  /// When it went live, and what it sends now (bits per second).
  DateTime? since;
  int? bitrate;

  /// Where the stream goes (for the page and the notification).
  StreamSite site = StreamSite.twitch;

  // Saved on the phone only.
  static const _siteKey = 'streamOut.site', _qualityKey = 'streamOut.quality', _micKey = 'streamOut.mic';
  static String _keyKey(StreamSite s) => 'streamOut.key.${s.name}';
  static const _serverKey = 'streamOut.server';

  StreamQuality quality = StreamQuality.p720;
  bool mic = true;
  final keys = <StreamSite, String>{};
  String server = '';
  bool _loaded = false;

  Future<void> load() async {
    if (_loaded) return;
    final prefs = await SharedPreferences.getInstance();
    site = StreamSite.values.asNameMap()[prefs.getString(_siteKey)] ?? StreamSite.twitch;
    quality = StreamQuality.values.asNameMap()[prefs.getString(_qualityKey)] ?? StreamQuality.p720;
    mic = prefs.getBool(_micKey) ?? true;
    for (final s in StreamSite.values) {
      keys[s] = prefs.getString(_keyKey(s)) ?? '';
    }
    server = prefs.getString(_serverKey) ?? '';
    _loaded = true;
    // A stream may still be running from before (the page was closed and opened again).
    try {
      if (await _channel.invokeMethod<bool>('streaming') == true && state == 'off') state = 'live';
    } catch (_) {}
    notifyListeners();
  }

  Future<void> save({StreamSite? site, StreamQuality? quality, String? key, String? server}) async {
    final prefs = await SharedPreferences.getInstance();
    if (site != null) {
      this.site = site;
      await prefs.setString(_siteKey, site.name);
    }
    if (quality != null) {
      this.quality = quality;
      await prefs.setString(_qualityKey, quality.name);
    }
    if (key != null) {
      keys[this.site] = key.trim();
      await prefs.setString(_keyKey(this.site), key.trim());
    }
    if (server != null) {
      this.server = server.trim();
      await prefs.setString(_serverKey, server.trim());
    }
    notifyListeners();
  }

  /// Your voice on the stream (while streaming too).
  Future<void> setMic(bool on) async {
    mic = on;
    notifyListeners();
    await (await SharedPreferences.getInstance()).setBool(_micKey, on);
    try {
      await _channel.invokeMethod('mic', on);
    } catch (_) {}
  }

  /// The full address the stream goes to, or null when something is missing.
  String? get address {
    final key = keys[site]?.trim() ?? '';
    final base = site == StreamSite.other ? server.trim() : site.server;
    if (base.isEmpty || !RegExp(r'^rtmps?://', caseSensitive: false).hasMatch(base)) return null;
    if (key.isEmpty) return site == StreamSite.other ? base : null;
    return '${base.replaceAll(RegExp(r'/+$'), '')}/$key';
  }

  /// Starts streaming: Android asks first. Null when it started, else what to tell the person.
  Future<String?> start() async {
    if (on) return null;
    final url = address;
    if (url == null) {
      return site == StreamSite.other ? 'Type the server’s rtmp:// address first.' : 'Paste your stream key first.';
    }
    // Your voice and the phone's sound both need the microphone permission.
    if (!(await Permission.microphone.request()).isGranted) {
      return 'Destinova needs the microphone permission for the stream’s sound.';
    }
    error = null;
    state = 'starting';
    notifyListeners();
    try {
      final answer = await _channel.invokeMethod<String>('start', {
        'url': url,
        'where': site.label,
        'width': quality.width,
        'height': quality.height,
        'fps': quality.fps,
        'bitrate': quality.bitrate,
        'mic': mic,
      });
      if (answer == 'started') {
        if (state == 'starting') state = 'connecting';
        notifyListeners();
        return null;
      }
      if (state == 'starting') state = 'off';
      notifyListeners();
      if (answer == 'declined') return null;
      if (answer == 'busy') return 'A stream is already starting.';
      return 'The stream didn’t start: ${answer?.replaceFirst('error: ', '') ?? 'no answer'}';
    } catch (e) {
      if (state == 'starting') state = 'off';
      notifyListeners();
      return 'The stream didn’t start: $e';
    }
  }

  Future<void> stop() async {
    try {
      await _channel.invokeMethod('stop');
    } catch (_) {}
  }
}
