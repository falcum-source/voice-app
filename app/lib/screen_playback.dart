import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:livekit_client/livekit_client.dart';

import 'screen_sound_room.dart' show syncTrackStats;
import 'ui/window_active.dart' show inSystemPlayer;

/// Camera tiles retain adaptive sizing underneath this upper bound.
VideoQuality phoneCameraQuality(int heat) => switch (heat) {
  >= 2 => VideoQuality.LOW,
  1 => VideoQuality.MEDIUM,
  _ => VideoQuality.HIGH,
};

/// Windows currently sends a single full-size AV1 or HEVC screen. Even a
/// hardware decoder would have to unpack 1440p60 for a tiny preview. H.264
/// has the smaller, full-frame-rate layers. Only the sharer's choice of
/// screen codec uses this list, never the camera or WebRTC negotiation.
List<String> screenPlaybackCodecs(Iterable<String> codecs, {required bool mobile}) {
  final available = codecs.toSet();
  if (mobile && available.contains('h264')) available.removeAll(const ['av1', 'h265']);
  return available.toList()..sort();
}

/// Use the counters LiveKit already samples every two seconds. A quiet
/// desktop, a keyframe on joining or a counter reset isn't persistent loss.
class PlaybackPressure {
  num? _decoded, _dropped;
  Duration? _last;
  int _poor = 0, _clear = 0;
  bool _limited = false;
  bool get limited => _limited;

  bool sample(Duration now, {required num? decoded, required num? dropped}) {
    final previous = _last;
    final before = _decoded, missed = _dropped;
    _last = now;
    _decoded = decoded;
    _dropped = dropped;
    if (previous == null ||
        now - previous > const Duration(seconds: 6) ||
        now < previous ||
        decoded == null ||
        dropped == null ||
        before == null ||
        missed == null ||
        decoded < before ||
        dropped < missed ||
        decoded - before + dropped - missed < 24) {
      _poor = _clear = 0;
      return false;
    }
    final lost = dropped - missed;
    final total = decoded - before + lost;
    _poor = lost >= total * .08 ? _poor + 1 : 0;
    _clear = lost <= total * .02 ? _clear + 1 : 0;
    if (limited ? _clear < 6 : _poor < 2) return false;
    _limited = !limited;
    _poor = _clear = 0;
    return true;
  }
}

enum ScreenSurface { tile, fullScreen, preview }

/// A system picture-in-picture player isn't a Flutter view, and a paused
/// Flutter tree can keep its last layout indefinitely. Tell LiveKit which
/// screens are actually visible even when Flutter isn't producing frames.
class PhoneScreenPlayback {
  PhoneScreenPlayback(this._shown, this._refresh, {bool systemPlayer = !kIsWeb})
    : _channel = systemPlayer ? const MethodChannel('destinova/screenPlayer') : null;

  final MethodChannel? _channel;
  final ValueListenable<bool> _shown;
  final VoidCallback _refresh;
  final _views = <PlaybackPressure, ({VideoTrack track, ScreenSurface surface})>{};
  final _inline = ValueNotifier(true);
  ValueListenable<bool> get inline => _inline;
  VideoTrack? _selected;
  bool _inPlayer = false;
  bool _pending = false;

  VideoTrack? get selected => _selected;

  void select(VideoTrack? track) {
    if (identical(track, _selected)) return;
    if (_selected == null) {
      _shown.addListener(_visibilityChanged);
      _channel?.setMethodCallHandler((call) async {
        if (call.method != 'active') return;
        final active = call.arguments == true;
        // First what's in the player, then what that hides: a picture that's in neither for a moment would be stopped.
        if (_selected != null) _inPlayer = active;
        if (defaultTargetPlatform == TargetPlatform.android) inSystemPlayer.value = active;
        if (_selected != null) _visibilityChanged();
      });
    }
    _selected = track;
    if (track == null) {
      // (The handler stays: a share that ends in Android's small window leaves the app covered until that has closed.)
      _shown.removeListener(_visibilityChanged);
      _inPlayer = false;
    }
    _visibilityChanged();
    if (_channel != null) unawaited(_setPlayer(track?.mediaStreamTrack.id));
  }

  Future<void> _setPlayer(String? trackId) async {
    try {
      await _channel?.invokeMethod<void>('watch', trackId);
    } on PlatformException catch (error) {
      debugPrint('Picture in picture: $error');
    } on MissingPluginException {
      // No system player on this device.
    }
  }

  void _visibilityChanged() {
    _inline.value = _shown.value && !_inPlayer;
    _refresh();
  }

  // A route transition or a layout change can replace several views in
  // one frame. Only apply the final set, without stopping a continuing track.
  void _viewsChanged() {
    if (_pending) return;
    _pending = true;
    scheduleMicrotask(() {
      _pending = false;
      _refresh();
    });
  }

  VoidCallback show(VideoTrack track, ScreenSurface surface) {
    final pressure = PlaybackPressure();
    _views[pressure] = (track: track, surface: surface);
    _viewsChanged();
    final listener = surface != ScreenSurface.preview && track is RemoteVideoTrack ? track.createListener() : null;
    if (listener != null) {
      final clock = Stopwatch()..start();
      listener.on<VideoReceiverStatsEvent>((event) {
        final stats = event.stats;
        if (pressure.sample(clock.elapsed, decoded: stats.framesDecoded, dropped: stats.framesDropped)) {
          _viewsChanged();
        }
      });
    }
    return () {
      unawaited(listener?.dispose());
      _views.remove(pressure);
      _viewsChanged();
    };
  }

  /// enable() overrides LiveKit's automatic visibility until disable() is
  /// called. Always handle both directions, including after a track swap.
  /// LiveKit still takes the smaller of the requested layer and view size.
  void apply(
    RemoteTrackPublication<RemoteVideoTrack> publication, {
    required bool watching,
    required VideoQuality? preference,
    required int heat,
  }) {
    final track = publication.track;
    if (track == null || !publication.subscribed) return;
    final views = _views.entries.where((e) => identical(e.value.track, track));
    final visible = _inPlayer ? identical(_selected, track) : _shown.value && views.isNotEmpty;
    if (!watching || !visible) {
      syncTrackStats(track, watchScreen: false);
      unawaited(publication.disable());
      return;
    }
    final preview = _inPlayer || views.every((e) => e.value.surface == ScreenSurface.preview);
    syncTrackStats(track, watchScreen: !preview);
    final fullScreen = views.any((e) => e.value.surface == ScreenSurface.fullScreen);
    final struggling = views.any((e) => e.key.limited);
    final multiple = _views.values.any((v) => v.surface != ScreenSurface.preview && !identical(v.track, track));
    // At the first warning, save pixels on tiles but keep full-screen text
    // legible. Never upgrade an explicit 360p selection when it warms up.
    final lightenAuto = struggling || multiple || (heat >= 1 && !fullScreen);
    final quality = preview || heat >= 2 || (preference == null && lightenAuto)
        ? VideoQuality.LOW
        : heat >= 1 && preference == VideoQuality.HIGH
        ? VideoQuality.MEDIUM
        : preference ?? VideoQuality.MEDIUM;
    unawaited(publication.setVideoQuality(quality));
    unawaited(publication.enable());
  }
}
