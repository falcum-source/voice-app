import 'dart:math';

import 'package:flutter_webrtc/flutter_webrtc.dart' show StatsReport;

/// One video layer of a shared screen. Sender reports can include several
/// codecs, including retransmissions. LiveKit 2.15 uses the first codec in
/// the report for every layer, so match the actual codec and receiver IDs.
class ScreenSenderStats {
  ScreenSenderStats._(this._out, this._source, this.mimeType, this.packetsLost);

  final StatsReport _out;
  final StatsReport? _source;
  final String? mimeType;
  final num? packetsLost;

  static List<ScreenSenderStats> read(List<StatsReport> reports, {String? trackId}) {
    final byId = {for (final r in reports) r.id: r};
    // Native getStats can fall back to the whole peer connection. Don't use
    // the camera or an earlier share to judge the current screen.
    final identified = trackId != null && trackId.isNotEmpty &&
        reports.any((r) => r.type == 'media-source' && r.values['trackIdentifier'] == trackId);
    final result = <ScreenSenderStats>[];
    for (final r in reports) {
      if (r.type != 'outbound-rtp') continue;
      final v = r.values;
      final kind = v['kind'] ?? v['mediaType'];
      if (kind != null && kind != 'video') continue;
      final linked = byId[v['mediaSourceId']];
      final source = linked?.type == 'media-source' && linked?.values['kind'] != 'audio' ? linked : null;
      if (identified && source?.values['trackIdentifier'] != trackId) continue;
      final codec = byId[v['codecId']];
      final mime = codec?.type == 'codec' ? _text(codec?.values['mimeType']) : null;
      final format = mime?.split(';').first.trim().toLowerCase();
      if (format != null && (!format.startsWith('video/') || _repair.contains(format))) continue;
      final remote = byId[v['remoteId']];
      final lost = remote?.type == 'remote-inbound-rtp' ? _number(remote?.values['packetsLost']) : null;
      result.add(ScreenSenderStats._(r, source, mime, lost));
    }
    return result;
  }

  static const _repair = {'video/rtx', 'video/red', 'video/ulpfec', 'video/flexfec-03'};

  static String? _text(Object? value) => value is String && value.isNotEmpty ? value : null;

  // Windows reports some counters as strings. Unknown readings must not
  // be treated as zero bandwidth, dropped frames, or a change in resolution.
  static num? _number(Object? value) {
    final number = value is num
        ? value
        : value is String
        ? num.tryParse(value)
        : null;
    return number != null && number.isFinite ? number : null;
  }

  double get timestamp => _out.timestamp;
  String get id => _out.id;
  String? get rid => _text(_out.values['rid']);
  String? get qualityLimitationReason => _text(_out.values['qualityLimitationReason']);
  String? get encoderImplementation => _text(_out.values['encoderImplementation']);

  /// WebRTC's current encoder target, which can be below the configured ceiling.
  double? get requestedKbps {
    final rate = _number(_out.values['targetBitrate']);
    return rate != null && rate > 0 ? rate / 1000 : null;
  }

  num? get packetsSent => _number(_out.values['packetsSent']);
  num? get bytesSent => _number(_out.values['bytesSent']);
  num? get framesEncoded => _number(_out.values['framesEncoded']);
  num? get framesPerSecond => _number(_out.values['framesPerSecond']);
  double? get capturedFps => _number(_source?.values['framesPerSecond'])?.toDouble();
  num? get frameWidth => _number(_out.values['frameWidth']);
  num? get frameHeight => _number(_out.values['frameHeight']);

  /// Don't mistake a temporarily smaller encoded picture for a small desktop
  /// and lower its bitrate ceiling again. A larger capture confirms the chosen
  /// size at most. Only the encoded dimensions drive further downscaling.
  ({double short, double long})? sourceSize(double scale, {int? desktopHeight}) {
    final w = frameWidth?.toDouble() ?? 0, h = frameHeight?.toDouble() ?? 0;
    if (w <= 0 || h <= 0) return null;
    final short = min(w, h) * scale, long = max(w, h) * scale;
    if (desktopHeight != null && short < desktopHeight) {
      final width = _number(_source?.values['width']) ?? 0;
      final height = _number(_source?.values['height']) ?? 0;
      final confirmed = min(desktopHeight, min(width, height)).toDouble();
      if (confirmed > short) return (short: confirmed, long: long * confirmed / short);
    }
    return (short: short, long: long);
  }
}
