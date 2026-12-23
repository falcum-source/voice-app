import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

typedef ChatPlace = ({double pixels, int oldest, String? anchor, double top});

/// Local presentation metadata only. Never persist message text or attachment data.
class ChatPlaces {
  static final instance = ChatPlaces();
  static const storageKey = 'chatPlaces.v1';
  static String key(String server, String user, String channel) =>
      jsonEncode([server, user, channel]);

  final _places = <String, ChatPlace>{};
  bool _loaded = false;
  bool _dirty = false;
  Timer? _timer;
  int _generation = 0;
  int get generation => _generation;

  ChatPlace? read(SharedPreferences? prefs, String key) {
    if (!_loaded && prefs != null) {
      _loaded = true;
      try {
        final saved = prefs.getString(storageKey);
        if (saved != null) {
          for (final row in (jsonDecode(saved) as List).take(32)) {
            if (row case [
              String k,
              num pixels,
              int oldest,
              String? anchor,
              num top,
            ]) {
              if (pixels.isFinite &&
                  pixels > 50 &&
                  oldest > 0 &&
                  top.isFinite) {
                _places[k] = (
                  pixels: pixels.toDouble(),
                  oldest: oldest,
                  anchor: anchor,
                  top: top.toDouble(),
                );
              }
            }
          }
        }
      } catch (_) {
        // An older or invalid preference should never prevent opening a chat.
      }
    }
    return _places[key];
  }

  /// Update in memory during the scroll. One disk write for all channels, once the scrolling has stopped: on
  /// Windows it writes the whole settings file, which would show as a hitch while reading back.
  void record(
    SharedPreferences? prefs,
    String key,
    ChatPlace? place,
    int generation,
  ) {
    if (generation != _generation || _places[key] == place) return;
    _places.remove(key);
    if (place != null) _places[key] = place;
    if (_places.length > 32) _places.remove(_places.keys.first);
    _dirty = true;
    _timer?.cancel();
    _timer = Timer(const Duration(seconds: 2), () => flush(prefs));
  }

  void flush(SharedPreferences? prefs) {
    _timer?.cancel();
    _timer = null;
    if (!_dirty || prefs == null) return;
    _dirty = false;
    final snapshot = jsonEncode([
      for (final MapEntry(key: k, value: v) in _places.entries)
        [k, v.pixels, v.oldest, v.anchor, v.top],
    ]);
    unawaited(
      prefs.setString(storageKey, snapshot).catchError((Object _) => false),
    );
  }

  void clear(SharedPreferences prefs) {
    _generation++;
    _timer?.cancel();
    _timer = null;
    _places.clear();
    _dirty = false;
    unawaited(prefs.remove(storageKey).catchError((Object _) => false));
  }
}
