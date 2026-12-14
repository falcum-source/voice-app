import 'dart:collection';

// GStreamer reports format changes on the encoded video track. Keep just the
// codec, dimensions and byte counts. Never retain log lines or payloads.
class AirPlayStats {
  AirPlayStats(this.request, {this.pid});
  final int? pid;
  final started = DateTime.now();
  // Leaving the receiver page stops AirPlay before the report can be exported.
  static final _recent = Queue<AirPlayStats>();
  static AirPlayStats? get active => _recent.isEmpty || _recent.last.stopped ? null : _recent.last;

  // AirPlay negotiates dimensions at connection time. Never interrupt an
  // active stream. Only consider sustained motion, ignoring idle/paused video.
  static int get autoHeight => _recent.isEmpty ? 1440 : _recent.last.nextHeight;
  int _motionSeconds = 0, _motionBytes = 0, _motionFrames = 0;
  int get nextHeight {
    if (_motionSeconds < 5) return 1440;
    // At 60 fps this is ~16 Mbps. Below it, request fewer pixels per frame.
    return _motionBytes * 8 < _motionFrames * 270000 ? 1080 : 1440;
  }

  void register() {
    if (_recent.length >= 8) _recent.removeFirst();
    _recent.add(this);
  }

  static void writeReport(StringBuffer out) {
    if (_recent.isEmpty) return;
    out.writeln('Recent AirPlay receiver starts in this app run (up to 8, oldest first)');
    for (final run in _recent) {
      out.writeln('${run.started.toString().split('.').first}  ${run.summary}');
      out.writeln(run.bitrate);
      if (run._seconds > 0) {
        out.writeln(
          'Incoming encoded frames/s: ${(run._frames / run._seconds).toStringAsFixed(1)} average, ${run._peakFrames} peak.',
        );
        out.writeln('Mbps/fps per second from +${run._seconds - run._history.length}s: ${run._history.join(' ')}');
      }
      if (run._resources.isNotEmpty) {
        out.writeln(
          'UxPlay during performance sampling (average / peak): ${run._resources.entries.map((e) => '${e.key} ${e.value}').join(', ')}',
        );
      }
    }
  }

  final _resources = <String, _Metric>{};
  void sample(String label, double? value) {
    if (value != null && value >= 0) (_resources[label] ??= _Metric()).add(value);
  }

  final _history = Queue<String>();
  int _frames = 0, _pendingFrames = 0, _peakFrames = 0;
  static String _mbps(num bytes) => (bytes * 8 / 1000000).toStringAsFixed(3);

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

    return 'AirPlay incoming video bitrate (Mbps, 1 s intervals): '
        '${_mbps(_last)} last, ${_mbps(_total / _seconds)} average, ${_mbps(_peak)} peak '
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
      // UxPlay supplies one encoded access unit per buffer to appsrc.
      // Bound both memory and work when mirroring resumes after a long pause.
      for (var i = elapsed - _seconds > 60 ? elapsed - 60 : _seconds; i < elapsed; i++) {
        if (_history.length == 60) _history.removeFirst();
        _history.add(i == _seconds ? '${_mbps(_pending)}/$_pendingFrames' : '0/0');
      }
      if (_pendingFrames >= 45) {
        _motionSeconds++;
        _motionFrames += _pendingFrames;
        _motionBytes += _pending;
      }
      _frames += _pendingFrames;
      if (_pendingFrames > _peakFrames) _peakFrames = _pendingFrames;
      _pendingFrames = 0;
      _last = elapsed == _seconds + 1 ? _pending : 0;
      _total += _pending;
      if (_pending > _peak) _peak = _pending;
      _seconds = elapsed;
      _pending = 0;
    }
    _pending += bytes;
    _pendingFrames++;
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

class _Metric {
  double sum = 0, peak = 0;
  int count = 0;
  void add(double value) {
    sum += value;
    count++;
    if (value > peak) peak = value;
  }

  @override
  String toString() => '${(sum / count).toStringAsFixed(2)} / ${peak.toStringAsFixed(2)} ($count samples)';
}
