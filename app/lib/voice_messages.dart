// Voice messages: recording one from the microphone (VoiceRecorder) and playing them in the chat (VoicePlayer).
import 'dart:async';
import 'dart:math' as math;

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:record/record.dart';

import 'core/core.dart';
import 'api.dart';
import 'sounds.dart';
import 'voice_files.dart';

/// Plays voice messages, one at a time (starting another stops the one playing), as messaging apps do.
class VoicePlayer extends ChangeNotifier {
  VoicePlayer._();
  static final instance = VoicePlayer._();

  AudioPlayer? _player;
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
    _subscriptions.addAll([
      player.onPositionChanged.listen((at) {
        position = at;
        notifyListeners();
      }),
      player.onDurationChanged.listen((value) {
        if (value > Duration.zero) length = value;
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
          autoGain: true,
          echoCancel: true,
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
    final loudness = [..._loudness];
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
      wave: bars(loudness),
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
List<int> bars(List<double> loudness, {int count = 40}) {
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
