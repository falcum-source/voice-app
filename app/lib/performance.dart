// The performance report (Settings → Performance): how much the app uses (processor, graphics card, memory; see
// app_usage.dart) next to what it's doing in a call, read every 2 seconds. While you share your screen: each copy
// sent (size, frame rate, bitrate, and whether the graphics card or the processor encodes it). While you watch
// someone's: each stream (size, frame rate, dropped frames, and what decodes it). Recorded readings become a plain-text
// report to copy or save, and sent to us by itself while recording (every minute and when it stops; the server keeps
// it encrypted, see sendPerformanceReport).
import 'dart:async';
import 'dart:collection' show Queue;
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:livekit_client/livekit_client.dart' as lk show LoggerLevel, logger, setLoggingLevel;

import 'airplay_stats.dart';
import 'api.dart';
import 'app_usage.dart';
import 'audio_mode.dart' show isIOS, readMicTiming;
import 'desktop.dart';
import 'device_heat.dart';
import 'frame_pace.dart';
import 'graphics_cache.dart';
import 'mic_chain.dart' show iphoneScreenEchoStatus;
import 'perf_context.dart';
import 'start_time.dart';
import 'stream_out.dart';
import 'ui/theme.dart' show Appearance, isTestApp;
import 'ui/window_active.dart' show FrameAsks, windowActive;
import 'updater.dart' show appVersion;
import 'voice.dart';
import 'voice_library.dart';
import 'webrtc_library.dart';

/// One copy of your shared screen as it's sent (the full one, 720p, 360p).
class SentCopy {
  const SentCopy({
    required this.rid,
    this.width,
    this.height,
    this.fps,
    this.kbps,
    this.encoder,
    this.limitedBy,
    this.encodeMs,
    this.codec,
    this.qp,
    required this.sending,
    this.keyFrames,
    this.keyFrameRequests,
  });

  /// LiveKit's name for the copy: f (full), h (half), q (quarter); empty without copies.
  final String rid;
  final int? width;
  final int? height;
  final double? fps;
  final double? kbps;

  /// The encoder, as WebRTC names it (e.g. "SimulcastEncoderAdapter (WMF_H264 (NVIDIA ...), OpenH264)").
  final String? encoder;

  /// What's holding it back ("bandwidth", "cpu"), null when nothing is.
  final String? limitedBy;

  /// The average time to encode one frame since the reading before.
  final double? encodeMs;

  /// The codec it goes out in, as agreed with the voice server (e.g. "H264", "H265", "VP8").
  final String? codec;

  /// The average QP of the frames since the reading before: how hard the encoder squeezes the picture (lower is
  /// sharper; around 25 and under, a screen looks clean, so more bitrate wouldn't add much).
  final double? qp;

  /// Whether frames went out since the reading before (copies nobody watches are paused).
  final bool sending;

  /// Key frames sent, and key frames the voice server asked for (PLI), since the share started. A viewer's picture
  /// starts at a key frame: asked for again and again while they are sent, the voice server doesn't take them as such.
  final int? keyFrames;
  final int? keyFrameRequests;
}

/// A shared screen you're watching, as it arrives.
class WatchedStream {
  const WatchedStream({
    required this.name,
    this.width,
    this.height,
    this.fps,
    this.kbps,
    this.decoder,
    this.decodeMs,
    this.dropped = 0,
    this.lost = 0,
    this.freezes = 0,
    this.codec,
    this.packets,
    this.framesIn,
    this.framesDecoded,
    this.keyFrames,
    this.keyFrameRequests,
    this.arriving = true,
    this.why,
  });

  final String name;
  final int? width;
  final int? height;
  final double? fps;
  final double? kbps;
  final String? decoder;
  final double? decodeMs;

  /// Frames dropped and packets lost since the reading before; freezes since it started.
  final int dropped;
  final int lost;
  final int freezes;

  /// The codec it comes in (e.g. "H265"), as agreed with the voice server.
  final String? codec;

  /// Packets and whole frames that came in, and frames decoded, since the reading before: where a stream stays black,
  /// these show whether nothing arrives, frames arrive but aren't put together, or the decoder makes nothing of them.
  final int? packets;
  final int? framesIn;
  final int? framesDecoded;

  /// Key frames decoded, and key frames asked for from the sharer (PLI), since watching started.
  final int? keyFrames;
  final int? keyFrameRequests;

  /// False when you watch this stream but no video comes in for it at all (no stats from WebRTC).
  final bool arriving;

  /// When nothing arrives: what was agreed for it (VoiceController.streamArrival), in a few words.
  final String? why;
}

class PerfSample {
  const PerfSample({
    required this.time,
    this.usage,
    this.captured,
    this.captureStatus,
    this.sent = const [],
    this.watched = const [],
    this.textureRates = const [],
    this.frames,
    this.inFront,
    this.context,
    this.detail,
    this.mic,
    this.asks = const {},
  });

  /// Windows, while recording: what the microphone's clean-up cost since the reading before (readMicTiming).
  final ({int blocks, double cleanupMs, double chainMs, double worstMs, int running})? mic;

  /// Windows, while recording: what asked for the frames drawn since the reading before, and how often of the
  /// samples taken (FrameAsks).
  final Map<String, int> asks;

  final DateTime time;
  final AppUsage? usage;

  /// Windows, while recording: the busiest threads and what the memory is made of.
  final UsageDetail? detail;

  /// Frames the app drew a second since the reading before (each redraws the whole window), and whether it was the
  /// window you were using.
  final double? frames;
  final bool? inFront;

  /// What the app was doing: where you were, input, frame times, pictures held, requests (perf_context.dart).
  final PerfContext? context;

  /// Your shared screen as captured, before it's made into copies.
  final ({int? width, int? height, double? fps})? captured;

  /// Windows app: how its pictures were taken just before (new and repeated ones, and how long each took).
  final String? captureStatus;
  final List<SentCopy> sent;
  final List<WatchedStream> watched;
  final List<String> textureRates;
}

/// Where an encoder or decoder named [implementation] runs: one entry per encoder it's made of (a shared screen's
/// copies each have their own: "SimulcastEncoderAdapter (A, B, C)"), true for the graphics card, false for the
/// processor, null when it can't be told.
List<({String name, bool? onGraphicsCard})> codecParts(String? implementation) {
  if (implementation == null || implementation.isEmpty) return const [];
  var inner = implementation;
  const adapter = 'SimulcastEncoderAdapter';
  if (inner.startsWith(adapter)) {
    final open = inner.indexOf('(');
    final close = inner.lastIndexOf(')');
    if (open < 0 || close <= open) return [(name: inner, onGraphicsCard: null)];
    inner = inner.substring(open + 1, close);
  }
  // Split at the commas outside brackets ("WMF_H264 (NVIDIA GeForce RTX 3070), OpenH264").
  final parts = <String>[];
  var depth = 0;
  var start = 0;
  for (var i = 0; i < inner.length; i++) {
    final c = inner[i];
    if (c == '(') depth++;
    if (c == ')') depth = max(0, depth - 1);
    if (c == ',' && depth == 0) {
      parts.add(inner.substring(start, i).trim());
      start = i + 1;
    }
  }
  parts.add(inner.substring(start).trim());
  return [
    for (final p in parts)
      if (p.isNotEmpty) (name: p, onGraphicsCard: VoiceController.onGraphicsCard(p)),
  ];
}

/// "graphics card", "processor", "2 on graphics card, 1 on processor", or "?".
String codecPlace(String? implementation) {
  final parts = codecParts(implementation);
  if (parts.isEmpty) return '?';
  final gpu = parts.where((p) => p.onGraphicsCard == true).length;
  final cpu = parts.where((p) => p.onGraphicsCard == false).length;
  if (gpu == parts.length) return 'graphics card';
  if (cpu == parts.length) return 'processor';
  if (gpu + cpu == 0) return '?';
  return '$gpu on graphics card, $cpu on processor';
}

double? _num(Object? v) => v is num ? v.toDouble() : (v is String ? double.tryParse(v) : null);

int? _int(Object? v) => _num(v)?.round();

/// A stats timestamp in milliseconds. Windows' WebRTC gives them in microseconds (which made every bitrate in the
/// reports a thousand times too small); a time in milliseconds since 1970 is far below 1e14, one in microseconds above.
double _millis(double t) => t > 1e14 ? t / 1000 : t;

// Keep only the counters and last relevant reading for each watched stream.
class _WatchSummary {
  WatchedStream? last;
  String? why;
  int missing = 0, arrived = 0, notDecoded = 0, dropped = 0;
  int fpsCount = 0, decodeCount = 0;
  double fpsSum = 0, decodeSum = 0;

  void add(WatchedStream stream) {
    if (!stream.arriving) {
      missing++;
      why = stream.why;
      return;
    }
    last = stream;
    arrived++;
    if (stream.framesDecoded == 0) notDecoded++;
    dropped += stream.dropped;
    if (stream.fps case final fps?) {
      fpsSum += fps;
      fpsCount++;
    }
    if (stream.decodeMs case final ms?) {
      decodeSum += ms;
      decodeCount++;
    }
  }
}

class PerformanceRecorder extends ChangeNotifier {
  PerformanceRecorder._();

  static final instance = PerformanceRecorder._();

  // The live iPhone app keeps recordings local unless this account opts in.
  static bool get sendsByDefault => !(isIOS && !isTestApp);
  static String sharingKey(String account) => 'performance.share.$account';

  static bool canSend({required bool optedIn, required String? session, required String? current}) =>
      optedIn && session != null && session.isNotEmpty && session == current;

  /// Readings kept while recording: two hours' worth.
  static const maxSamples = 3600;
  static const interval = Duration(seconds: 2);

  VoiceController? _voice;
  Timer? _timer;
  int _viewers = 0;
  bool _sampling = false;

  bool recording = false;
  DateTime? recordingStarted;
  DateTime? recordingStopped;
  final samples = <PerfSample>[];

  /// What changed while recording (an encoder falling back to the processor, a copy paused, sharing started), with
  /// when.
  final events = <(DateTime, String)>[];

  /// The newest reading, recording or not.
  PerfSample? latest;

  /// The last 5 minutes of readings, recording or not, for the live graph.
  static const graphSpan = 150;
  final recent = <PerfSample>[];

  MachineInfo? machine;

  // ---------- Sending the report to us ----------
  static const sendEvery = Duration(minutes: 1);
  Api? _api;
  String? _session;
  Timer? _sendTimer;
  String? _reportId;
  bool _sending = false;
  bool _sendAgain = false;

  /// When the report was last sent to us (this recording), and why the last try failed (null when it didn't).
  DateTime? sentAt;
  String? sendError;

  /// The performance page is showing (live numbers without recording).
  void show(VoiceController voice) {
    _voice = voice;
    _viewers++;
    _update();
  }

  void hide() {
    _viewers = max(0, _viewers - 1);
    _update();
  }

  /// Starts recording; with [api], the report is sent to us every minute and when it stops.
  void start(VoiceController voice, {Api? api, bool? share}) {
    _voice = voice;
    _api = (share ?? sendsByDefault) ? api : null;
    _session = _api?.token;
    final id = _reportId = _newId();
    voice.onJoinTiming = (phase) {
      if (recording && _reportId == id) _event(DateTime.now(), phase);
    };
    sentAt = null;
    sendError = null;
    _sendTimer?.cancel();
    _sendTimer = _api == null ? null : Timer.periodic(sendEvery, (_) => unawaited(_send(done: false)));
    samples.clear();
    events.clear();
    _shortStalls.clear();
    _lastEncoder.clear();
    _lastDecoder.clear();
    _lastCodec.clear();
    _lastHeat = null;
    _lastArriving.clear();
    _lastWatchedCodec.clear();
    _lastLimit.clear();
    _lastSending.clear();
    _wasSharing = null;
    _lastAsked = null;
    _lastPath = null;
    _pathReadings.clear();
    _pings.clear();
    _textureCounts = {};
    _lastScreenSound = null;
    _lastSoundSessions = null;
    _windowsDuckingNoted = null;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows) Desktop.soundLog();  // only what happens from now
    _wasWatching.clear();
    _lastPlace = null;
    _lastMemory = null;
    _lastDetail = null;
    _wasInCall = null;
    _listenToVoiceLibrary();
    FrameAsks.take();
    FrameAsks.on = true;
    unawaited(readMicTiming()); // from now: what came before isn't this recording's
    recording = true;
    recordingStarted = DateTime.now();
    recordingStopped = null;
    _update();
    notifyListeners();
  }

  void stop() {
    if (!recording) return;
    recording = false;
    _voice?.onJoinTiming = null;
    FrameAsks.on = false;
    recordingStopped = DateTime.now();
    _stopListeningToVoiceLibrary();
    _sendTimer?.cancel();
    _sendTimer = null;
    _update();
    notifyListeners();
    unawaited(_send(done: true));
  }

  StreamSubscription<Object?>? _voiceLog;
  bool Function(Object, StackTrace)? _errorsBefore;
  bool _catchingErrors = false;

  /// While recording, what the voice library (LiveKit) says about codecs and the copies it sends goes into the
  /// report, with its warnings and any error nothing caught: a viewer who can't play the codec a screen is shared in
  /// gets another copy only if the sharer's app starts one when the voice server asks, and when that doesn't happen
  /// nothing else shows where it stopped.
  void _listenToVoiceLibrary() {
    _stopListeningToVoiceLibrary();
    try {
      lk.setLoggingLevel(lk.LoggerLevel.kFINE);
      final about = RegExp('codec|backup|simulcast|subscribed quality|publishing', caseSensitive: false);
      _voiceLog = lk.logger.onRecord.listen((record) {
        if (!recording) return;
        final text = record.message;
        if (record.level.value < 900 && !about.hasMatch(text)) return; // 900: warnings
        if (_private.hasMatch(text)) return;
        final error = record.error;
        _event(DateTime.now(), 'Voice library (${record.level.name.toLowerCase()}): '
            '${_short(text)}${error == null ? '' : ' ($error)'}');
      });
    } catch (e) {
      debugPrint('Performance: voice library log: $e');
    }
    _errorsBefore = PlatformDispatcher.instance.onError;
    _catchingErrors = true;
    PlatformDispatcher.instance.onError = (error, stack) {
      if (recording) {
        final where = stack.toString().split('\n').where((l) => l.trim().isNotEmpty).take(3).join(' < ');
        _event(DateTime.now(), 'Error nothing caught: ${_short('$error')} at ${_short(where)}');
      }
      return _errorsBefore?.call(error, stack) ?? false;
    };
  }

  void _stopListeningToVoiceLibrary() {
    unawaited(_voiceLog?.cancel());
    _voiceLog = null;
    if (_catchingErrors) {
      PlatformDispatcher.instance.onError = _errorsBefore;
      _errorsBefore = null;
      _catchingErrors = false;
      try {
        lk.setLoggingLevel(lk.LoggerLevel.kINFO);
      } catch (_) {}
    }
  }

  /// Never into a report, whatever the line is about.
  static final _private = RegExp('token|credential|password|secret', caseSensitive: false);

  static String _short(String text) {
    final one = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    return one.length > 400 ? '${one.substring(0, 400)}…' : one;
  }

  static String _newId() {
    final random = Random.secure();
    return [for (var i = 0; i < 16; i++) random.nextInt(256).toRadixString(16).padLeft(2, '0')].join();
  }

  /// Sends the report as it is now (replacing what this recording sent before). A send asked for while one is out
  /// goes after it, so the last one sent is always the newest.
  Future<void> _send({required bool done}) async {
    final api = _api, voice = _voice, id = _reportId;
    if (api == null || voice == null || id == null || samples.isEmpty) return;
    bool allowed() => _reportId == id && canSend(optedIn: _api != null, session: _session, current: api.token);
    if (!allowed()) return;
    if (_sending) {
      _sendAgain = true;
      return;
    }
    _sending = true;
    try {
      await StreamOut.instance.loadStats();
      if (!allowed()) return;
      final text = await report(voice);
      if (!allowed()) return;
      await api.sendPerformanceReport(id, text, done: done, version: appVersion);
      if (_reportId != id) return; // a new recording started meanwhile
      sentAt = DateTime.now();
      sendError = null;
    } on ApiException catch (e) {
      if (_reportId != id) return;
      sendError = e.status == 404 ? 'The server doesn’t take reports yet: copy or save it instead.' : e.message;
    } catch (e) {
      if (_reportId == id) sendError = '$e';
    } finally {
      _sending = false;
      final again = _sendAgain;
      _sendAgain = false;
      notifyListeners();
      // A replacement session may have queued its final report while
      // the previous snapshot was formatting or uploading.
      if (again) await _send(done: !recording);
    }
  }

  void clear() {
    stop();
    _reportId = null; // what was sent stays with us; nothing more is sent
    sentAt = null;
    sendError = null;
    samples.clear();
    events.clear();
    recordingStarted = null;
    recordingStopped = null;
    notifyListeners();
  }

  void _update() {
    PerfContextCollector.instance.recording = recording;
    final run = recording || _viewers > 0;
    if (run && _timer == null) {
      _framesSince = Stopwatch()..start();
      _frameCount = 0;
      SchedulerBinding.instance.addTimingsCallback(_countFrames);
      PerfContextCollector.instance.start();
      unawaited(_sample());
      _timer = Timer.periodic(interval, (_) => unawaited(_sample()));
      if (machine == null) {
        unawaited(
          readMachine().then((m) {
            machine = m;
            notifyListeners();
          }),
        );
      }
    } else if (!run && _timer != null) {
      _timer!.cancel();
      _timer = null;
      SchedulerBinding.instance.removeTimingsCallback(_countFrames);
      PerfContextCollector.instance.stop();
    }
  }

  // Frames drawn since the last reading.
  int _frameCount = 0;
  Stopwatch? _framesSince;
  void _countFrames(List<FrameTiming> timings) => _frameCount += timings.length;

  double? _framesPerSecond() {
    final since = _framesSince;
    if (since == null || since.elapsedMilliseconds < 500) return null;
    final fps = _frameCount * 1000 / since.elapsedMilliseconds;
    _frameCount = 0;
    since.reset();
    return fps;
  }

  // The totals of each stream at the reading before, for the change since (by stats id).
  final _before = <String, Map<String, Object?>>{};
  final _lastEncoder = <String, String>{};
  final _lastCodec = <String, String>{};
  final _lastDecoder = <String, String>{};
  final _lastArriving = <String, bool>{};
  final _lastWatchedCodec = <String, String>{};
  final _lastLimit = <String, String>{};
  final _lastSending = <String, bool>{};
  bool? _wasSharing;
  String? _lastAsked;
  // The voice connection's path (UDP or TCP, direct or through the relay) and ping, while in a call.
  String? _lastPath;
  final _pathReadings = <String, int>{};
  final _pings = <int>[];
  Map<String, (int, int)> _textureCounts = {};
  final _textureClock = Stopwatch();
  String? _lastScreenSound;
  int _screenEchoReadings = 0;
  String? _lastSoundSessions;
  bool? _windowsDuckingNoted;
  final _wasWatching = <String>{};

  double? _rate(String id, Map<String, Object?> now, String key, double nowMs) {
    final before = _before[id];
    final a = _num(before?[key]);
    final b = _num(now[key]);
    final t0 = _num(before?['timestamp']);
    if (a == null || b == null || t0 == null || nowMs <= t0) return null;
    return (b - a) / (nowMs - t0);
  }

  double? _delta(String id, Map<String, Object?> now, String key) {
    final a = _num(_before[id]?[key]);
    final b = _num(now[key]);
    return a == null || b == null ? null : b - a;
  }

  // Texture reads are per renderer. A tile and a full-screen view can show the same track.
  Future<List<String>> _textureRates(bool watching) async {
    if (!watching || !recording || !Desktop.available) {
      _textureCounts = {};
      return const [];
    }
    final counts = await Desktop.textureCounts();
    final elapsed = _textureClock.elapsedMilliseconds;
    _textureClock
      ..reset()
      ..start();
    final rates = <String>[];
    for (final entry in counts.entries) {
      final before = _textureCounts[entry.key];
      if (before == null || elapsed <= 0) continue;
      final received = entry.value.$1 - before.$1;
      final copied = entry.value.$2 - before.$2;
      if (received == 0 && copied == 0) continue;
      rates.add('Video texture ${entry.key}: ${(received * 1000 / elapsed).round()} fps received, '
          '${(copied * 1000 / elapsed).round()} fps picked up by Flutter');
    }
    _textureCounts = counts;
    return rates;
  }

  Future<void> _sample() async {
    final voice = _voice;
    if (voice == null || _sampling) return;
    _sampling = true;
    try {
      final usage = await readAppUsage(recording: recording);
      final detail = recording ? await readUsageDetail(fresh: _lastDetail == null) : null;
      final mic = recording ? await readMicTiming() : null;
      final reports = await voice.callStats();
      final byId = {for (final r in reports) r.id: r};
      final screens = voice.screens;
      final mine = screens.where((s) => s.isYou).firstOrNull;
      final myTrack = mine?.track.mediaStreamTrack.id;
      final watchedNames = {
        for (final s in screens)
          if (!s.isYou && voice.isWatching(s.id)) s.track.mediaStreamTrack.id: s.name,
      };
      final watchedTracks = {
        for (final s in screens)
          if (!s.isYou && voice.isWatching(s.id)) s.track.mediaStreamTrack.id: s.track,
      };

      ({int? width, int? height, double? fps})? captured;
      final sent = <SentCopy>[];
      final watched = <WatchedStream>[];
      final arriving = <String>{};
      final seen = <String, Map<String, Object?>>{};
      // Senders left over from an earlier share (their track is gone) have no media source; where the stats name
      // sources at all, they're skipped, so they don't show as extra paused copies.
      final namesSources = reports.any((r) => r.type == 'media-source');
      for (final r in reports) {
        final v = Map<String, Object?>.from(r.values);
        final kind = v['kind'] ?? v['mediaType'];
        if (kind != 'video') continue;
        final ms = _millis(_num(v['timestamp']) ?? r.timestamp);
        v['timestamp'] = ms;
        if (r.type == 'outbound-rtp') {
          if (myTrack == null) continue;
          // Only your shared screen's copies (not your camera's), where the stats say which is which.
          final source = byId[v['mediaSourceId']];
          if (source == null && namesSources) continue;
          if (source != null) {
            if (source.values['trackIdentifier'] != myTrack) continue;
            captured ??= (
              width: _int(source.values['width']),
              height: _int(source.values['height']),
              fps: _num(source.values['framesPerSecond']),
            );
          }
          final frames = _delta(r.id, v, 'framesEncoded');
          final encodeSeconds = _delta(r.id, v, 'totalEncodeTime');
          final qpSum = _delta(r.id, v, 'qpSum');
          final mime = byId[v['codecId']]?.values['mimeType'] as String?;
          final bytesPerMs = _rate(r.id, v, 'bytesSent', ms);
          final reason = v['qualityLimitationReason'] as String?;
          sent.add(
            SentCopy(
              rid: v['rid'] as String? ?? '',
              width: _int(v['frameWidth']),
              height: _int(v['frameHeight']),
              fps: _num(v['framesPerSecond']),
              kbps: bytesPerMs == null ? null : bytesPerMs * 8,
              encoder: v['encoderImplementation'] as String?,
              limitedBy: reason == null || reason == 'none' ? null : reason,
              encodeMs: frames != null && frames > 0 && encodeSeconds != null ? encodeSeconds / frames * 1000 : null,
              codec: mime?.split('/').last,
              qp: frames != null && frames > 0 && qpSum != null ? qpSum / frames : null,
              sending: v['active'] != false && (frames == null || frames > 0),
              keyFrames: _int(v['keyFramesEncoded']),
              keyFrameRequests: _int(v['pliCount']),
            ),
          );
          seen[r.id] = v;
        } else if (r.type == 'inbound-rtp') {
          final name = watchedNames[v['trackIdentifier']];
          if (name == null) continue;
          arriving.add(v['trackIdentifier'] as String);
          final frames = _delta(r.id, v, 'framesDecoded');
          final mime = byId[v['codecId']]?.values['mimeType'] as String?;
          final decodeSeconds = _delta(r.id, v, 'totalDecodeTime');
          final bytesPerMs = _rate(r.id, v, 'bytesReceived', ms);
          watched.add(
            WatchedStream(
              name: name,
              width: _int(v['frameWidth']),
              height: _int(v['frameHeight']),
              fps: _num(v['framesPerSecond']),
              kbps: bytesPerMs == null ? null : bytesPerMs * 8,
              decoder: v['decoderImplementation'] as String?,
              decodeMs: frames != null && frames > 0 && decodeSeconds != null ? decodeSeconds / frames * 1000 : null,
              dropped: max(0, _delta(r.id, v, 'framesDropped')?.round() ?? 0),
              lost: max(0, _delta(r.id, v, 'packetsLost')?.round() ?? 0),
              freezes: _int(v['freezeCount']) ?? 0,
              codec: mime?.split('/').last,
              packets: _delta(r.id, v, 'packetsReceived')?.round(),
              framesIn: _delta(r.id, v, 'framesReceived')?.round(),
              framesDecoded: frames?.round(),
              keyFrames: _int(v['keyFramesDecoded']),
              keyFrameRequests: _int(v['pliCount']),
            ),
          );
          seen[r.id] = v;
        }
      }
      for (final e in watchedNames.entries) {
        if (arriving.contains(e.key)) continue;
        final track = watchedTracks[e.key];
        final arrival = track == null ? null : await voice.streamArrival(track);
        watched.add(WatchedStream(name: e.value, arriving: false, why: arrival?.lines.join('; ')));
      }
      _before
        ..clear()
        ..addAll(seen);
      // One entry per copy: where a copy shows more than once (a sender kept from an earlier share), the one
      // sending, else the first.
      final byRid = <String, SentCopy>{};
      for (final c in sent) {
        final had = byRid[c.rid];
        if (had == null || (!had.sending && c.sending)) byRid[c.rid] = c;
      }
      sent
        ..clear()
        ..addAll(byRid.values);
      // The copies from the full one down.
      const order = {'f': 0, 'h': 1, 'q': 2};
      sent.sort((a, b) => (order[a.rid] ?? 3).compareTo(order[b.rid] ?? 3));

      final sample = PerfSample(
        time: DateTime.now(),
        usage: usage,
        captured: mine == null ? null : captured,
        captureStatus: mine == null || !Desktop.available ? null : await Desktop.screenCaptureStatus(),
        sent: mine == null ? const [] : sent,
        watched: watched,
        textureRates: await _textureRates(watched.isNotEmpty),
        frames: _framesPerSecond(),
        inFront: windowActive.value,
        context: PerfContextCollector.instance.take(),
        detail: detail,
        mic: mic,
        asks: recording ? FrameAsks.take() : const {},
      );
      latest = sample;
      recent.add(sample);
      if (recent.length > graphSpan) recent.removeAt(0);
      if (recording) {
        // iPhone: whether the call's own voices are taken out of the shared screen's sound (every 10 s or so).
        if (isIOS && ++_screenEchoReadings % 5 == 0) {
          final echo = await iphoneScreenEchoStatus();
          if (echo != null) _event(sample.time, 'Screen sound: $echo');
        }
        // Windows app: which apps' sound the shared screen takes (native/flutter_webrtc).
        if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows) {
          final sound = await Desktop.screenSoundStatus();
          if (sound != _lastScreenSound) {
            if (sound != null || _lastScreenSound != null) {
              _event(sample.time, sound == null ? 'Screen sound: off' : 'Screen sound: $sound');
            }
            _lastScreenSound = sound;
          }
          // What's playing where, at what volume, and whether Windows turned sounds down for a call (and for whom):
          // for "other sounds go quieter in calls".
          final playing = await Desktop.soundSessions();
          if (playing != _lastSoundSessions) {
            _event(sample.time, playing == null ? 'Sound playing: nothing' : 'Sound playing: $playing');
            _lastSoundSessions = playing;
          }
          for (final line in await Desktop.soundLog()) {
            _event(sample.time, line);
          }
          if (_windowsDuckingNoted != true) {
            _windowsDuckingNoted = true;
            final setting = await Desktop.windowsDucking();
            const names = ['mute other sounds', 'reduce by 80%', 'reduce by 50%', 'do nothing'];
            if (setting != null && setting >= 0 && setting < names.length) {
              _event(sample.time, 'Windows Communications setting: ${names[setting]}');
            }
          }
        }
        _noteChanges(sample, voice);
        _notePath(sample.time, VoiceController.connectionPath(reports), voice.ping);
        samples.add(sample);
        if (samples.length > maxSamples) samples.removeAt(0);
      }
      notifyListeners();
    } catch (e) {
      debugPrint('Performance: $e');
    } finally {
      _sampling = false;
    }
  }

  void _notePath(DateTime at, String? path, int? ping) {
    if (path != null) {
      _pathReadings[path] = (_pathReadings[path] ?? 0) + 1;
      if (ping != null) _pings.add(ping);
      if (path != _lastPath) {
        _event(at, 'Voice connection: $path${ping == null ? '' : ' (ping $ping ms)'}');
      }
    }
    _lastPath = path;
  }

  UsageDetail? _lastDetail;
  static bool get _android => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  // Which part of the memory changed between two readings (Windows: native heaps, big blocks, the rest; phones: the
  // parts that moved by 10 MB or more).
  static String _memoryParts(UsageDetail? now, UsageDetail? before) {
    if (now == null || before == null) return '';
    String change(String name, double? a, double? b) {
      if (a == null || b == null) return '';
      final d = (a - b).round();
      return '$name ${d >= 0 ? '+' : ''}$d MB';
    }

    final parts = [
      for (final (name, mb) in now.memoryParts)
        if (before.memoryParts.where((p) => p.$1 == name).firstOrNull case (_, final was)?)
          if ((mb - was).abs() >= 10) change(name, mb, was),
      change('native heaps', now.heapsMb, before.heapsMb),
      change('big blocks', now.bigBlocksMb, before.bigBlocksMb),
      if (now.bigBlocks != before.bigBlocks) 'now ${now.bigBlocks} big blocks (${before.bigBlocks} before)',
      change('mapped files', now.mappedMb, before.mappedMb),
    ].where((p) => p.isNotEmpty);
    return parts.isEmpty ? '' : ' [${parts.join(', ')}]';
  }

  // Windows: which threads the processor time went to, and what the memory was made of.
  void _detailSummary(StringBuffer b, List<PerfSample> list) {
    void threads(String title, bool Function(PerfSample s) which) {
      final some = list.where((s) => s.detail != null && s.detail!.threads.isNotEmpty && which(s)).toList();
      if (some.isEmpty) return;
      final total = <String, double>{};
      for (final s in some) {
        for (final t in s.detail!.threads) {
          total[t.name] = (total[t.name] ?? 0) + t.percent;
        }
      }
      final top = total.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
      b.writeln(
        '  Busiest threads $title (${some.length} readings, % of one core, average):'
        ' ${top.take(10).map((e) => '${e.key} ${(e.value / some.length).toStringAsFixed(1)}%').join('; ')}',
      );
    }

    // What asked for the frames the app drew (a sample of them), so it shows why it keeps drawing by itself.
    void asks(String title, bool Function(PerfSample s) which) {
      final some = list.where((s) => s.asks.isNotEmpty && which(s)).toList();
      if (some.isEmpty) return;
      final total = <String, int>{};
      for (final s in some) {
        s.asks.forEach((name, n) => total[name] = (total[name] ?? 0) + n);
      }
      final all = total.values.fold(0, (a, n) => a + n);
      final top = total.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
      b.writeln(
        '  Frames asked for $title (${some.length} readings, share of $all samples):'
        ' ${top.take(8).map((e) => '${e.key} ${(100 * e.value / all).round()}%').join('; ')}',
      );
    }

    threads('overall', (s) => true);
    threads('while sharing', (s) => s.sent.isNotEmpty);
    threads('while watching', (s) => s.watched.isNotEmpty);
    threads('in front with no input, not sharing or watching', (s) => s.inFront == true && s.context?.hadInput == false && s.sent.isEmpty && s.watched.isEmpty);
    threads('behind another window', (s) => s.inFront == false);
    _shareThreads(b, list);
    _micSummary(b, list);
    asks('overall', (s) => true);
    asks('in front with no input', (s) => s.inFront == true && s.context?.hadInput == false);
    asks('behind another window', (s) => s.inFront == false);
    _phoneMemory(b, list);
    final details = list.map((s) => s.detail).whereType<UsageDetail>().where((d) => d.privateMb != null).toList();
    if (details.isEmpty) return;
    String line(UsageDetail d) =>
        'own ${d.privateMb?.round() ?? '?'} MB (native heaps ${d.heapsMb?.round() ?? '?'} MB, of which'
        ' ${d.heapsUsedMb?.round() ?? '?'} MB handed out; ${d.bigBlocks} blocks of 16 MB or more: ${d.bigBlocksMb?.round() ?? '?'} MB),'
        ' program files ${d.imageMb?.round() ?? '?'} MB, mapped files ${d.mappedMb?.round() ?? '?'} MB,'
        ' in the computer\'s memory ${d.workingSetMb?.round() ?? '?'} MB, ${d.threadCount} threads';
    final highest = details.reduce((a, c) => (c.privateMb ?? 0) > (a.privateMb ?? 0) ? c : a);
    final lowest = details.reduce((a, c) => (c.privateMb ?? 0) < (a.privateMb ?? 0) ? c : a);
    b.writeln('  Memory at its lowest: ${line(lowest)}');
    if (lowest.bigBlocksDetail case final big? when big.isNotEmpty) b.writeln('    big blocks: $big');
    b.writeln('  Memory at its highest: ${line(highest)}');
    if (highest.bigBlocksDetail case final big? when big.isNotEmpty) b.writeln('    big blocks: $big');
  }

  // iPhone, iPad and Android: what the memory was made of, on average and when it was highest.
  void _phoneMemory(StringBuffer b, List<PerfSample> list) {
    final some = list.where((s) => s.detail != null && s.detail!.memoryParts.isNotEmpty).toList();
    if (some.isEmpty) return;
    final total = <String, double>{};
    for (final s in some) {
      for (final (name, mb) in s.detail!.memoryParts) {
        total[name] = (total[name] ?? 0) + mb;
      }
    }
    String parts(Iterable<(String, double)> all) => all.map((p) => '${p.$1} ${p.$2.round()} MB').join('; ');
    b.writeln('  Memory made of (average of ${some.length} readings'
        '${_android ? ', taken when the memory changed and every 30 s; every 2 s in older reports' : ''}): '
        '${parts(total.entries.map((e) => (e.key, e.value / some.length)))}');
    final highest = some.reduce((a, c) => (c.usage?.memoryMb ?? 0) > (a.usage?.memoryMb ?? 0) ? c : a);
    if (highest.usage?.memoryMb != null) {
      b.writeln('  Memory at its highest (${highest.usage!.memoryMb!.round()} MB): ${parts(highest.detail!.memoryParts)}');
    }
  }

  // Windows, while sharing: the processor time of the threads that capture and encode the screen, for each frame
  // sent. The capturing thread has no name of its own in the WebRTC library ("Thread 0x…"); it also turns each
  // captured picture into the encoder's format, on the processor.
  void _shareThreads(StringBuffer b, List<PerfSample> list) {
    final some = list.where((s) => s.detail != null && s.detail!.threads.isNotEmpty && s.sent.isNotEmpty).toList();
    if (some.isEmpty) return;
    var capture = 0.0, encode = 0.0, frames = 0.0;
    for (final s in some) {
      final fps = s.captured?.fps ?? s.sent.map((c) => c.fps).whereType<double>().fold<double?>(null, (a, f) => a == null || f > a ? f : a);
      if (fps == null || fps <= 0) continue;
      frames += fps;
      for (final t in s.detail!.threads) {
        if (!t.name.contains('libwebrtc.dll')) continue;
        if (t.name.startsWith('Thread 0x')) capture += t.percent;
        if (t.name.startsWith('VideoEncoderQueue')) encode += t.percent;
      }
    }
    if (frames <= 0) return;
    // percent of a core, over frames a second: 1% is 10 ms of processor time a second.
    b.writeln(
      '  Sharing, processor time for each frame sent: capturing and converting ${(capture * 10 / frames).toStringAsFixed(2)} ms,'
      ' encoder thread ${(encode * 10 / frames).toStringAsFixed(2)} ms (${some.length} readings)',
    );
  }

  static const _micEngines = ['off', 'RNNoise', 'DeepFilterNet 3', 'DeepFilterNet low latency, then RNNoise'];

  // Windows: what the app's own microphone clean-up cost on the voice engine's capture thread.
  void _micSummary(StringBuffer b, List<PerfSample> list) {
    final some = list.map((s) => s.mic).nonNulls.where((m) => m.blocks > 0).toList();
    if (some.isEmpty) return;
    final blocks = some.fold(0, (a, m) => a + m.blocks);
    final cleanup = some.fold(0.0, (a, m) => a + m.cleanupMs);
    final chain = some.fold(0.0, (a, m) => a + m.chainMs);
    final worst = some.fold(0.0, (a, m) => max(a, m.worstMs));
    final engines = <int>{for (final m in some) m.running}.map((r) => _micEngines[r.clamp(0, 3)]).join(', ');
    // A block is 10 ms of sound: 1 ms of work for each is 10% of a core.
    b.writeln(
      '  Microphone clean-up ($engines): noise removal and gate ${(cleanup / blocks).toStringAsFixed(2)} ms for each 10 ms'
      ' of sound (${(cleanup / blocks * 10).toStringAsFixed(1)}% of one core; slowest ${worst.toStringAsFixed(1)} ms),'
      ' sound chain ${(chain / blocks).toStringAsFixed(3)} ms; $blocks blocks in ${some.length} readings',
    );
  }

  void _event(DateTime at, String what) {
    events.add((at, what));
    if (events.length > 500) events.removeAt(0);
  }

  final _shortStalls = Queue<(DateTime, String)>();

  int? _lastHeat;
  String? _lastPlace;
  double? _lastMemory;
  bool? _wasInCall;

  /// Where you were, as one line: the app's own place and the screens, dialogs and pickers showing.
  static String placeOf(PerfContext c) {
    final screens = c.onScreen.join(', ');
    final place = c.place ?? '';
    if (place.isEmpty) return screens.isEmpty ? '?' : screens;
    return screens.isEmpty ? place : '$place ($screens)';
  }

  void _noteContext(PerfSample s, VoiceController voice) {
    final c = s.context;
    if (c != null) {
      final place = placeOf(c);
      if (place != _lastPlace) _event(s.time, 'Now on: $place');
      _lastPlace = place;
      if (c.stall case final stall?) {
        _event(s.time, stall);
        if (!c.longStall) {
          // Short ones can come with each reading: they don't push out what else happened.
          _shortStalls.add((s.time, stall));
          if (_shortStalls.length > 100) events.remove(_shortStalls.removeFirst());
        }
      }
      final big = c.biggestRequest;
      if (big != null && big.kb >= 1024) {
        _event(s.time, 'Big download: ${big.path}, ${(big.kb / 1024).toStringAsFixed(1)} MB in ${big.ms} ms');
      }
      final slow = c.slowestRequest;
      if (slow != null && slow.ms >= 3000) _event(s.time, 'Slow request: ${slow.path}, ${slow.ms} ms');
    }
    final memory = s.usage?.memoryMb;
    if (memory != null) {
      final before = _lastMemory;
      if (before != null && memory - before >= 150) {
        _event(
          s.time,
          'Memory up ${(memory - before).round()} MB to ${memory.round()} MB${_memoryParts(s.detail, _lastDetail)}'
          '${c == null ? '' : ' (pictures held ${c.pictureCacheMb?.round() ?? '?'} MB, ${c.pictures} on screen;'
                    ' ${c.receivedKb} KB from the server; ${c.hadInput ? 'while in use' : 'with no input'})'}',
        );
      } else if (before != null && before - memory >= 150) {
        _event(
          s.time,
          'Memory down ${(before - memory).round()} MB to ${memory.round()} MB${_memoryParts(s.detail, _lastDetail)}',
        );
      }
      _lastMemory = memory;
      _lastDetail = s.detail ?? _lastDetail;
    }
    final inCall = voice.connected;
    if (_wasInCall != null && inCall != _wasInCall) {
      _event(s.time, inCall ? 'Joined a voice room' : 'Left the voice room');
    }
    if (_wasInCall == null && inCall) _event(s.time, 'In a voice room');
    _wasInCall = inCall;
  }

  void _noteChanges(PerfSample s, VoiceController voice) {
    _noteContext(s, voice);
    final heat = s.usage?.heat;
    if (heat != null && heat != _lastHeat) {
      if (_lastHeat != null || heat > 0) _event(s.time, 'Device heat: ${DeviceHeat.nameOf(heat)}');
      _lastHeat = heat;
    }
    final sharing = s.sent.isNotEmpty;
    if (_wasSharing != null && sharing != _wasSharing) {
      _event(s.time, sharing ? 'Started sharing (${_shareSettings(voice)})' : 'Stopped sharing');
    } else if (_wasSharing == null && sharing) {
      _event(s.time, 'Sharing (${_shareSettings(voice)})');
    }
    _wasSharing = sharing;
    final asked = sharing ? voice.screenCodecsAsked : null;
    if (asked != null && asked != _lastAsked) _event(s.time, 'Voice server asks your screen for: $asked');
    _lastAsked = asked;
    for (final c in s.sent) {
      final name = _copyName(c.rid);
      final encoder = c.encoder;
      if (encoder != null && encoder.isNotEmpty) {
        final before = _lastEncoder[c.rid];
        if (before != encoder) {
          _event(
            s.time,
            before == null
                ? '$name: encoder $encoder (${codecPlace(encoder)})'
                : '$name: encoder changed from $before (${codecPlace(before)}) to $encoder (${codecPlace(encoder)})',
          );
          _lastEncoder[c.rid] = encoder;
        }
      }
      final codec = c.codec;
      if (codec != null && _lastCodec[c.rid] != codec) {
        _event(s.time, '$name: goes out in $codec');
        _lastCodec[c.rid] = codec;
      }
      final limit = c.limitedBy ?? 'none';
      if ((_lastLimit[c.rid] ?? 'none') != limit) {
        _event(s.time, limit == 'none' ? '$name: no longer held back' : '$name: held back by ${_limitName(limit)}');
      }
      _lastLimit[c.rid] = limit;
      if (_lastSending[c.rid] != null && _lastSending[c.rid] != c.sending) {
        _event(s.time, c.sending ? '$name: started sending (someone needs it)' : '$name: paused (nobody needs it)');
      }
      _lastSending[c.rid] = c.sending;
    }
    final names = {for (final w in s.watched) w.name};
    for (final n in names.difference(_wasWatching)) {
      _event(s.time, 'Watching $n');
    }
    for (final n in _wasWatching.difference(names)) {
      _event(s.time, 'Stopped watching $n');
    }
    _wasWatching
      ..clear()
      ..addAll(names);
    for (final w in s.watched) {
      if (_lastArriving[w.name] != w.arriving) {
        if (!w.arriving) _event(s.time, '${w.name}: no video arriving${w.why == null ? '' : ' (${w.why})'}');
        if (w.arriving && _lastArriving[w.name] == false) _event(s.time, '${w.name}: video arriving');
        _lastArriving[w.name] = w.arriving;
      }
      final codec = w.codec;
      if (codec != null && _lastWatchedCodec[w.name] != codec) {
        _event(s.time, '${w.name}: comes in $codec');
        _lastWatchedCodec[w.name] = codec;
      }
      final decoder = w.decoder;
      if (decoder == null || decoder.isEmpty) continue;
      final before = _lastDecoder[w.name];
      if (before != decoder) {
        _event(
          s.time,
          before == null
              ? '${w.name}: decoder $decoder (${codecPlace(decoder)})'
              : '${w.name}: decoder changed from $before to $decoder (${codecPlace(decoder)})',
        );
        _lastDecoder[w.name] = decoder;
      }
    }
  }

  static String _copyName(String rid) => switch (rid) {
    'f' => 'Full copy',
    'h' => '720p copy',
    'q' => '360p copy',
    '' => 'Stream',
    _ => 'Copy $rid',
  };

  static String _limitName(String reason) => switch (reason) {
    'cpu' => 'the computer',
    'bandwidth' => 'upload',
    _ => reason,
  };

  static String _shareSettings(VoiceController voice) {
    final q = voice.liveScreenQuality;
    final lowered = voice.screenLoweredTo;
    return [
      q.label,
      if (Desktop.available) 'full picture preset ${q.kbps} kbit/s',
      if (lowered != null) 'sent at $lowered (the call\'s limit or the shared picture\'s size)',
      voice.screenCodec != ScreenCodec.auto
          ? 'preferred codec ${voice.screenCodec.label}'
          : 'codec chosen by the app',
      if (Desktop.available) 'sharpening ${!voice.sharpenScreen ? "off" : voice.gentleSharpen ? "gentle" : "on"}',
      if (voice.sharingFrom != null) 'from ${voice.sharingFrom}',
    ].join(', ');
  }

  // ---------- The report ----------

  static String _two(int n) => n.toString().padLeft(2, '0');
  static String _clock(DateTime t) => '${_two(t.hour)}:${_two(t.minute)}:${_two(t.second)}';
  static String _date(DateTime t) => '${t.year}-${_two(t.month)}-${_two(t.day)}';

  static String _pct(double? v) => v == null ? '-' : '${v.round()}%';

  static String _size(int? w, int? h) => w == null || h == null ? '?' : '${w}x$h';

  static String _fps(double? fps) => fps == null ? '? fps' : '${fps.round()} fps';

  static String _kbps(double? kbps) =>
      kbps == null ? '' : (kbps >= 1000 ? '${(kbps / 1000).toStringAsFixed(1)} Mbit/s' : '${kbps.round()} kbit/s');

  static String _ms(double? ms) => ms == null ? '' : '${ms.toStringAsFixed(1)} ms/frame';

  /// A copy in one line: "full 1920x1080 60 fps 9.8 Mbit/s, graphics card, 3.1 ms/frame".
  static String copyLine(SentCopy c, {String Function(String?) describe = codecPlace}) {
    final name = switch (c.rid) {
      'f' => 'full',
      'h' => '720p',
      'q' => '360p',
      _ => c.rid.isEmpty ? 'stream' : c.rid,
    };
    if (!c.sending) return '$name paused';
    return [
      '$name ${_size(c.width, c.height)} ${_fps(c.fps)}',
      if (c.kbps != null) _kbps(c.kbps),
      if (c.codec != null) c.codec!,
      describe(c.encoder),
      if (c.encodeMs != null) _ms(c.encodeMs),
      if (c.qp != null) 'QP ${c.qp!.round()}',
      if (c.keyFrames != null) '${c.keyFrames} key frames${c.keyFrameRequests == null ? '' : ', ${c.keyFrameRequests} asked for'}',
      if (c.limitedBy != null) 'held back by ${_limitName(c.limitedBy!)}',
    ].join(', ');
  }

  static String streamLine(WatchedStream w, {String Function(String?) describe = codecPlace}) => !w.arriving
      ? '${w.name}: no video arriving'
      : [
    '${w.name}: ${_size(w.width, w.height)} ${_fps(w.fps)}',
    if (w.kbps != null) _kbps(w.kbps),
    if (w.codec != null) w.codec!,
    // Nothing shown: where it stops between the voice server and the screen.
    if (w.framesDecoded == 0)
      '${w.packets ?? '?'} packets in, ${w.framesIn ?? '?'} frames in, none decoded'
          '${w.keyFrameRequests == null ? '' : ', ${w.keyFrameRequests} key frames asked for'}',
    'decoded on ${describe(w.decoder)}',
    if (w.decodeMs != null) _ms(w.decodeMs),
    if (w.dropped > 0) '${w.dropped} frames dropped',
    if (w.lost > 0) '${w.lost} packets lost',
    if (w.freezes > 0) '${w.freezes} freezes so far',
  ].join(', ');

  static ({double avg, double top})? _stats(Iterable<double?> values) {
    var sum = 0.0, top = double.negativeInfinity;
    var count = 0;
    for (final value in values) {
      if (value == null) continue;
      sum += value;
      top = max(top, value);
      count++;
    }
    return count == 0 ? null : (avg: sum / count, top: top);
  }

  static String _avgTop(({double avg, double top})? s) =>
      s == null ? '-' : '${s.avg.round()}% average, ${s.top.round()}% highest';

  /// The engine types any reading has, busiest kinds first by name.
  static List<String> _engines(Iterable<PerfSample> samples) {
    const known = ['3D', 'VideoEncode', 'VideoDecode', 'Copy'];
    final all = {
      for (final s in samples)
        for (final g in s.usage?.gpu ?? const <GpuUse>[])
          if (g.percent > 0 || known.contains(g.engine)) g.engine,
    };
    return [...known.where(all.contains), ...(all.difference(known.toSet()).toList()..sort())];
  }

  static String _one(double? v, [int digits = 1]) => v == null ? '-' : v.toStringAsFixed(digits);

  static double? _avg(Iterable<double?> values) => _stats(values)?.avg;

  /// Frame times, input, pictures, the server and the report's own cost, for the summary.
  void _contextSummary(StringBuffer b, List<PerfSample> list) {
    final got = [
      for (final s in list)
        if (s.context != null) (s, s.context!),
    ];
    if (got.isEmpty) return;
    final framed = [
      for (final (s, c) in got)
        if (c.frameMs != null) (s, c),
    ];
    if (framed.isNotEmpty) {
      final slow = framed.fold(0, (a, e) => a + e.$2.slowFrames);
      final worst = framed.map((e) => e.$2.worstFrameMs!).reduce(max);
      b.writeln(
        '  Frame time: ${_one(_avg(framed.map((e) => e.$2.frameMs)))} ms average'
        ' (app\'s own work ${_one(_avg(framed.map((e) => e.$2.buildMs)))} ms,'
        ' drawing ${_one(_avg(framed.map((e) => e.$2.rasterMs)))} ms), worst ${worst.round()} ms;'
        ' $slow frames missed the screen\'s refresh',
      );
    }
    _smoothnessSummary(b, got);
    void part(String label, List<(PerfSample, PerfContext)> some) {
      if (some.isEmpty) return;
      b.writeln(
        '  $label (${some.length} readings): app processor ${_pct(_avg(some.map((e) => e.$1.usage?.cpuOfOneCore)))}'
        ' of one core, ${_avg(some.map((e) => e.$1.frames))?.round() ?? '-'} frames/s,'
        ' ${_one(_avg(some.map((e) => e.$2.frameMs)))} ms per frame average',
      );
    }

    final front = [
      for (final e in got)
        if (e.$1.inFront != false) e,
    ];
    part('In front, being used (mouse, wheel or keys)', [
      for (final e in front)
        if (e.$2.hadInput) e,
    ]);
    part('In front, no input (anything drawn moved by itself)', [
      for (final e in front)
        if (!e.$2.hadInput) e,
    ]);
    part('Behind another window', [
      for (final e in got)
        if (e.$1.inFront == false) e,
    ]);
    final pictures = _stats(got.map((e) => e.$2.pictureCacheMb));
    if (pictures != null) {
      b.writeln(
        '  Decoded pictures held: ${pictures.avg.round()} MB average, ${pictures.top.round()} MB highest;'
        ' ${got.map((e) => e.$2.pictures).reduce(max)} pictures on screen at most',
      );
    }
    final blurs = got.map((e) => e.$2.blurs).reduce(max);
    if (blurs > 0) b.writeln('  See-through blurs on screen: $blurs at most');
    final requests = got.fold(0, (a, e) => a + e.$2.requests);
    final kb = got.fold(0, (a, e) => a + e.$2.receivedKb);
    b.writeln('  Server: $requests requests, ${(kb / 1024).toStringAsFixed(1)} MB received');
    final walk = _stats(got.map((e) => e.$2.walkMs));
    final elements = _stats(got.map((e) => e.$2.elements.toDouble()));
    if (walk != null && elements != null) {
      b.writeln(
        '  Widgets on screen: ${elements.avg.round()} average, ${elements.top.round()} most'
        ' (looking through them for this report: ${_one(walk.avg)} ms a reading)',
      );
    }
  }

  /// How smoothly things moved: what the eye sees, where the line above it has only the frames that took long.
  void _smoothnessSummary(StringBuffer b, List<(PerfSample, PerfContext)> got) {
    final moved = [for (final (_, c) in got) ?c.smoothness];
    if (moved.isEmpty) return;
    double sum(double Function(Smoothness) of) => moved.fold(0.0, (a, s) => a + of(s));
    final ms = sum((s) => s.movedMs);
    final rates = [for (final s in moved) s.hz.round()]..sort();
    final low = rates.first, high = rates.last;
    final hz = high - low > 5 ? '$low to $high' : '$high';
    b.writeln(
      '  While something moved (${_one(ms / 1000)} s): new pictures at $hz Hz,'
      ' ${moved.fold(0, (a, s) => a + s.missed)} missed, the longest wait for one'
      ' ${moved.map((s) => s.longestMs).reduce(max).round()} ms; it stood still'
      ' ${(sum((s) => s.stoodMs) / ms * 1000).round()} ms of each second',
    );
    final waits = _stats(got.map((e) => e.$2.longestWaitMs));
    if (waits != null) {
      b.writeln(
        '  Longest a frame waited before the app could start on it (busy with something else, or still drawing):'
        ' ${_one(waits.top)} ms',
      );
    }
  }

  static String _work(FrameWork work) =>
      'waited ${work.wait.round()}, app ${work.app.round()}, drawing ${work.drawing.round()} ms';

  /// The longest times that nothing new showed while something moved, with what opened and where the time went.
  void _stoodStill(StringBuffer b, List<StillPicture> longest) {
    if (longest.isEmpty) return;
    b.writeln(
      'Longest times it stood still while something moved (waited = before the app could start on the frame, busy with'
      ' something else or still drawing the ones before; the frame before it can be the cause as well)',
    );
    for (final e in longest) {
      b.writeln(
        '  ${_clock(e.at)} ${e.ms.round()} ms, ${e.missed} missed${e.what == null ? '' : ', ${e.what}'}:'
        ' ${_work(e.frame)}; the frame before: ${_work(e.before)}',
      );
    }
    b.writeln();
  }

  /// Each place you were (the app's place and what showed), with what it cost: the busiest first.
  void _placesSummary(StringBuffer b, List<PerfSample> list) {
    final by = <String, List<PerfSample>>{};
    for (final s in list) {
      final c = s.context;
      if (c == null || s.inFront == false) continue;
      (by[placeOf(c)] ??= []).add(s);
    }
    if (by.isEmpty) return;
    // Compute once per place, outside the sort comparator.
    final costs = {
      for (final e in by.entries) e.key: e.value.fold(0.0, (a, s) => a + (s.usage?.cpuOfOneCore ?? 0)),
    };
    final places = by.entries.toList()..sort((a, b) => costs[b.key]!.compareTo(costs[a.key]!));
    b.writeln('Where the time went (in front only; busiest first)');
    for (final e in places.take(20)) {
      final some = e.value;
      final contexts = [for (final s in some) s.context!];
      final used = contexts.where((c) => c.hadInput).length;
      b.writeln(
        '  ${e.key}: ${some.length * interval.inSeconds} s, app ${_pct(_avg(some.map((s) => s.usage?.cpuOfOneCore)))}'
        ' of one core, ${_avg(some.map((s) => s.frames))?.round() ?? '-'} frames/s,'
        ' frame ${_one(_avg(contexts.map((c) => c.frameMs)))} ms'
        ' (app ${_one(_avg(contexts.map((c) => c.buildMs)))}, drawing ${_one(_avg(contexts.map((c) => c.rasterMs)))}),'
        ' ${_avg(some.map((s) => s.usage?.memoryMb))?.round() ?? '-'} MB,'
        ' blurs ${contexts.map((c) => c.blurs).reduce(max)}, widgets ${_avg(contexts.map((c) => c.elements.toDouble()))?.round()},'
        ' in use ${(used * 100 / some.length).round()}% of the time',
      );
    }
    b.writeln();
  }

  /// The recorded readings as a plain-text report.
  Future<String> report(VoiceController voice, {bool userGesture = false}) async {
    // Capture the recording before yielding. Starting another recording or
    // dropping the oldest sample must never mix data from two snapshots.
    final list = List.of(samples, growable: false);
    final recordedEvents = List.of(events, growable: false);
    final stoodStill = List.of(PerfContextCollector.instance.pace.longest, growable: false);
    final broadcast = StreamOut.instance.lastStats;
    // Keep web clipboard and download calls in the original browser gesture.
    final slice = Stopwatch()..start();
    bool due() => !(kIsWeb && userGesture) && slice.elapsedMilliseconds >= 3;
    Future<void> pause() async {
      await Future<void>.delayed(Duration.zero);
      slice.reset();
    }

    final b = StringBuffer();
    final started = recordingStarted ?? (list.isEmpty ? DateTime.now() : list.first.time);
    final ended = recordingStopped ?? (list.isEmpty ? DateTime.now() : list.last.time);
    final length = ended.difference(started);
    b.writeln('Destinova performance report');
    b.writeln(
      'App: ${appVersion.isEmpty ? 'dev' : appVersion} on ${kIsWeb ? 'the website' : defaultTargetPlatform.name}'
      ' (${operatingSystem.trim()})',
    );
    b.writeln(
      'Recorded: ${_date(started)} ${_clock(started)} to ${_clock(ended)} '
      '(${length.inMinutes} min ${length.inSeconds % 60} s, ${list.length} readings, one every ${interval.inSeconds} s)',
    );
    final m = machine;
    final cores = list.map((s) => s.usage?.cores).whereType<int>().firstOrNull ?? m?.cores;
    b.writeln('Processor: ${m?.processor ?? '?'}${cores == null ? '' : ' ($cores logical cores)'}');
    if (m != null && m.graphicsCards.isNotEmpty) b.writeln('Graphics cards: ${m.graphicsCards.join('; ')}');
    final displays = PlatformDispatcher.instance.displays;
    if (displays.isNotEmpty) {
      b.writeln(
        'Screens: ${displays.map((d) => '${d.size.width.round()}x${d.size.height.round()} at ${d.refreshRate.round()} Hz'
            ' (scale ${(d.devicePixelRatio * 100).round()}%)').join('; ')}',
      );
    }
    if (StartTime.describe() case final start?) b.writeln(start);
    if (Desktop.available) {
      final at = VoiceLibrary.startedAt;
      b.writeln(at == null
          ? 'Voice library: not started (no call yet since the app opened)'
          : 'Voice library: started at ${_clock(at)}');
    }
    if (GraphicsCache.limit case final cache?) b.writeln('Drawing cache limit: ${(cache / (1 << 20)).round()} MB');
    final look = Appearance.instance;
    b.writeln(
      'Look: ${look.glassy ? 'glass (${look.glassStyle})' : 'solid'}, falling snow ${look.snowing ? 'on (${look.snowQuality})' : 'off'}',
    );
    AirPlayStats.writeReport(b);
    b.writeln('In-call screen sharing settings: ${_shareSettings(voice)}');
    for (final failed in VoiceController.codecTrouble.entries) {
      final until = VoiceController.codecGone(failed.key) ? '' : ' until you go live again';
      b.writeln('${failed.key == 'av1' ? 'AV1' : 'H.265'} given up on$until: ${failed.value}');
    }
    if (voice.screenCodecNote case final note?) b.writeln(note);
    if (VoiceController.playTrouble case final trouble?) b.writeln('Watching: $trouble');
    final serverCodecs = voice.serverVideoCodecs;
    if (serverCodecs != null) b.writeln('Voice server takes: $serverCodecs');
    if (_pathReadings.isNotEmpty) {
      final paths = _pathReadings.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
      b.writeln('Voice connection: ${paths.map((e) => '${e.key} in ${e.value} readings').join('; ')}');
    }
    if (_pings.isNotEmpty) {
      final sorted = [..._pings]..sort();
      final average = (_pings.reduce((a, b) => a + b) / _pings.length).round();
      b.writeln('Ping: $average ms average, ${sorted[sorted.length ~/ 2]} ms middle, ${sorted.last} ms highest');
    }
    if (VoiceController.playsHere case final plays? when plays.isNotEmpty) {
      b.writeln('This app says it plays: ${plays.join(', ')}');
    }
    final webrtc = WebRtcLibrary.reportLine;
    if (webrtc != null) b.writeln('WebRTC library: $webrtc');
    b.writeln();

    b.writeln('Summary');
    final engines = _engines(list);
    final cpuOne = _stats(list.map((s) => s.usage?.cpuOfOneCore));
    final cpuAll = _stats(list.map((s) => s.usage?.cpu));
    final pc = _stats(list.map((s) => s.usage?.systemCpu));
    if (cpuOne == null) {
      final why = usageProblem;
      b.writeln('  The processor and graphics card use can\'t be read on this device${why == null ? '' : ' ($why)'}.');
    } else {
      b.writeln('  App processor (one core = 100%): ${_avgTop(cpuOne)}');
      b.writeln('  App processor (whole processor = 100%, as Task Manager): ${_avgTop(cpuAll)}');
      if (_android) {
        b.writeln('    (without reading what the memory is made of; older reports count that too, every 2 s)');
      }
      if (pc != null) b.writeln('  Whole computer\'s processor: ${_avgTop(pc)}');
      for (final engine in engines) {
        b.writeln('  App graphics card, $engine: ${_avgTop(_stats(list.map((s) => s.usage?.gpuEngine(engine))))}');
      }
      final memory = _stats(list.map((s) => s.usage?.memoryMb));
      final gpuMemory = _stats(list.map((s) => s.usage?.gpuMemoryMb));
      final ram = _stats(list.map((s) => s.usage?.privateRamMb));
      if (ram != null) {
        b.writeln('  Private RAM (Task Manager): ${ram.avg.round()} MB average, ${ram.top.round()} MB highest');
      }
      if (memory != null) {
        final label = ram == null ? 'App memory' : 'Private committed memory';
        b.writeln('  $label: ${memory.avg.round()} MB average, ${memory.top.round()} MB highest');
      }
      if (gpuMemory != null) {
        b.writeln('  App graphics memory: ${gpuMemory.avg.round()} MB average, ${gpuMemory.top.round()} MB highest');
      }
    }
    final frames = _stats(list.map((s) => s.frames));
    if (frames != null) {
      final behind = list.where((s) => s.inFront == false).length;
      b.writeln(
        '  Frames drawn: ${frames.avg.round()} a second average, ${frames.top.round()} highest'
        '${behind == 0 ? '' : '; not the window in use in $behind of ${list.length} readings'}'
        // (A stream in the small window: before, the app covered by it counted as in front.)
        '${behind == 0 || !_android ? '' : ' (picture in picture counts as that, not in older reports)'}',
      );
    }
    if (due()) await pause();
    _contextSummary(b, list);
    if (due()) await pause();
    _detailSummary(b, list);
    // iPhone and iPad: how hot iOS said the device was (from "hot" on, the app does less: device_heat.dart).
    final heats = list.map((s) => s.usage?.heat).whereType<int>().toList();
    if (heats.isNotEmpty) {
      final hottest = heats.reduce((a, b) => a > b ? a : b);
      final hot = heats.where((h) => h >= 2).length;
      b.writeln(
        '  Device heat: hottest ${DeviceHeat.nameOf(hottest)}; ${(hot * 100 / heats.length).round()}% of readings hot'
        ' or hotter (the app does less then)',
      );
    }
    final mains = [for (final s in list) ?s.usage?.main];
    if (mains.isNotEmpty) {
      final low = mains.where((m) => m.lowPower).length, longest = mains.map((m) => m.longestMs).reduce(max);
      b.writeln(
        '  Screen: can show up to ${mains.last.maxHz ?? '?'} Hz; Low Power Mode on in $low of ${mains.length} readings'
        ' (which holds it at 60)',
      );
      b.writeln(
        '  Main thread (frames, touches, keyboard and what iOS does for the app) busy for more than 8 ms at a stretch:'
        ' ${mains.fold(0, (a, m) => a + m.times)} times, longest ${longest.round()} ms',
      );
    }
    // The same while sharing, while watching, and while doing neither.
    if (due()) await pause();
    void part(String label, List<PerfSample> some) {
      if (some.isEmpty || cpuOne == null) return;
      b.writeln(
        '  $label (${some.length} readings): app processor ${_avgTop(_stats(some.map((s) => s.usage?.cpuOfOneCore)))}'
        ' of one core; graphics card 3D ${_pct(_stats(some.map((s) => s.usage?.gpuEngine('3D')))?.avg)},'
        ' encode ${_pct(_stats(some.map((s) => s.usage?.gpuEngine('VideoEncode')))?.avg)},'
        ' decode ${_pct(_stats(some.map((s) => s.usage?.gpuEngine('VideoDecode')))?.avg)} average',
      );
    }

    // Keep insertion order, including paused copies and streams that
    // never arrived. Summaries only count active copies.
    final sharing = <PerfSample>[], watching = <PerfSample>[], neither = <PerfSample>[];
    final sent = <String, List<SentCopy>>{};
    final watched = <String, _WatchSummary>{};
    final encoders = <String>{}, decoders = <String>{};
    for (final sample in list) {
      if (sample.sent.isNotEmpty) sharing.add(sample);
      if (sample.watched.isNotEmpty) watching.add(sample);
      if (sample.sent.isEmpty && sample.watched.isEmpty) neither.add(sample);
      for (final c in sample.sent) {
        if (c.sending) (sent[c.rid] ??= []).add(c);
        if (c.encoder case final encoder?) encoders.add(encoder);
      }
      for (final w in sample.watched) {
        (watched[w.name] ??= _WatchSummary()).add(w);
        if (w.decoder case final decoder?) decoders.add(decoder);
      }
    }
    part('While sharing', sharing);
    part('While watching', watching);
    part('Neither', neither);
    if (due()) await pause();
    if (sharing.isNotEmpty) {
      final cap = sharing.map((s) => s.captured).whereType<({int? width, int? height, double? fps})>().toList();
      if (cap.isNotEmpty) {
        b.writeln(
          '  Captured screen: ${_size(cap.last.width, cap.last.height)}, '
          '${_stats(cap.map((c) => c.fps))?.avg.round() ?? '?'} fps average',
        );
      }
      for (final rid in ['f', 'h', 'q', '']) {
        final copies = sent[rid];
        if (copies == null) continue;
        final fps = _stats(copies.map((c) => c.fps));
        final ms = _stats(copies.map((c) => c.encodeMs));
        final kbps = _stats(copies.map((c) => c.kbps));
        final qp = _stats(copies.map((c) => c.qp));
        final codec = copies.map((c) => c.codec).whereType<String>().lastOrNull;
        final held = copies.where((c) => c.limitedBy == 'cpu').length;
        b.writeln(
          '  ${_copyName(rid)}: ${_size(copies.last.width, copies.last.height)}, ${fps?.avg.round() ?? '?'} fps average'
          '${kbps == null ? '' : ', ${_kbps(kbps.avg)}'}'
          '${codec == null ? '' : ', in $codec'}'
          '${qp == null ? '' : ', QP ${qp.avg.round()} average (${qp.top.round()} highest)'}'
          '${ms == null ? '' : ', ${ms.avg.toStringAsFixed(1)} ms per frame average (${ms.top.toStringAsFixed(1)} highest)'}'
          ', encoded on ${codecPlace(copies.last.encoder)}'
          '${held == 0 ? '' : ', held back by the computer in $held of ${copies.length} readings'}',
        );
      }
    }
    for (final MapEntry(key: name, value: totals) in watched.entries) {
      if (due()) await pause();
      final last = totals.last;
      if (last == null) {
        b.writeln('  Watching $name: no video arrived in any reading${totals.why == null ? '' : ' (${totals.why})'}');
        continue;
      }
      final fps = totals.fpsCount == 0 ? null : totals.fpsSum / totals.fpsCount;
      final ms = totals.decodeCount == 0 ? null : totals.decodeSum / totals.decodeCount;
      b.writeln(
        '  Watching $name: ${_size(last.width, last.height)}, ${fps?.round() ?? '?'} fps average'
        '${ms == null ? '' : ', ${ms.toStringAsFixed(1)} ms per frame to decode'}'
        ', decoded on ${codecPlace(last.decoder)}, ${totals.dropped} frames dropped, ${last.freezes} freezes'
        '${last.codec == null ? '' : ', in ${last.codec}'}'
        '${last.keyFrames == null ? '' : ', ${last.keyFrames} key frames decoded'}'
        '${last.keyFrameRequests == null ? '' : ', ${last.keyFrameRequests} key frames asked for'}'
        '${totals.notDecoded == 0 ? '' : ', nothing decoded in ${totals.notDecoded} of ${totals.arrived} readings'}'
        '${totals.missing == 0 ? '' : ', no video arriving in ${totals.missing} readings'}',
      );
    }
    b.writeln();

    if (due()) await pause();
    _stoodStill(b, stoodStill);
    _placesSummary(b, list);

    b.writeln('What happened');
    if (recordedEvents.isEmpty) b.writeln('  Nothing changed.');
    for (final (at, what) in recordedEvents) {
      b.writeln('  ${_clock(at)} $what');
    }
    b.writeln();

    b.writeln(
      'Readings (app processor: one core = 100%; PC: whole processor = 100%; graphics card: busiest engine;'
      ' frame: average ms per frame, app = the app\'s own work, drawing = the graphics side; slow = missed the'
      ' screen\'s refresh; moved: how long something moved by itself (not while a finger drags it), how often the'
      ' screen really showed a new picture then, how many didn\'t come, the longest wait for one and how much of'
      ' each second it stood still; waited: longest a frame waited before the app could start on it;'
      ' in: mouse moves, wheel scrolls, clicks, keys; pictures: decoded pictures held;'
      ' blurs: see-through blurs on screen; req: requests to the server; "on" shows where you went)',
    );
    String? shownPlace;
    final descriptions = <String?, String>{};
    String describe(String? name) => descriptions[name] ??= codecPlace(name);
    var index = 0;
    for (final s in list) {
      if (index++ % 32 == 0 && due()) await pause();
      final u = s.usage;
      b.write(_clock(s.time));
      if (u != null) {
        b.write(' | app ${_pct(u.cpuOfOneCore)} | PC ${_pct(u.systemCpu)}');
        for (final e in engines) {
          b.write(' | $e ${_pct(u.gpuEngine(e))}');
        }
        if (u.privateRamMb != null) b.write(' | RAM ${u.privateRamMb!.round()} MB');
        if (u.memoryMb != null) b.write(' | ${u.privateRamMb == null ? '' : 'commit '}${u.memoryMb!.round()} MB');
        if (u.main case final main? when main.times > 0) {
          b.write(' | main thread busy ${main.times}x, longest ${main.longestMs.round()} ms');
        }
      }
      if (s.frames != null) b.write(' | ${s.frames!.round()} frames/s');
      if (s.inFront == false) b.write(' | behind');
      final c = s.context;
      if (c != null) {
        if (c.frameMs != null) {
          b.write(
            ' | frame ${c.frameMs!.toStringAsFixed(1)} ms (app ${c.buildMs!.toStringAsFixed(1)},'
            ' drawing ${c.rasterMs!.toStringAsFixed(1)}), worst ${c.worstFrameMs!.round()}',
          );
          if (c.slowFrames > 0) b.write(', ${c.slowFrames} slow');
        }
        if (c.smoothness case final s?) {
          b.write(' | moved ${_one(s.movedMs / 1000)} s at ${s.hz.round()} Hz');
          if (s.missed > 0) {
            b.write(
              ', ${s.missed} missed, longest ${s.longestMs.round()} ms, stood still ${s.stoodPerSecond.round()} ms/s',
            );
          }
        }
        if (c.longestWaitMs case final wait? when wait >= 4) b.write(' | waited ${wait.round()} ms');
        if (c.hadInput) {
          b.write(
            ' | in: ${[if (c.moves > 0) '${c.moves} moves', if (c.wheel > 0) '${c.wheel} wheel', if (c.clicks > 0) '${c.clicks} clicks', if (c.keys > 0) '${c.keys} keys'].join(' ')}',
          );
        }
        if (c.pictureCacheMb != null) b.write(' | pictures ${c.pictureCacheMb!.round()} MB');
        if (c.blurs > 0) b.write(' | blurs ${c.blurs}');
        if (c.requests > 0) b.write(' | req ${c.requests} ${c.receivedKb} KB');
        final place = placeOf(c);
        if (place != shownPlace) b.write(' | on $place');
        shownPlace = place;
      }
      if (s.captured != null) {
        b.write(' | captured ${_size(s.captured!.width, s.captured!.height)} ${_fps(s.captured!.fps)}');
        if (s.captureStatus case final status?) b.write(' ($status)');
      }
      for (final c in s.sent) {
        b.write(' | ${copyLine(c, describe: describe)}');
      }
      for (final w in s.watched) {
        b.write(' | ${streamLine(w, describe: describe)}');
      }
      for (final rate in s.textureRates) {
        b.write(' | $rate');
      }
      b.writeln();
    }
    if (encoders.isNotEmpty || decoders.isNotEmpty) {
      b.writeln();
      b.writeln('Encoders and decoders seen (as WebRTC names them)');
      for (final e in encoders) {
        b.writeln('  Sending: $e');
      }
      for (final d in decoders) {
        b.writeln('  Watching: $d');
      }
    }
    // The last stream to Twitch or YouTube from the phone (the screen extension's own readings, every 2 s).
    if (broadcast case final stats? when stats.trim().isNotEmpty) {
      b.writeln();
      b.writeln('Last external broadcast from iOS (separate from in-call sharing). RTMP fps counts frames packaged '
          'for upload. Socket throughput does not measure viewer playback.');
      final lines = stats.trim().split('\n');
      // Preserve connection failures and stutters even between regular samples.
      final every = (lines.length / 150).ceil().clamp(1, 1000);
      final incidents = [for (var i = 1; i < lines.length; i++) if (lines[i].contains(' | incident')) i];
      final stride = max(1, (incidents.length / 120).ceil());
      final keep = {0, 1, lines.length - 1, for (var i = 0; i < incidents.length; i += stride) incidents[i]};
      if (incidents.isNotEmpty) keep.add(incidents.last);
      for (var i = 0; i < lines.length; i++) {
        if (keep.contains(i) || i % every == 0) b.writeln('  ${lines[i]}');
      }
    }
    return b.toString();
  }
}
