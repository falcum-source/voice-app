// Pop-up alerts on a stream from the phone (iPhone): follows, subscribers, members, donations, bits, raids and Super
// Chats on Twitch and YouTube, from Streamlabs. The screen extension listens to Streamlabs itself with the socket token
// and draws each pop-up into the picture (StreamAlerts in ios/Broadcast/SampleHandler.swift), so they show wherever
// the stream goes. Set up in Settings → Stream to Twitch or YouTube → Alerts (ui/stream_alerts_view.dart). Kept on the
// phone only.
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'state.dart' show builtInServer;

/// One kind of alert: its key (as the extension names Streamlabs' events), where it comes from, and its text.
class AlertKind {
  const AlertKind(this.key, this.label, this.text);
  final String key, label;

  /// The default text: {name}, {amount} and {months} are filled in.
  final String text;
}

const alertKinds = [
  AlertKind('follow', 'Twitch: new followers', '{name} just followed!'),
  AlertKind('subscription', 'Twitch: new subscribers', '{name} just subscribed!'),
  AlertKind('bits', 'Twitch: bits', '{name} cheered {amount} bits!'),
  AlertKind('raid', 'Twitch: raids', '{name} is raiding with {amount} viewers!'),
  AlertKind('youtube_follow', 'YouTube: new subscribers', '{name} just subscribed!'),
  AlertKind('youtube_subscription', 'YouTube: new members', '{name} just became a member!'),
  AlertKind('superchat', 'YouTube: Super Chats', '{name} sent a Super Chat of {amount}!'),
  AlertKind('donation', 'Streamlabs: donations', '{name} donated {amount}!'),
];

class StreamAlerts extends ChangeNotifier {
  StreamAlerts._();
  static final instance = StreamAlerts._();

  static const _prefix = 'streamOut.alerts.';
  String token = '';
  final enabled = <String, bool>{};
  final texts = <String, String>{};
  int color = 0xFF9B6BFF;
  int duration = 6;

  /// 'top', 'center' or 'bottom'.
  String position = 'top';
  bool hasPicture = false;
  bool _loaded = false;

  /// Destinova's Streamlabs app; the code it sends back is swapped for the socket token by the server
  /// (server/app.mjs, /streamlabs-auth), which holds the app's secret.
  static const streamlabsClientId = '01a26ee6-5f48-73a1-a4f0-f5e54538bcba';

  /// Signs in with Streamlabs and keeps the socket token. Null when it worked (or was cancelled), else what to say.
  Future<String?> signInWithStreamlabs() async {
    final random = math.Random.secure();
    final state = List.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
    final url = Uri.https('streamlabs.com', '/api/v2.0/authorize', {
      'client_id': streamlabsClientId,
      'redirect_uri': '${builtInServer.replaceAll(RegExp(r'/+$'), '')}/streamlabs-auth',
      'response_type': 'code',
      'scope': 'socket.token',
      'state': state,
    });
    final String? back;
    try {
      back = await const MethodChannel('destinova/stream')
          .invokeMethod<String>('webAuth', {'url': '$url', 'scheme': 'destinova-streamlabs'});
    } catch (e) {
      return 'Streamlabs’ sign-in didn’t open: $e';
    }
    if (back == null) return null;
    final answer = Uri.parse(back).queryParameters;
    if (answer['state'] != state) return 'Streamlabs’ sign-in didn’t go through.';
    switch (answer['error']) {
      case null:
        break;
      case 'access_denied':
        return null;
      case 'not_set_up':
        return 'Signing in with Streamlabs isn’t set up on this server yet. Paste your socket token instead.';
      default:
        return 'Streamlabs’ sign-in didn’t go through (${answer['error']}). Try again, or paste your socket token.';
    }
    final token = answer['socket_token'] ?? '';
    if (token.isEmpty) return 'Streamlabs didn’t send a token.';
    await save(token: token);
    return null;
  }

  Future<File> pictureFile() async => File('${(await getApplicationSupportDirectory()).path}/stream_alert.png');

  Future<void> load() async {
    if (_loaded) return;
    final prefs = await SharedPreferences.getInstance();
    token = prefs.getString('${_prefix}token') ?? '';
    for (final k in alertKinds) {
      enabled[k.key] = prefs.getBool('${_prefix}on.${k.key}') ?? true;
      texts[k.key] = prefs.getString('${_prefix}text.${k.key}') ?? k.text;
    }
    color = prefs.getInt('${_prefix}color') ?? color;
    duration = prefs.getInt('${_prefix}duration') ?? duration;
    position = prefs.getString('${_prefix}position') ?? position;
    hasPicture = (await pictureFile()).existsSync();
    _loaded = true;
    notifyListeners();
  }

  Future<void> save({
    String? token,
    String? kind,
    bool? on,
    String? text,
    int? color,
    int? duration,
    String? position,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    if (token != null) {
      this.token = token.trim();
      await prefs.setString('${_prefix}token', this.token);
    }
    if (kind != null && on != null) {
      enabled[kind] = on;
      await prefs.setBool('${_prefix}on.$kind', on);
    }
    if (kind != null && text != null) {
      texts[kind] = text;
      await prefs.setString('${_prefix}text.$kind', text);
    }
    if (color != null) {
      this.color = color;
      await prefs.setInt('${_prefix}color', color);
    }
    if (duration != null) {
      this.duration = duration;
      await prefs.setInt('${_prefix}duration', duration);
    }
    if (position != null) {
      this.position = position;
      await prefs.setString('${_prefix}position', position);
    }
    notifyListeners();
  }

  /// Sets the pop-up's picture (a logo or emote; null removes it), made small (it's shown at most 150 px high at
  /// 1080p). False when it can't be opened.
  Future<bool> setPicture(String? path) async {
    final file = await pictureFile();
    if (path == null) {
      if (file.existsSync()) await file.delete();
      hasPicture = false;
      notifyListeners();
      return true;
    }
    try {
      final codec = await ui.instantiateImageCodec(await File(path).readAsBytes());
      final frame = await codec.getNextFrame();
      codec.dispose();
      final image = frame.image;
      final scale = math.min(1.0, 300 / math.max(image.width, image.height));
      final w = math.max(1, (image.width * scale).round()), h = math.max(1, (image.height * scale).round());
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder).drawImageRect(
        image,
        ui.Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
        ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
        ui.Paint()..filterQuality = ui.FilterQuality.high,
      );
      image.dispose();
      final picture = recorder.endRecording();
      final small = await picture.toImage(w, h);
      picture.dispose();
      final png = await small.toByteData(format: ui.ImageByteFormat.png);
      small.dispose();
      if (png == null) return false;
      await file.writeAsBytes(png.buffer.asUint8List());
      hasPicture = true;
      notifyListeners();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// What the screen extension needs, with only the alerts that are on. Null when none are.
  Future<Map<String, Object>?> forStream() async {
    await load();
    final on = {
      for (final k in alertKinds)
        if (enabled[k.key] ?? true) k.key: (texts[k.key] ?? k.text).trim().isEmpty ? k.text : texts[k.key]!,
    };
    if (on.isEmpty) return null;
    return {'token': token, 'texts': on, 'color': color, 'duration': duration, 'position': position};
  }

  Future<Uint8List?> pictureBytes() async {
    if (!hasPicture) return null;
    try {
      return await (await pictureFile()).readAsBytes();
    } catch (_) {
      return null;
    }
  }
}
