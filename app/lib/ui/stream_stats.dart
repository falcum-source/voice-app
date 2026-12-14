// Stream stats: a box over a shared screen you watch with what arrives (size, frame rate, bitrate, codec, decoder,
// losses), read once a second while it's shown. Turned on and off from the stream's right-click menu; one switch for
// every stream, until the app restarts. When no video comes in at all, it says so, with what was agreed for the
// stream (see VoiceController.streamArrival).

import 'dart:async';

import 'package:livekit_client/livekit_client.dart' show RemoteVideoTrack, VideoTrack;
import 'package:material_ui/material_ui.dart';

import '../audio_mode.dart' show isIOS;
import '../visible_timer.dart';
import '../voice.dart';
import 'window_active.dart' show windowActive, windowShown;

/// Whether stream stats are shown over the streams you watch.
final streamStatsShown = ValueNotifier<bool>(false);

double? _num(Object? v) => v is num ? v.toDouble() : (v is String ? double.tryParse(v) : null);

/// Stats milliseconds: Windows' WebRTC gives stats times in microseconds.
double _millis(double t) => t > 1e14 ? t / 1000 : t;

/// The stats box for [track] (someone else's shared screen), while [streamStatsShown] is on.
class StreamStatsBox extends StatelessWidget {
  const StreamStatsBox(this.voice, this.track, {super.key});
  final VoiceController voice;
  final VideoTrack track;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: streamStatsShown,
    builder: (context, shown, _) =>
        shown && track is RemoteVideoTrack ? _Box(voice, track as RemoteVideoTrack) : const SizedBox.shrink(),
  );
}

class _Box extends StatefulWidget {
  const _Box(this.voice, this.track);
  final VoiceController voice;
  final RemoteVideoTrack track;

  @override
  State<_Box> createState() => _BoxState();
}

class _BoxState extends State<_Box> {
  late final VisibleTimer _visible;
  int _generation = 0;
  Map<String, Object?>? _before;
  List<String> _lines = const ['Reading…'];
  bool _reading = false;
  int _empty = 0;

  @override
  void initState() {
    super.initState();
    _visible = VisibleTimer(
      isIOS ? windowActive : windowShown,
      const Duration(seconds: 1),
      () => unawaited(_read()),
      initialVisibility: false,
      onPause: () {
        _generation++;
        _before = null;
        _empty = 0;
      },
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visible.shown = TickerMode.valuesOf(context).enabled;
    if (_visible.running && _before == null) unawaited(_read());
  }

  @override
  void dispose() {
    _visible.dispose();
    super.dispose();
  }

  Future<void> _read() async {
    final receiver = widget.track.receiver;
    if (receiver == null || _reading) return;
    _reading = true;
    final generation = _generation;
    bool stale() => !mounted || generation != _generation || widget.track.receiver != receiver;
    try {
      final reports = await receiver.getStats();
      if (stale()) return;
      Map<String, Object?>? found;
      for (final r in reports) {
        if (r.type != 'inbound-rtp') continue;
        final kind = r.values['kind'] ?? r.values['mediaType'];
        if (kind != 'video') continue;
        found = Map<String, Object?>.from(r.values)
          ..['timestamp'] = _millis(_num(r.values['timestamp']) ?? r.timestamp);
        break;
      }
      if (found == null) {
        // WebRTC lists a stream only once something has come in for it: none after a couple of readings means the
        // voice server sends this app nothing for it.
        if (++_empty < 2) return;
        final arrival = await widget.voice.streamArrival(widget.track);
        if (stale()) return;
        setState(() {
          _before = null;
          _lines = ['No video arriving (${_empty}s)', ...?arrival?.lines];
        });
        return;
      }
      _empty = 0;
      final v = found;
      final before = _before;
      _before = v;
      double? delta(String key) {
        final a = _num(before?[key]), b = _num(v[key]);
        return a == null || b == null ? null : b - a;
      }

      final ms = delta('timestamp');
      final codecReport = reports.where((r) => r.id == v['codecId']).firstOrNull?.values;
      final mime = codecReport?['mimeType'] as String?;
      final fmtp = codecReport?['sdpFmtpLine'] as String?;
      final decoder = v['decoderImplementation'] as String?;
      final place = VoiceController.onGraphicsCard(decoder);
      final w = _num(v['frameWidth'])?.round(), h = _num(v['frameHeight'])?.round();
      final fps = _num(v['framesPerSecond']);
      final bytes = delta('bytesReceived');
      final kbps = bytes != null && ms != null && ms > 0 ? bytes * 8 / ms : null;
      final decoded = delta('framesDecoded');
      final decodeSeconds = delta('totalDecodeTime');
      final dropped = delta('framesDropped');
      final received = delta('packetsReceived');
      final lost = delta('packetsLost');
      final jitter = _num(v['jitter']);
      final bufferDelay = delta('jitterBufferDelay');
      final emitted = delta('jitterBufferEmittedCount');
      final qpSum = delta('qpSum');
      String rate(double k) => k >= 1000 ? '${(k / 1000).toStringAsFixed(1)} Mbit/s' : '${k.round()} kbit/s';
      setState(() {
        _lines = [
          '${w == null || h == null ? '?' : '${w}x$h'}  ${fps == null ? '?' : fps.round()} fps'
              '${kbps == null ? '' : '  ${rate(kbps)}'}',
          'Codec: ${mime == null ? '?' : mime.split('/').last}${fmtp == null || fmtp.isEmpty ? '' : ' ($fmtp)'}',
          'Decoder: ${decoder ?? '?'}'
              '${place == null ? '' : place ? ' (graphics card)' : ' (processor)'}',
          if (decoded != null && decoded > 0 && decodeSeconds != null)
            'Decode: ${(decodeSeconds / decoded * 1000).toStringAsFixed(1)} ms/frame'
                '${qpSum != null ? '  QP ${(qpSum / decoded).round()}' : ''}',
          'Dropped frames: ${dropped?.round() ?? '?'}/s (${_num(v['framesDropped'])?.round() ?? '?'} in all)'
              '  freezes: ${_num(v['freezeCount'])?.round() ?? '?'}',
          'Packets lost: ${lost == null ? '?' : lost.round()}'
              '${lost != null && received != null && received + lost > 0 ? ' (${(lost / (received + lost) * 100).toStringAsFixed(1)}%)' : ''}'
              '  jitter ${jitter == null ? '?' : '${(jitter * 1000).round()} ms'}',
          if (bufferDelay != null && emitted != null && emitted > 0)
            'Buffer: ${(bufferDelay / emitted * 1000).round()} ms',
          'Key frames: ${_num(v['keyFramesDecoded'])?.round() ?? '?'}'
              '  PLI ${_num(v['pliCount'])?.round() ?? '?'}  NACK ${_num(v['nackCount'])?.round() ?? '?'}',
        ];
      });
    } catch (e) {
      debugPrint('Stream stats: $e');
    } finally {
      _reading = false;
    }
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(color: Colors.black.withValues(alpha: .7), borderRadius: BorderRadius.circular(6)),
      child: Text(
        _lines.join('\n'),
        style: const TextStyle(fontSize: 11, height: 1.35, color: Colors.white, fontFamily: 'monospace'),
      ),
    ),
  );
}
