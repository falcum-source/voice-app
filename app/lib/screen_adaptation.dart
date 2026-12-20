import 'dart:math';

import 'package:flutter_webrtc/flutter_webrtc.dart' show RTCRtpEncoding, RTCRtpSender;

int screenCopyKbps(int height, int fps) => height == 360 ? (fps > 30 ? 1000 : 800) : (fps > 30 ? 3500 : 2500);

// Keep in sync with ScreenFramePacer in the iOS broadcast extension.
int _phoneFps(int requested, int heat) {
  if (heat >= 3) return min(requested, 15);
  if (heat == 2) return min(requested, 20);
  if (heat == 1) return min(requested, 24);
  return requested;
}

/// Adjust only the camera encoder's frame rate, without turning the camera
/// off or restarting capture. LiveKit owns layer visibility and bitrates.
/// A new publication gets its own limits, even when it reuses a layer ID.
class PhoneCameraRates {
  final _limits = Expando<({int original, int applied})>();

  Future<bool> apply(RTCRtpSender sender, int heat) async {
    final params = sender.parameters;
    final changed = <(RTCRtpEncoding, int, int, int)>[];
    for (final layer in params.encodings ?? const <RTCRtpEncoding>[]) {
      final before = layer.maxFramerate;
      // Respect any new rate chosen by the SDK since our last write.
      if (_limits[layer]?.applied != before) _limits[layer] = null;
      // The native plugins can't restore an unspecified maximum.
      if (before == null || before <= 0) continue;
      final original = _limits[layer]?.original ?? before;
      final wanted = _phoneFps(original, heat);
      if (wanted == before) continue;
      changed.add((layer, before, original, wanted));
      layer.maxFramerate = wanted;
    }
    if (changed.isEmpty) return false;
    var accepted = false;
    try {
      accepted = await sender.setParameters(params);
      return accepted;
    } finally {
      for (final (layer, before, original, wanted) in changed) {
        if (layer.maxFramerate != wanted) continue;
        if (accepted) {
          _limits[layer] = wanted == original ? null : (original: original, applied: wanted);
        } else {
          layer.maxFramerate = before;
        }
      }
    }
  }
}

/// LiveKit sorts our requested layers from smallest to largest. Their sizes
/// stay 360p and 720p even when the full picture changes without republishing.
/// Otherwise 1080p -> 720p scales the 360p copy down a second time, to 240p.
Future<bool> applyScreenLimits(
  RTCRtpSender sender, {
  required double sourceHeight,
  required double fullScale,
  required int fps,
  required int bitrate,
  required List<int?> smallerRates,
}) async {
  final params = sender.parameters;
  final layers = params.encodings;
  if (layers == null || layers.length != smallerRates.length + 1) return false;
  final limits = <({double scale, int? rate})>[];
  for (var i = 0; i < smallerRates.length; i++) {
    final height = i == 0 ? 360 : 720;
    final original = smallerRates[i];
    final cap = min(bitrate, screenCopyKbps(height, fps) * 1000);
    limits.add((scale: max(fullScale, sourceHeight / height), rate: original == null ? null : min(original, cap)));
  }
  limits.add((scale: fullScale, rate: bitrate));
  var changed = false;
  for (var i = 0; i < layers.length; i++) {
    final e = layers[i];
    if ((e.scaleResolutionDownBy ?? 1) != limits[i].scale || e.maxFramerate != fps || e.maxBitrate != limits[i].rate) {
      changed = true;
      break;
    }
  }
  if (!changed) return false;
  // flutter_webrtc keeps this mutable object as the native sender's current
  // parameters even when the platform rejects them. Restore only our changes
  // so the next check retries them and preserves LiveKit's active flags.
  final before = [for (final e in layers) (scale: e.scaleResolutionDownBy, fps: e.maxFramerate, rate: e.maxBitrate)];
  for (var i = 0; i < layers.length; i++) {
    layers[i]
      ..scaleResolutionDownBy = limits[i].scale
      ..maxFramerate = fps
      ..maxBitrate = limits[i].rate;
  }
  params.encodings = [...layers];
  var accepted = false;
  try {
    accepted = await sender.setParameters(params);
    return accepted;
  } finally {
    if (!accepted) {
      for (var i = 0; i < layers.length; i++) {
        final e = layers[i];
        if (e.scaleResolutionDownBy == limits[i].scale) e.scaleResolutionDownBy = before[i].scale;
        if (e.maxFramerate == fps) e.maxFramerate = before[i].fps;
        if (e.maxBitrate == limits[i].rate) e.maxBitrate = before[i].rate;
      }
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
    if (heat > 0) return _phoneFps(requested, heat);
    return autoDesktop && still ? min(requested, 30) : requested;
  }
}
