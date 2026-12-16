import 'package:flutter_webrtc/flutter_webrtc.dart' show StatsReport;

/// One video layer of a shared screen. Sender reports can include several
/// codecs, including retransmissions. LiveKit 2.15 uses the first codec in
/// the report for every layer, so match the actual codec and receiver IDs.
class ScreenSenderStats {
  ScreenSenderStats._(this._out, this.mimeType, this.packetsLost);

  final StatsReport _out;
  final String? mimeType;
  final num? packetsLost;

  static List<ScreenSenderStats> read(List<StatsReport> reports) {
    final byId = {for (final r in reports) r.id: r};
    final result = <ScreenSenderStats>[];
    for (final r in reports) {
      if (r.type != 'outbound-rtp') continue;
      final v = r.values;
      final kind = v['kind'] ?? v['mediaType'];
      if (kind != null && kind != 'video') continue;
      final codec = byId[v['codecId']];
      final mime = codec?.type == 'codec' ? _text(codec?.values['mimeType']) : null;
      final format = mime?.split(';').first.trim().toLowerCase();
      if (format != null && (!format.startsWith('video/') || _repair.contains(format))) continue;
      final remote = byId[v['remoteId']];
      final lost = remote?.type == 'remote-inbound-rtp' ? _number(remote?.values['packetsLost']) : null;
      result.add(ScreenSenderStats._(r, mime, lost));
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
  num? get framesPerSecond => _number(_out.values['framesPerSecond']);
  num? get frameWidth => _number(_out.values['frameWidth']);
  num? get frameHeight => _number(_out.values['frameHeight']);
}
