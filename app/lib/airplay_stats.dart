// GStreamer reports format changes on the encoded video track. Keep just the
// codec, dimensions and byte counts. Never retain log lines or payloads.
class AirPlayStats {
  AirPlayStats(this.request);
  // Leaving the receiver page stops AirPlay before the report can be exported.
  static AirPlayStats? latest;
  bool stopped = false;
  final String request;
  String? _format;

  String get summary =>
      '${stopped ? 'Stopped' : 'Running'}. Requested $request. Last video format: ${_format ?? 'unknown'}.';

  // The GStreamer clock timestamps the buffer before stderr buffering or UI
  // scheduling. Accumulate complete, non-overlapping seconds from the first
  // video buffer. Empty seconds between frames count towards the average.
  static final _buffer = RegExp(r'^(\d+):(\d\d):(\d\d)\.(\d{9})\s.*?chain\s+\*+ \(destvideo:sink\) \((\d+) bytes,');
  int? _startNs;
  int _seconds = 0, _pending = 0, _total = 0, _peak = 0, _last = 0;

  String get bitrate {
    if (_seconds == 0) return 'AirPlay incoming video bitrate: unavailable (no complete second).';
    String mbps(num bytes) => (bytes * 8 / 1000000).toStringAsFixed(3);
    return 'AirPlay incoming video bitrate (Mbps, 1 s intervals): '
        '${mbps(_last)} last, ${mbps(_total / _seconds)} average, ${mbps(_peak)} peak '
        'over $_seconds s (video payload only).';
  }

  void _count(RegExpMatch match) {
    final hours = int.tryParse(match[1]!);
    final bytes = int.tryParse(match[5]!);
    if (hours == null || hours > 999999 || bytes == null || bytes <= 0) return;
    final seconds = hours * 3600 + int.parse(match[2]!) * 60 + int.parse(match[3]!);
    final ns = seconds * 1000000000 + int.parse(match[4]!);
    _startNs ??= ns;
    final elapsed = (ns - _startNs!) ~/ 1000000000;
    if (elapsed < _seconds) return;
    if (elapsed > _seconds) {
      _last = elapsed == _seconds + 1 ? _pending : 0;
      _total += _pending;
      if (_pending > _peak) _peak = _pending;
      _seconds = elapsed;
      _pending = 0;
    }
    _pending += bytes;
  }

  static final _codec = RegExp(r'creating caps event video/x-h(264|265),');
  static final _width = RegExp(r', width=\(int\)([1-9]\d{0,4})(?=,|;|\s|$)');
  static final _height = RegExp(r', height=\(int\)([1-9]\d{0,4})(?=,|;|\s|$)');

  void readEvent(String line) {
    if (line.contains('(destvideo:sink)')) {
      final match = _buffer.firstMatch(line);
      if (match != null) _count(match);
      return;
    }
    final codec = _codec.firstMatch(line)?[1];
    if (codec == null) return;
    final width = _width.firstMatch(line)?[1];
    final height = _height.firstMatch(line)?[1];
    if (width != null && height != null) _format = 'H.$codec ${width}x$height';
  }
}
