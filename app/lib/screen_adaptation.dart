import 'dart:math';

import 'package:flutter_webrtc/flutter_webrtc.dart' show RTCRtpSender;

/// Updates the encodings of one live sender, ordered smallest to largest.
/// Only the largest copy follows the room's bitrate cap.
Future<bool> applyScreenLimits(
  RTCRtpSender sender, {
  required List<double> scales,
  required int fps,
  required int bitrate,
}) async {
  final params = sender.parameters;
  final layers = params.encodings;
  if (layers == null || layers.isEmpty || layers.length != scales.length) return false;
  var changed = layers.last.maxBitrate != bitrate;
  for (var i = 0; i < layers.length; i++) {
    final e = layers[i];
    if ((e.scaleResolutionDownBy ?? 1) != scales[i] || e.maxFramerate != fps) changed = true;
  }
  if (!changed) return false;
  // flutter_webrtc keeps this mutable object as the native sender's current
  // parameters even when the platform rejects them. Restore only our changes
  // so the next check retries them and preserves LiveKit's active flags.
  final before = [for (final e in layers) (scale: e.scaleResolutionDownBy, fps: e.maxFramerate)];
  final oldRate = layers.last.maxBitrate;
  for (var i = 0; i < layers.length; i++) {
    layers[i]
      ..scaleResolutionDownBy = scales[i]
      ..maxFramerate = fps;
  }
  layers.last.maxBitrate = bitrate;
  params.encodings = [...layers];
  var accepted = false;
  try {
    accepted = await sender.setParameters(params);
    return accepted;
  } finally {
    if (!accepted) {
      for (var i = 0; i < layers.length; i++) {
        final e = layers[i];
        if (e.scaleResolutionDownBy == scales[i]) e.scaleResolutionDownBy = before[i].scale;
        if (e.maxFramerate == fps) e.maxFramerate = before[i].fps;
      }
      if (layers.last.maxBitrate == bitrate) layers.last.maxBitrate = oldRate;
    }
  }
}

/// WebRTC reports cumulative counters, which can reset when the encoder
/// restarts. Ignore tiny samples, counter resets and missing receiver reports.
class ScreenTraffic {
  num? _sent, _lost;
  int _still = 0;
  bool get still => _still >= 3;
  Duration? _last;

  void reset() {
    _sent = _lost = null;
    _last = null;
    _still = 0;
  }

  /// Only sample the top active layer. A static desktop sends very few bytes
  /// AND very few frames with no reported CPU or bandwidth limitation.
  /// Motion releases the cap on the first reading, including between ticks.
  bool sample(
    Duration now, {
    required num? sent,
    required num? lost,
    required num? fps,
    required double kbps,
    required bool unconstrained,
  }) {
    final quiet = unconstrained && fps != null && fps >= 0 && fps <= 5 && kbps > 0 && kbps < 150;
    if (!quiet) _still = 0;
    final last = _last;
    if (last != null && now - last < const Duration(seconds: 4)) return false;
    final gaps = last == null || now - last > const Duration(seconds: 12);
    final oldSent = _sent;
    final oldLost = _lost;
    _sent = sent;
    _lost = lost;
    _last = now;
    if (gaps) _still = 0;
    final packets = sent == null || oldSent == null ? 0 : sent - oldSent;
    final missing = lost == null || oldLost == null ? 0 : lost - oldLost;
    final lossy = !gaps && packets >= 100 && missing <= packets && missing >= packets * .06;
    if (lossy) {
      _still = 0;
    } else if (quiet) {
      _still++;
    }
    return lossy;
  }

  /// Only adjust sender FPS. Never resize ReplayKit's native frame.
  int fpsCap(int requested, {required int heat, required bool autoDesktop}) {
    if (heat >= 3) return min(requested, 15);
    if (heat == 2) return min(requested, 24);
    return autoDesktop && still ? min(requested, 30) : requested;
  }
}
