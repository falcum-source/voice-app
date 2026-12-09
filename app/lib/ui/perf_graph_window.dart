// The Windows app's performance graph window (windows/runner/perf_graph.cpp): opened from Settings → Performance and
// when recording starts, so the numbers can be watched next to a game while testing. It shows the same as the page's
// graph (perf_graph.dart). While it's open the readings go on, even with the page closed.
import 'dart:async';
import 'dart:typed_data';

import '../app_usage.dart';
import '../desktop.dart';
import '../performance.dart';
import '../voice.dart';

class PerfGraphWindow {
  PerfGraphWindow._();
  static final instance = PerfGraphWindow._();

  /// Whether this app can open it (the Windows app).
  static bool get available => Desktop.available;

  final _recorder = PerformanceRecorder.instance;
  bool isOpen = false;
  PerfSample? _shown;
  String? _shownStatus;

  Future<void> open(VoiceController voice) async {
    if (!available) return;
    if (!isOpen) {
      isOpen = true;
      _recorder.show(voice); // keeps the readings going while it's open
      _recorder.addListener(_push);
    }
    await Desktop.openPerfGraph(_closed);
    _shown = null;
    _push();
  }

  Future<void> close() async {
    if (!isOpen) return;
    await Desktop.closePerfGraph();
    _closed();
  }

  void _closed() {
    if (!isOpen) return;
    isOpen = false;
    _recorder.removeListener(_push);
    _recorder.hide();
  }

  void _push() {
    final recent = _recorder.recent;
    final newest = recent.isEmpty ? null : recent.last;
    final status = _status();
    // Only when there's something new to show (the recorder also tells about sending and other changes).
    if (identical(newest, _shown) && status == _shownStatus) return;
    _shown = newest;
    _shownStatus = status;
    final values = Float64List(recent.length * 5);
    var hasGpu = false;
    for (var i = 0; i < recent.length; i++) {
      final u = recent[i].usage;
      if (u != null && u.gpu.isNotEmpty) hasGpu = true;
      final row = [u?.cpu, u?.systemCpu, u?.gpuEngine('3D'), u?.gpuEngine('VideoEncode'), u?.gpuEngine('VideoDecode')];
      for (var j = 0; j < 5; j++) {
        values[i * 5 + j] = row[j] ?? -1;
      }
    }
    unawaited(Desktop.updatePerfGraph(readings: values, hasGpu: hasGpu, status: status, detail: _detail(newest)));
  }

  String _status() {
    final r = _recorder;
    final started = r.recordingStarted;
    String clock(DateTime t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    final sent = r.sendError != null
        ? ' · not sent: ${r.sendError}'
        : r.sentAt != null
        ? ' · sent to Destinova ${clock(r.sentAt!)}'
        : '';
    if (r.recording && started != null) {
      final d = DateTime.now().difference(started);
      return 'Recording · ${d.inMinutes} min ${d.inSeconds % 60} s · ${r.samples.length} readings$sent';
    }
    if (r.samples.isNotEmpty) return 'Recording stopped · ${r.samples.length} readings$sent';
    return 'Not recording · live use of the last 5 minutes';
  }

  static String _detail(PerfSample? s) {
    if (s == null) return 'Reading…';
    final parts = [
      if (s.sent.isNotEmpty) 'Sending: ${PerformanceRecorder.copyLine(s.sent.first)}',
      for (final w in s.watched) 'Watching ${PerformanceRecorder.streamLine(w)}',
    ];
    final u = s.usage;
    // No processor numbers: say why, so a report of an empty graph tells what went wrong.
    final problem = u == null ? usageProblem : null;
    if (problem != null) parts.insert(0, problem);
    if (parts.isEmpty) {
      return u == null
          ? 'This device doesn’t tell how much the app uses.'
          : 'Not sharing or watching a stream. Memory ${u.memoryMb?.round() ?? '?'} MB.';
    }
    return parts.join(' · ');
  }
}
