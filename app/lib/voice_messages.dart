// Voice messages: recording one from the microphone (VoiceRecorder) and playing them in the chat (VoicePlayer).
import 'dart:async';
import 'dart:math' as math;

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:record/record.dart';

import 'core/core.dart';
import 'api.dart';
import 'sounds.dart';
import 'ui/window_active.dart' show windowShown;
import 'voice_files.dart';

const defaultVoiceBars = 40;

/// A waveform changes only at the midpoint of each bar. Use the same
/// comparison as the painter, including ties at exact millisecond offsets.
int playedVoiceBars(int bars, int elapsed, int total) {
  if (total <= 0 || elapsed <= 0) return 0;
  if (elapsed >= total) return bars;
  final fraction = elapsed / total;
  final index = (fraction * bars).floor();
  return index + ((index + .5) / bars <= fraction ? 1 : 0);
}

/// Ask the audio plugin for position when the clock or a bar can change.
/// The plugin still requests immediate updates on seeks, pauses and stops.
class VoicePositionUpdater extends PositionUpdater {
  VoicePositionUpdater({required super.getPosition, required this.visible});

  final ValueListenable<bool> visible;
  Timer? _timer;
  bool _running = false;
  bool _reading = false;

  @override
  void start() {
    if (_running) return;
    _running = true;
    visible.addListener(_sync);
    _sync();
  }

  @override
  void stop() {
    if (!_running) return;
    _running = false;
    visible.removeListener(_sync);
    _timer?.cancel();
  }

  void _sync() {
    _timer?.cancel();
    if (visible.value) _poll();
  }

  void _poll() {
    // Retry if the platform has no position yet. A successful read replaces
    // this timer with the next visible transition.
    _timer = Timer(const Duration(milliseconds: 250), _poll);
    if (_reading) return;
    _reading = true;
    unawaited(update().whenComplete(() => _reading = false));
  }

  void schedule(Duration position, Duration duration, int bars) {
    if (!_running || !visible.value) return;
    final ms = position.inMilliseconds;
    final total = duration.inMilliseconds;
    final played = playedVoiceBars(bars, ms, total);
    var delay = 1000 - ms % 1000;
    if (played < bars && total > 0) {
      final next = ((played + .5) * total / bars).ceil();
      delay = math.min(delay, next - ms);
    }
    // At zero the bubble shows the full duration until playback starts.
    if (ms <= 0 || total <= 0) delay = 32;
    _timer?.cancel();
    _timer = Timer(Duration(milliseconds: delay.clamp(16, 1000)), _poll);
  }
}

/// Plays voice messages, one at a time (starting another stops the one playing), as messaging apps do.
class VoicePlayer extends ChangeNotifier {
  VoicePlayer._();
  static final instance = VoicePlayer._();

  AudioPlayer? _player;
  int _bars = defaultVoiceBars;
  Duration _estimated = Duration.zero;
  final _subscriptions = <StreamSubscription<Object?>>[];

  // Voice messages heard or sent lately, so playing one again doesn't download it again.
  final _kept = <String, Uint8List>{};

  // A single 15-minute WAV can approach 30 MiB. Count bytes as well as messages.
  int _keptBytes = 0;

  @visibleForTesting
  int get keptBytes => _keptBytes;

  void forgetDownloads() {
    _kept.clear();
    _keptBytes = 0;
  }

  /// The voice message playing (or paused, or loading), if any.
  String? current;
  bool playing = false;
  bool loading = false;
  Duration position = Duration.zero;

  /// How long the current one really is, once the player knows (the length sent with it is the recorder's count).
  Duration? length;

  /// Keeps a voice message's bytes (one you just sent, say), so it plays without downloading it.
  void keep(String id, Uint8List bytes) {
    _keptBytes -= _kept.remove(id)?.length ?? 0;
    _kept[id] = bytes;
    _keptBytes += bytes.length;
    for (final oldest in evictionKeys(_kept, _keptBytes, 20, 32 << 20, (_, data) => data.length)) {
      _keptBytes -= _kept.remove(oldest)!.length;
    }
  }

  /// Made the first time a voice message plays. It's left with its default sound settings: on Android, changing
  /// them would change the phone's audio mode, which breaks the sound of a call (see Sounds.init).
  AudioPlayer _ready() {
    final existing = _player;
    if (existing != null) return existing;
    final player = AudioPlayer()..setReleaseMode(ReleaseMode.stop);
    final updater = VoicePositionUpdater(getPosition: player.getCurrentPosition, visible: windowShown);
    player.positionUpdater = updater;
    _subscriptions.addAll([
      player.onPositionChanged.listen((at) {
        position = at;
        updater.schedule(at, length ?? _estimated, _bars);
        notifyListeners();
      }),
      player.onDurationChanged.listen((value) {
        if (value > Duration.zero) {
          length = value;
          updater.schedule(position, value, _bars);
        }
        notifyListeners();
      }),
      player.onPlayerComplete.listen((_) {
        playing = false;
        position = Duration.zero;
        notifyListeners();
      }),
    ]);
    return _player = player;
  }

  /// Plays [voice], or pauses it (and plays it on) when it's the one playing.
  Future<void> toggle(Api api, ChatVoice voice) async {
    final player = _ready();
    if (current == voice.id && !loading) {
      if (playing) {
        await player.pause();
        playing = false;
      } else {
        await Sounds.instance.iphoneAudio(duck: true); // your music goes quieter, not off
        await player.resume();
        playing = true;
      }
      notifyListeners();
      return;
    }
    await player.stop();
    current = voice.id;
    _bars = voice.wave.isEmpty ? defaultVoiceBars : voice.wave.length;
    _estimated = voice.duration;
    playing = false;
    loading = true;
    position = Duration.zero;
    length = null;
    notifyListeners();
    try {
      final bytes = _kept[voice.id] ?? await api.attachment(voice.id, chatId: voice.chatId, enc: voice.enc);
      if (current != voice.id) return; // another was started meanwhile
      if (bytes == null) throw ApiException(404, 'That voice message is gone.');
      keep(voice.id, bytes);
      await Sounds.instance.iphoneAudio(duck: true); // your music goes quieter, not off
      await player.play(await voiceSource(voice.id, bytes));
      playing = true;
    } catch (e) {
      if (current == voice.id) current = null;
      rethrow;
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  /// Jumps to [fraction] (0 to 1) of the voice message playing.
  Future<void> seek(ChatVoice voice, double fraction) async {
    final player = _player;
    if (player == null || current != voice.id) return;
    final whole = length ?? voice.duration;
    await player.seek(whole * fraction.clamp(0, 1));
  }

  /// Stops whatever is playing (e.g. when you start recording one yourself).
  Future<void> stop() async {
    if (current == null) return;
    current = null;
    playing = false;
    position = Duration.zero;
    notifyListeners();
    await _player?.stop();
  }
}

/// Records a voice message: start, then stop (to send it) or cancel. Up to [maxVoiceLength]; it stops itself there
/// and calls [onLimit].
class VoiceRecorder extends ChangeNotifier {
  VoiceRecorder({this.onLimit});
  final VoidCallback? onLimit;

  AudioRecorder? _recorder;
  StreamSubscription<Amplitude>? _levels;
  Timer? _ticker;
  DateTime? _started;
  final _loudness = <double>[];
  AudioEncoder _encoder = AudioEncoder.aacLc;

  static bool get _iphone => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  bool get recording => _started != null;
  Duration get elapsed => _started == null ? Duration.zero : DateTime.now().difference(_started!);

  /// The last few moments' loudness (0 to 1 each), for the bars beside the timer.
  List<double> get recent => _loudness.length <= 40 ? [..._loudness] : _loudness.sublist(_loudness.length - 40);

  /// Starts recording; false when the microphone can't be used (no permission, or none there).
  Future<bool> start() async {
    if (recording) return true;
    final recorder = _recorder ??= AudioRecorder();
    try {
      if (!await recorder.hasPermission()) return false;
      // AAC in an M4A file where it can be made (the apps; every player plays it). The website records WAV: browsers
      // make WebM or MP4 of their own choosing, which not every app's player can play. 16 kHz mono speech keeps
      // 15 minutes of WAV under 30 MB.
      final aacHere = !kIsWeb && await recorder.isEncoderSupported(AudioEncoder.aacLc);
      _encoder = aacHere ? AudioEncoder.aacLc : AudioEncoder.wav;
      final aac = _encoder == AudioEncoder.aacLc;
      await VoicePlayer.instance.stop();
      await recorder.start(
        RecordConfig(
          encoder: _encoder,
          bitRate: aac ? 64000 : 256000,
          sampleRate: aac ? 44100 : 16000,
          numChannels: 1,
          // iPhone: no echo cancelling or auto gain. Since record 7 they turn on Apple's voice processing for the
          // recording, which fails or records nothing on some iPhones (its input has several channels), and clashes
          // with a call's own voice processing. A message is spoken into the phone, so it isn't needed there.
          autoGain: !_iphone,
          echoCancel: !_iphone,
          noiseSuppress: true,
          // Your game's sound keeps playing, and a call's Bluetooth headset is left as the call set it.
          audioInterruption: AudioInterruptionMode.none,
          androidConfig: const AndroidRecordConfig(manageBluetooth: false),
        ),
        path: aac ? await recordingPath() : '',
      );
    } catch (e) {
      debugPrint('Recording unavailable: $e');
      return false;
    }
    _loudness.clear();
    _started = DateTime.now();
    _levels = recorder.onAmplitudeChanged(const Duration(milliseconds: 100)).listen((level) {
      // dBFS: about -50 is quiet room noise, 0 the loudest there is.
      _loudness.add(((level.current + 50) / 50).clamp(0.0, 1.0));
    });
    _ticker = Timer.periodic(const Duration(milliseconds: 200), (_) {
      if (elapsed >= maxVoiceLength) {
        onLimit?.call();
      }
      notifyListeners();
    });
    notifyListeners();
    return true;
  }

  /// Stops and gives the voice message to send (null when it was too short to be one, or couldn't be read).
  Future<OutgoingFile?> stop() async {
    final recorder = _recorder;
    if (recorder == null || !recording) return null;
    final length = elapsed > maxVoiceLength ? maxVoiceLength : elapsed;
    final waveform = bars(_loudness);
    _finish();
    final path = await recorder.stop();
    if (length < const Duration(milliseconds: 700)) {
      await dropRecording(path);
      return null;
    }
    final bytes = await readRecording(path);
    if (bytes == null || bytes.isEmpty) return null;
    final aac = _encoder == AudioEncoder.aacLc;
    return OutgoingFile(
      bytes,
      aac ? 'voice-message.m4a' : 'voice-message.wav',
      type: aac ? 'audio/mp4' : 'audio/wav',
      voice: true,
      duration: length,
      wave: waveform,
    );
  }

  /// Stops without keeping anything.
  Future<void> cancel() async {
    final recorder = _recorder;
    if (recorder == null || !recording) return;
    _finish();
    try {
      await dropRecording(await recorder.stop());
    } catch (_) {}
  }

  void _finish() {
    _started = null;
    _ticker?.cancel();
    unawaited(_levels?.cancel());
    _levels = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _ticker?.cancel();
    unawaited(_levels?.cancel());
    final recorder = _recorder;
    if (recorder != null) unawaited(recorder.dispose().catchError((Object _) {}));
    super.dispose();
  }
}

/// A recording's loudness as [count] bars from 0 to 9 (each the loudest moment in its stretch), for its waveform.
List<int> bars(List<double> loudness, {int count = defaultVoiceBars}) {
  if (loudness.isEmpty) return const [];
  if (count <= 0) return [];
  if (coreAvailable) {
    final input = Float64List(loudness.length + 1)
      ..[0] = count.toDouble()
      ..setRange(1, loudness.length + 1, loudness);
    final peaks = CoreOp.waveform.numbers(input);
    if (peaks != null) return peaks.toList();
  }
  final n = math.min(count, loudness.length);
  int bar(int i) {
    final from = i * loudness.length ~/ n;
    final to = math.max(from + 1, (i + 1) * loudness.length ~/ n);
    var peak = loudness[from];
    for (var j = from + 1; j < to; j++) {
      peak = math.max(peak, loudness[j]);
    }
    return (peak * 9).round();
  }

  return [for (var i = 0; i < n; i++) bar(i)];
}
