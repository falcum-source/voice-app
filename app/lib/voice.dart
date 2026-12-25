// The voice connection: joining and leaving a room, mute, deafen, who's talking, and keeping the call alive
// in the background on Android.
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart'
    show AppLifecycleListener, AppLifecycleState, EditableText, EditableTextState, FocusManager, WidgetsBinding;
import 'package:flutter_webrtc/flutter_webrtc.dart'
    as rtc
    show
        Helper,
        MediaStream,
        MediaStreamTrack,
        RTCPeerConnection,
        RTCRtpCodecCapability,
        RTCRtpEncoding,
        RTCRtpTransceiver,
        StatsReport,
        TransceiverDirection,
        getRtpReceiverCapabilities,
        getRtpSenderCapabilities,
        navigator;
import 'package:livekit_client/livekit_client.dart';
// A shared screen that ends by itself, and the iPhone's screen sharing (the system's "Start Broadcast"); not exported
// by the package.
// ignore: implementation_imports, invalid_use_of_internal_member
import 'package:livekit_client/src/internal/events.dart' show SignalAnswerEvent, TrackEndedEvent;
// ignore: implementation_imports
import 'package:livekit_client/src/managers/broadcast_manager.dart' show BroadcastManager;
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'android_voice.dart';
import 'api.dart';
import 'audio_mode.dart';
import 'core/core.dart';
import 'desktop.dart';
import 'device_heat.dart';
import 'headphones.dart';
import 'l10n/language.dart' show AppLocalizations, englishStrings;
import 'memory_trim.dart';
import 'mic_chain.dart';
import 'mic_publication.dart';
import 'noise_filter.dart';
import 'noise_models.dart';
import 'phone_audio.dart';
import 'screen_adaptation.dart';
import 'screen_playback.dart';
import 'screen_sender_stats.dart';
import 'screen_sound_room.dart';
import 'screen_viewers.dart';
import 'shared_window.dart';
import 'sounds.dart';
import 'track_volume.dart';
import 'updater.dart' show appBuild;
import 'ui/window_active.dart' show windowActive, windowShown;
import 'visible_timer.dart';
import 'voice_library.dart';
import 'voice_join.dart';
import 'voice_pass_cache.dart';
import 'webrtc_library.dart';

/// You muted or left, or a moderator muted you, before it was sent (see [VoiceController._send]).
class _NoLongerWanted implements Exception {
  const _NoLongerWanted();
}

/// LiveKit stops each track and disposes its stream. Windows returns one stream for both
/// tracks, so only video owns the native handle. Audio still stops its own track.
class _ScreenAudioStream extends rtc.MediaStream {
  _ScreenAudioStream(this.source) : super(source.id, source.ownerTag);
  final rtc.MediaStream source;

  @override
  bool? get active => source.active;
  @override
  // ignore: deprecated_member_use
  Future<void> getMediaTracks() => source.getMediaTracks();
  @override
  List<rtc.MediaStreamTrack> getTracks() => source.getTracks();
  @override
  List<rtc.MediaStreamTrack> getAudioTracks() => source.getAudioTracks();
  @override
  List<rtc.MediaStreamTrack> getVideoTracks() => source.getVideoTracks();
  @override
  Future<void> addTrack(rtc.MediaStreamTrack track, {bool addToNative = true}) =>
      source.addTrack(track, addToNative: addToNative);
  @override
  Future<void> removeTrack(rtc.MediaStreamTrack track, {bool removeFromNative = true}) =>
      source.removeTrack(track, removeFromNative: removeFromNative);
  @override
  Future<void> dispose() async {}
}

class VoiceMember {
  VoiceMember({
    required this.id,
    required this.name,
    required this.speaking,
    required this.muted,
    required this.isYou,
    this.deafened = false,
    this.sharing = false,
    this.camera,
    this.mirrorCamera = false,
  });
  final String id;
  final String name;

  /// Their camera's picture while it's on (null when it's off, or they're blocked).
  final VideoTrack? camera;

  /// Shown mirrored, as in a mirror: your own front camera (others see you the right way round).
  final bool mirrorCamera;

  /// Hears no one (and is muted too).
  final bool deafened;

  /// Sharing their screen.
  final bool sharing;
  final bool speaking;
  final bool muted;
  final bool isYou;
}

/// Someone's shared screen in the call.
/// How you watch someone's stream: the smaller copies the streamer also sends (see the screen share's simulcast
/// layers) take much less of the processor to show, as every frame is unpacked on it.
enum StreamView {
  auto('Auto', 'Sharpest that fits where it’s shown', VideoQuality.HIGH),
  full('Full', 'Their whole picture (up to 1440p), at any size', VideoQuality.HIGH),
  medium('720p', 'Uses less of your processor', VideoQuality.MEDIUM),
  low('360p', 'Uses the least of your processor', VideoQuality.LOW);

  /// Whether this copy is the one you get however small the stream is shown (all but [auto], which follows the size).
  bool get fixed => this != auto;

  const StreamView(this.label, this.note, this.quality);
  final String label;
  final String note;
  final VideoQuality quality;
}

/// Windows screen sharing preference. The sender and every viewer must
/// support the chosen codec. H.264 remains the compatibility fallback.
enum ScreenCodec {
  auto('Automatic', 'Tries AV1, then H.265 and H.264 as people join or leave.'),
  av1('AV1', 'Uses AV1 when your graphics card and all viewers support it. Otherwise uses H.264.'),
  h265('H.265', 'Uses H.265 when your graphics card and all viewers support it. Otherwise uses H.264.'),
  h264('H.264', 'Widely supported. Can send smaller copies to viewers with slower connections.');

  const ScreenCodec(this.label, this.note);
  final String label;
  final String note;

  /// Hardware codecs to try before falling back to the standard encoder.
  List<String> get preferred => switch (this) {
    auto => const ['av1', 'h265'],
    av1 => const ['av1'],
    h265 => const ['h265'],
    h264 => const [],
  };
}

/// What was agreed for a shared screen you watch (see VoiceController.streamArrival).
class StreamArrival {
  const StreamArrival({this.codec, this.heldBack = false, this.muted = false, this.plays, this.turnedDown = false});

  /// The codec it's shared in (e.g. "H265"), as the voice server lists it.
  final String? codec;

  /// The voice server holds it back for now (it said so: not enough download speed for it).
  final bool heldBack;
  final bool muted;

  /// The codecs this app told the voice server it plays for this screen; null when that couldn't be read.
  final List<String>? plays;

  /// This app turned the screen's video down altogether (it plays none of the codecs offered).
  final bool turnedDown;

  /// Whether this app said it plays the codec the screen is shared in; null when that can't be told.
  bool? get playsIt {
    final codec = this.codec, plays = this.plays;
    if (codec == null || plays == null) return null;
    return plays.any((c) => c.toUpperCase() == codec);
  }

  /// In a few words, for the stream stats and the performance report.
  List<String> get lines => [
    'Shared in ${codec ?? '?'}${muted ? ' (paused by the sharer)' : ''}',
    if (turnedDown)
      'This app turned it down: it plays none of the codecs offered'
    else if (plays != null)
      'This app plays: ${plays!.isEmpty ? 'nothing' : plays!.join(', ')}',
    if (heldBack)
      'Held back by the voice server (download too slow for it)'
    else if (playsIt == false)
      'Waiting for the sharer’s copy in a codec this app plays'
    else if (playsIt == true)
      'This app plays it, but the voice server sends nothing for it',
  ];
}

/// How your live stream is doing (see VoiceController.screenHealth), from what's sent: checked every 5 seconds.
enum StreamLevel { waiting, good, fair, poor }

class StreamHealth {
  const StreamHealth({
    required this.level,
    this.fps,
    this.capturedFps,
    required this.targetFps,
    this.kbps,
    this.targetKbps,
    this.requestedKbps,
    this.width,
    this.height,
    this.onGraphicsCard,
    this.codec,
    this.encoderTotals,
    this.heldBack,
  });

  final StreamLevel level;

  /// The best copy being sent: its frame rate, bitrate and size.
  final double? fps;
  final double? capturedFps;
  final int targetFps;
  final double? kbps;
  final int? targetKbps;
  final double? requestedKbps;
  final int? width;
  final int? height;
  final bool? onGraphicsCard;
  final String? codec;
  final ({int reductions, int skipped})? encoderTotals;

  /// Report the format measured by WebRTC, which can differ from the
  /// preference while a less capable viewer is watching.
  static String? sentCodec(String? mimeType, String? encoder) {
    final name = mimeType?.split(';').first.trim().toLowerCase();
    return switch (name) {
      'video/av1' || 'video/av1x' => 'AV1',
      'video/h265' || 'video/hevc' => 'H.265',
      'video/h264' => 'H.264',
      'video/vp8' => 'VP8',
      'video/vp9' => 'VP9',
      _ => switch (encoder?.toUpperCase()) {
        final s? when s.contains('WMF_AV1') => 'AV1',
        final s? when s.contains('WMF_H265') => 'H.265',
        final s? when s.contains('WMF_H264') || s.contains('OPENH264') => 'H.264',
        _ => null,
      },
    };
  }

  // WmfRateCap::Note exposes cumulative counters in the Windows encoder name.
  static final _rateNote = RegExp(r'turned down (\d+) times, (\d+) frames left out');

  static ({int reductions, int skipped})? rateCounts(String? encoder) {
    if (encoder == null) return null;
    final match = _rateNote.firstMatch(encoder);
    if (match == null) return null;
    final reductions = int.tryParse(match[1]!), skipped = int.tryParse(match[2]!);
    return reductions == null || skipped == null ? null : (reductions: reductions, skipped: skipped);
  }

  /// 'upload' or 'computer' when WebRTC says one is holding it back.
  final String? heldBack;

  String get label => switch (level) {
    StreamLevel.waiting => 'Waiting for viewers',
    StreamLevel.good => 'Running smoothly',
    StreamLevel.fair => 'Some hiccups',
    StreamLevel.poor => 'Struggling',
  };

  /// What's wrong and what helps, in a sentence or two; null when nothing is.
  String? get advice {
    if (level == StreamLevel.waiting) {
      return 'Nothing is sent until someone watches. Their copy starts as soon as they do.';
    }
    if (heldBack == 'computer') {
      return onGraphicsCard == false
          ? 'Your computer can’t keep up, and the stream is encoded on the processor. Lower the quality or frame rate, '
                'or close heavy apps.'
          : 'Your computer can’t keep up. Lower the quality or frame rate, or cap your game’s frame rate.';
    }
    if (heldBack == 'upload') {
      return 'Your upload can’t carry it all, so the picture is softer and some viewers get a smaller copy. Lower the '
          'quality or frame rate.';
    }
    final f = fps;
    if (f != null && f < targetFps * .9) {
      final capture = capturedFps;
      if (capture != null && capture < targetFps * .9) {
        return 'Capture is running at ${capture.round()} of $targetFps fps. A still screen needs fewer frames. '
            'If a game stutters, try capping its frame rate just below your display’s refresh rate.';
      }
      return 'This copy is sending ${f.round()} of $targetFps fps. Still pictures can use fewer frames. '
          'If motion stutters, try a lower quality setting.';
    }
    return null;
  }
}

/// Keep the opening minute of the existing five-second sender checks in memory.
/// Nothing is polled more often or retained after the stream ends.
class StreamStartup {
  final _samples = <({int seconds, StreamHealth health})>[];
  Duration? _start;
  Duration? _last;

  List<({int seconds, StreamHealth health})> get samples => List.unmodifiable(_samples);

  void add(Duration now, StreamHealth health) {
    if (health.level == StreamLevel.waiting || health.kbps == null || _samples.length >= 12) return;
    if (_last != null && now - _last! < const Duration(seconds: 4)) return;
    final elapsed = now - (_start ??= now);
    if (elapsed >= const Duration(minutes: 1)) return;
    _last = now;
    _samples.add((seconds: elapsed.inSeconds, health: health));
  }

  void clear() {
    _samples.clear();
    _start = _last = null;
  }
}

class SharedScreen {
  SharedScreen({required this.id, required this.name, required this.track, required this.isYou});
  final String id;
  final String name;
  final VideoTrack track;
  final bool isYou;
}

/// How the microphone is cleaned up and shaped before friends hear it: the voice engine's clean-up (noise suppression,
/// echo cancellation), then our own sound chain (boost, equaliser, automatic volume, compressor, limiter; see
/// native/mic_chain.h).
/// A strength for one of the sound effects (automatic volume, equaliser, compressor): three ready-made ones, or the
/// person's own settings.
enum EffectProfile {
  soft('Soft'),
  middle('Middle'),
  hard('Hard'),
  custom('Custom');

  const EffectProfile(this.label);
  final String label;

  static EffectProfile parse(String? name) => values.where((p) => p.name == name).firstOrNull ?? middle;
}

class MicProcessing {
  const MicProcessing({
    this.noiseStrength = 2,
    this.noiseEngine = 0,
    this.echoCancellation = true,
    this.autoGain = false,
    this.inputVolume = 1,
    this.levelTarget = -20,
    this.levelMax = 12,
    this.gate = -55,
    this.eq = true,
    this.eqLow = defaultEqLow,
    this.eqMid = defaultEqMid,
    this.eqHigh = defaultEqHigh,
    this.compressor = false,
    this.compThreshold = -24,
    this.compRatio = 3,
    this.autoGainProfile = EffectProfile.middle,
    this.eqProfile = EffectProfile.middle,
    this.compProfile = EffectProfile.middle,
  });

  /// New installations and the restore button use the same device-specific defaults.
  factory MicProcessing.recommended({bool echoCancellation = true}) => MicProcessing(
    noiseEngine: recommendedNoiseEngine,
    autoGain: appMicrophone,
    levelMax: recommendedAutoGain.$2,
    echoCancellation: echoCancellation,
  );

  /// Which strength each effect uses. Middle is the standard settings; the fields above ([levelTarget], [eqLow],
  /// [compRatio], ...) are the person's own (Custom) ones, kept while another strength is picked.
  final EffectProfile autoGainProfile;
  final EffectProfile eqProfile;
  final EffectProfile compProfile;

  /// Automatic volume's (loudness, most it turns you up, quiet below), the equaliser's (low, mid, high) and the
  /// compressor's (starts at, ratio) ready-made strengths.
  static const autoGainProfiles = {
    EffectProfile.soft: (-22.0, 6.0, -65.0),
    EffectProfile.middle: (-20.0, 12.0, -55.0),
    EffectProfile.hard: (-16.0, 18.0, -48.0),
  };

  // Soft iPhone and iPad mics can need a little more lift. This raises only
  // the ceiling for detected speech, leaving the target and manual boost alone.
  static (double, double, double) get recommendedAutoGain =>
      isIOS ? (-20.0, 15.0, -55.0) : autoGainProfiles[EffectProfile.middle]!;

  static const eqProfiles = {
    EffectProfile.soft: (-1.0, 1.0, 0.5),
    EffectProfile.middle: (defaultEqLow, defaultEqMid, defaultEqHigh),
    EffectProfile.hard: (-4.0, 4.0, 2.5),
  };
  static const compProfiles = {
    EffectProfile.soft: (-20.0, 2.0),
    EffectProfile.middle: (-24.0, 3.0),
    EffectProfile.hard: (-30.0, 5.0),
  };

  /// The settings each effect actually uses: its strength's, or the person's own for Custom.
  (double, double, double) get autoGainValues {
    if (autoGainProfile == EffectProfile.middle) return recommendedAutoGain;
    final preset = autoGainProfiles[autoGainProfile];
    if (preset == null) return (levelTarget, levelMax, gate);
    // The browser's Hard preset raises its noise gate as well as the volume.
    // In the apps the speech detector already rejects noise. Keep soft words
    // that qualified for automatic volume on Middle when switching to Hard.
    if (appMicrophone && autoGainProfile == EffectProfile.hard) {
      return (preset.$1, preset.$2, recommendedAutoGain.$3);
    }
    return preset;
  }

  (double, double, double) get eqValues => eqProfiles[eqProfile] ?? (eqLow, eqMid, eqHigh);
  (double, double) get compValues => compProfiles[compProfile] ?? (compThreshold, compRatio);

  /// Noise suppression: 0 off, 1 light, 2 normal (the default), 3 strong. The website (RNNoise) and the iPhone, Windows
  /// and Android apps (their own clean-up: ios/Runner/MicCleanup.m, native/mic_cleanup.h) use the strength; the voice
  /// engine's own suppression, under it, is only on or off.
  final int noiseStrength;
  bool get noiseSuppression => noiseStrength > 0;

  /// The native engines are 0 Lighter (DeepFilterNet 3), 1 Speed (RNNoise)
  /// and 2 Standard (low-latency DeepFilterNet with RNNoise). In iOS call
  /// mode RNNoise checks speech on a copy when DeepFilterNet is running.
  final int noiseEngine;
  final bool echoCancellation;

  /// Automatic volume: brings your voice to the same loudness ([levelTarget] dB, turning you up by at most [levelMax]
  /// dB). On the apps only detected speech above [gate] can raise the level. This needs noise suppression.
  /// The voice engine's separate automatic gain stays off because it also raised the room noise.
  final bool autoGain;
  final double levelTarget;
  final double levelMax;
  final double gate;

  /// Mic boost: 1 as it comes, up to [maxInputVolume] (5: five times as loud). A limiter after it keeps you from
  /// clipping.
  final double inputVolume;
  static const maxInputVolume = 5.0;

  /// The three-band equaliser, in dB: low (below 200 Hz), mid (around 2.5 kHz) and high (above 6 kHz). On by default
  /// with a little less boom and a little more clarity, which suits most microphones.
  final bool eq;
  final double eqLow;
  final double eqMid;
  final double eqHigh;
  static const defaultEqLow = -2.0;
  static const defaultEqMid = 2.0;
  static const defaultEqHigh = 1.0;

  /// The compressor: sound above [compThreshold] dB is turned down by [compRatio] to 1. Off by default.
  final bool compressor;
  final double compThreshold;
  final double compRatio;

  MicProcessing copyWith({
    int? noiseStrength,
    int? noiseEngine,
    bool? echoCancellation,
    bool? autoGain,
    double? inputVolume,
    double? levelTarget,
    double? levelMax,
    double? gate,
    bool? eq,
    double? eqLow,
    double? eqMid,
    double? eqHigh,
    bool? compressor,
    double? compThreshold,
    double? compRatio,
    EffectProfile? autoGainProfile,
    EffectProfile? eqProfile,
    EffectProfile? compProfile,
  }) => MicProcessing(
    noiseStrength: noiseStrength ?? this.noiseStrength,
    noiseEngine: noiseEngine ?? this.noiseEngine,
    echoCancellation: echoCancellation ?? this.echoCancellation,
    autoGain: autoGain ?? this.autoGain,
    inputVolume: inputVolume ?? this.inputVolume,
    levelTarget: levelTarget ?? this.levelTarget,
    levelMax: levelMax ?? this.levelMax,
    gate: gate ?? this.gate,
    eq: eq ?? this.eq,
    eqLow: eqLow ?? this.eqLow,
    eqMid: eqMid ?? this.eqMid,
    eqHigh: eqHigh ?? this.eqHigh,
    compressor: compressor ?? this.compressor,
    compThreshold: compThreshold ?? this.compThreshold,
    compRatio: compRatio ?? this.compRatio,
    autoGainProfile: autoGainProfile ?? this.autoGainProfile,
    eqProfile: eqProfile ?? this.eqProfile,
    compProfile: compProfile ?? this.compProfile,
  );

  /// The sound chain's settings, as the apps' native code and the website's worklet read them.
  Map<String, Object> get chain {
    final (target, most, quietBelow) = autoGainValues;
    final (low, mid, high) = eqValues;
    final (threshold, ratio) = compValues;
    return {
      'boost': inputVolume.clamp(1.0, maxInputVolume),
      'eq': eq,
      'eqLow': low,
      'eqMid': mid,
      'eqHigh': high,
      'level': autoGain && (!appMicrophone || noiseSuppression),
      'levelTarget': target,
      'levelMax': most,
      'gate': quietBelow,
      'comp': compressor,
      'compThreshold': threshold,
      'compRatio': ratio,
    };
  }

  AudioCaptureOptions captureOptions({
    String? deviceId,
    NoiseFilter? filter,
    bool nativeCleanup = false,
  }) {
    if (kIsWeb) {
      return WebMicOptions(
          deviceId: deviceId,
          noiseSuppression: noiseSuppression && filter == null,
          echoCancellation: echoCancellation,
          autoGainControl: iphoneFix('appleGain'),
          highPassFilter: noiseSuppression,
          typingNoiseDetection: noiseSuppression && filter == null,
          processor: filter,
        );
    }
    final options = processingOptions(nativeCleanup: nativeCleanup || filter != null);
    return AudioCaptureOptions(
      deviceId: deviceId,
      noiseSuppression: options.noiseSuppression,
      echoCancellation: options.echoCancellation,
      autoGainControl: options.autoGainControl,
      highPassFilter: options.highPassFilter,
      typingNoiseDetection: options.noiseSuppression && !iphoneCallProcessing,
      processor: filter,
    );
  }

  // LiveKit's iOS requestsPlatformEchoNoisePath requires BOTH flags for Apple's
  // Voice Processing I/O. A voiceChat session without it can play calls very
  // quietly. The app's own suppression slider is independent of that pairing.
  // Elsewhere keep WebRTC suppression as a fallback. Running it with an active
  // app filter can erase quiet words over a fan, even with echo control off.
  // ignore: experimental_member_use
  AudioProcessingOptions processingOptions({required bool nativeCleanup}) {
    final apple = iphoneCallProcessing;
    // ignore: experimental_member_use
    return AudioProcessingOptions(
      noiseSuppression: apple || (noiseSuppression && !nativeCleanup),
      echoCancellation: apple || echoCancellation,
      autoGainControl: iphoneFix('appleGain'),
      highPassFilter: noiseSuppression && !apple,
    );
  }
}

/// The website's microphone settings. With a microphone picked in Settings, the voice library asks the browser for
/// that device only and leaves the clean-up settings out (a browser takes no "optional" list next to a device), so
/// the browser turned its own noise suppression, automatic volume and echo cancelling back on: under the app's own
/// noise removal that pumped and hissed, and echo cancelling stayed on with headphones. Here they're asked for as
/// plain wishes beside the device, which every browser takes (one it doesn't know is ignored).
/// Every microphone track on the website uses this class: the library refuses to restart a track with settings of
/// another class, and changes them through [copyWith].
class WebMicOptions extends AudioCaptureOptions {
  const WebMicOptions({
    super.deviceId,
    super.noiseSuppression,
    super.echoCancellation,
    super.autoGainControl,
    super.highPassFilter,
    super.echoCancellationMode,
    super.noiseSuppressionMode,
    super.autoGainControlMode,
    super.highPassFilterMode,
    super.voiceIsolation,
    super.typingNoiseDetection,
    super.stopAudioCaptureOnMute,
    super.processor,
  });

  @override
  Map<String, dynamic> toMediaConstraintsMap() {
    final map = super.toMediaConstraintsMap();
    if (map.containsKey('optional')) return map;
    return {
      ...map,
      'echoCancellation': echoCancellation,
      'noiseSuppression': noiseSuppression,
      'autoGainControl': autoGainControl,
      'voiceIsolation': noiseSuppression,
    };
  }

  @override
  WebMicOptions copyWith({
    String? deviceId,
    bool? noiseSuppression,
    bool? echoCancellation,
    bool? autoGainControl,
    bool? highPassFilter,
    // ignore: experimental_member_use
    AudioProcessingMode? echoCancellationMode,
    // ignore: experimental_member_use
    AudioProcessingMode? noiseSuppressionMode,
    // ignore: experimental_member_use
    AudioProcessingMode? autoGainControlMode,
    // ignore: experimental_member_use
    AudioProcessingMode? highPassFilterMode,
    // ignore: experimental_member_use
    AudioProcessingOptions? processing,
    bool? voiceIsolation,
    bool? typingNoiseDetection,
    bool? stopAudioCaptureOnMute,
    TrackProcessor<AudioProcessorOptions>? processor,
  }) => WebMicOptions(
    deviceId: deviceId ?? this.deviceId,
    noiseSuppression: processing?.noiseSuppression ?? noiseSuppression ?? this.noiseSuppression,
    echoCancellation: processing?.echoCancellation ?? echoCancellation ?? this.echoCancellation,
    autoGainControl: processing?.autoGainControl ?? autoGainControl ?? this.autoGainControl,
    highPassFilter: processing?.highPassFilter ?? highPassFilter ?? this.highPassFilter,
    echoCancellationMode: processing?.echoCancellationMode ?? echoCancellationMode ?? this.echoCancellationMode,
    noiseSuppressionMode: processing?.noiseSuppressionMode ?? noiseSuppressionMode ?? this.noiseSuppressionMode,
    autoGainControlMode: processing?.autoGainControlMode ?? autoGainControlMode ?? this.autoGainControlMode,
    highPassFilterMode: processing?.highPassFilterMode ?? highPassFilterMode ?? this.highPassFilterMode,
    voiceIsolation: voiceIsolation ?? this.voiceIsolation,
    typingNoiseDetection: typingNoiseDetection ?? this.typingNoiseDetection,
    stopAudioCaptureOnMute: stopAudioCaptureOnMute ?? this.stopAudioCaptureOnMute,
    processor: processor ?? this.processor,
  );
}

/// The key that's held to talk in push to talk: a Windows key code in the Windows app (it's heard there even while a
/// game is in front), else a Flutter logical key id (heard only while the app or site is in front).
/// How sharp and smooth your shared screen goes out. Higher needs a faster upload (see [VoiceController.uploadHint]).
enum ScreenQuality {
  p720fps30('720p, 30 fps', 1280, 720, 30, 3000),
  p1080fps60('1080p, 60 fps', 1920, 1080, 60, 12000),
  p1440fps60('1440p, 60 fps', 2560, 1440, 60, 16000);

  const ScreenQuality(this.label, this.width, this.height, this.fps, this.kbps);
  final String label;
  String hint(AppLocalizations strings) => switch (this) {
    p720fps30 => strings.slowInternet,
    p1080fps60 => strings.smooth,
    p1440fps60 => strings.sharpest,
  };

  final int width;
  final int height;
  final int fps;
  final int kbps;

  VideoParameters get params => VideoParameters(
    dimensions: VideoDimensions(width, height),
    encoding: VideoEncoding(maxBitrate: kbps * 1000, maxFramerate: fps),
  );

  /// The smaller copies sent with it (720p, then 360p), in kbit/s at their normal bitrate: 720p 30 fps has no 720p copy.
  List<int> get copyKbps => [if (this != p720fps30) screenCopyKbps(720, fps), screenCopyKbps(360, fps)];
}

/// The most each shared screen in a call sends, by how many screens are shared in it, to keep the voice server's load
/// down: one can go out at 1440p; with 2–3 they all go out at up to 1080p 60 fps, with 4–10 at up to 720p 60 fps, and
/// with more at 720p 30 fps. A screen already live steps down (and back up) as others start and stop: see
/// VoiceController._limitOwnScreen.
class ScreenLimit {
  const ScreenLimit._(this.label, this.height, this.fps, this.kbps);
  final String label;
  final int height;
  final int fps;
  final int kbps;

  static const none = ScreenLimit._('1440p, 60 fps', 1440, 60, 16000);
  static const p1080fps60 = ScreenLimit._('1080p, 60 fps', 1080, 60, 10000);
  static const p720fps60 = ScreenLimit._('720p, 60 fps', 720, 60, 5000);
  static const p720fps30 = ScreenLimit._('720p, 30 fps', 720, 30, 3000);

  static ScreenLimit forStreams(int streams) => streams <= 1
      ? none
      : streams <= 3
      ? p1080fps60
      : streams <= 10
      ? p720fps60
      : p720fps30;

  int capKbps(int requested) => min(requested, kbps);

  /// Whether a screen shared at [height] and [fps] is sent lower than that under this limit.
  bool lowers(int height, int fps) => height > this.height || fps > this.fps;
}

/// Temporary sender ceiling. WebRTC handles short dips. Only sustained
/// pressure on the full copy calls for fewer pixels, never low FPS alone
/// (a static desktop can legitimately send a single frame).
class ScreenPressure {
  ScreenLimit _limit = ScreenLimit.none;
  int _poor = 0, _clear = 0;
  Duration? _last;

  ScreenLimit cap(ScreenLimit room, {int androidHeat = 0}) {
    final limit = _limit.kbps < room.kbps ? _limit : room;
    // Android captures the whole display. Lose pixels before frame rate
    // when it gets warm. ReplayKit must keep its native size.
    if (androidHeat > 0 && limit.kbps > ScreenLimit.p720fps30.kbps) return ScreenLimit.p720fps30;
    return limit;
  }

  void reset() {
    _limit = ScreenLimit.none;
    _poor = _clear = 0;
    _last = null;
  }

  void sample(Duration now, StreamHealth health, int height, {bool lossy = false}) {
    final last = _last;
    // Room events can ask for fresh stats between the five-second checks.
    if (last != null && now - last < const Duration(seconds: 4)) return;
    if (last != null && now - last > const Duration(seconds: 12)) _poor = _clear = 0;
    _last = now;
    if (!lossy && health.level == StreamLevel.waiting) {
      _poor = _clear = 0;
      return;
    }
    if (lossy || (health.level == StreamLevel.poor && health.heldBack != null)) {
      _clear = 0;
      if (++_poor >= 3 && _limit == ScreenLimit.none) {
        _limit = height > 1080 ? ScreenLimit.p1080fps60 : ScreenLimit.p720fps60;
      }
    } else {
      _poor = 0;
      if (health.heldBack == null) {
        if (++_clear >= 5) _limit = ScreenLimit.none;
      } else {
        _clear = 0;
      }
    }
  }
}

class TalkKey {
  const TalkKey(this.code, this.name);
  final int code;
  final String name;
}

/// A mute or deafen shortcut: a key (in the Windows app a Windows key code, which can be a mouse button; elsewhere
/// Flutter's key id) with the modifiers held with it: Ctrl 1, Shift 2, Alt 4.
class ToggleKey {
  const ToggleKey(this.code, this.mods, this.name);
  final int code;
  final int mods;
  final String name;

  static const ctrl = 1, shift = 2, alt = 4;

  /// "Ctrl+Shift+M".
  String get label =>
      [if (mods & ctrl != 0) 'Ctrl', if (mods & shift != 0) 'Shift', if (mods & alt != 0) 'Alt', name].join('+');

  /// For the Windows app's keyboard hook.
  int get packed => code | mods << 16;

  /// Whether the key never types or edits text (F1 to F24, Print Screen, Scroll Lock, Pause, a mouse button or a media
  /// key), so its shortcut also works while you type in the app.
  bool get typesNothing => Desktop.available
      ? (code >= 0x70 && code <= 0x87) || // F1-F24
            const {0x04, 0x05, 0x06, 0x13, 0x2c, 0x91}.contains(code) || // middle and side buttons, Pause, PrtSc, ScrLk
            (code >= 0xa6 && code <= 0xb7) // browser, volume, media and app keys
      : (code >= LogicalKeyboardKey.f1.keyId && code <= LogicalKeyboardKey.f24.keyId) || _quietKeys.contains(code);

  static final _quietKeys = {
    for (final key in [
      LogicalKeyboardKey.pause,
      LogicalKeyboardKey.printScreen,
      LogicalKeyboardKey.scrollLock,
      LogicalKeyboardKey.audioVolumeMute,
      LogicalKeyboardKey.audioVolumeDown,
      LogicalKeyboardKey.audioVolumeUp,
      LogicalKeyboardKey.mediaPlayPause,
      LogicalKeyboardKey.mediaStop,
      LogicalKeyboardKey.mediaTrackNext,
      LogicalKeyboardKey.mediaTrackPrevious,
    ])
      key.keyId,
  };
}

/// See [VoiceController.speakers].
class SpeakersChanged extends ChangeNotifier {
  void ping() => notifyListeners();
}

/// LiveKit can miss quiet voices. Check for them only when someone is
/// looking at a quiet room on a cool phone. No per-person stats requests.
class PhoneSpeakerLevels {
  PhoneSpeakerLevels(this._heat, ValueListenable<bool> active, VoidCallback read, VoidCallback clear) {
    _timer = VisibleTimer(
      active,
      const Duration(milliseconds: 750),
      read,
      initialVisibility: false,
      onPause: clear,
    );
    _heat.activity.addListener(_sync);
  }

  final PhoneCallHeat _heat;
  late final VisibleTimer _timer;
  bool _needed = false;
  bool get running => _timer.running;

  void update({required bool shown, required bool serverSpeaking}) {
    _needed = shown && !serverSpeaking;
    _sync();
  }

  void _sync() => _timer.shown = _needed && !_heat.warm && !_heat.idle;

  void dispose() {
    _heat.activity.removeListener(_sync);
    _timer.dispose();
  }
}

class VoiceController extends ChangeNotifier {
  VoiceController() {
    if (onPhone) addListener(_syncPhoneScreens);
    if (Desktop.available) addListener(_syncFullSpeed);
    unawaited(_loadPushToTalk());
    // Android's "Sharing your screen" notification has a Stop button (ScreenShareService.kt).
    if (isAndroid) {
      _screenService.setMethodCallHandler((call) async {
        // The notification appears before the video has finished publishing.
        // Stop also cancels that pending share.
        if (call.method == 'stopped') await setScreenShare(false);
      });
    }
    watchIphoneHeadset(_headsetChanged);
    // Echo cancellation follows whether you use headphones ([checkHeadphones]): looked at again when sound devices
    // come or go, and on phones when where sound plays changes.
    // (The Windows app: once the voice library is there, see voice_library.dart. Phones: once main.dart has started the
    // voice engine, see [followDevices].)
    if (!isPhone) VoiceLibrary.whenLoaded(followDevices);
    if (isPhone) PhoneAudio.instance.addListener(_headphonesSoon);
    if (isIOS) PhoneAudio.instance.addListener(_bluetoothMicChanged);
    _headphonesSoon();
  }

  /// Looks at the headphones again when the voice library says a sound device came or went. Its list of devices starts
  /// the voice engine, if nothing has yet.
  void followDevices() => Hardware.instance.onDeviceChange.stream.listen((_) => _headphonesSoon());

  /// Whether sound plays on headphones or a headset (headphones.dart). Echo cancellation is off then (the microphone
  /// can't hear the call, and the canceller only spoils your voice), on otherwise; the Windows app has [windowsEcho].
  bool headphones = false;

  /// This device's own join, unmute and undeafen cues. Other people's sounds
  /// and the previews in Appearance always use the selected theme in full.
  MicSounds micSounds = MicSounds.automatic;

  /// The Windows app: whether echo cancellation is on (a setting, on to start with). Without it, a friend's voice
  /// coming out of your speakers, or loud headphones, gets back into your mic and they hear themselves late.
  bool windowsEcho = true;

  /// Turns echo cancellation in the Windows app on or off (straight away if you're in voice).
  Future<void> setWindowsEcho(bool on) async {
    windowsEcho = on;
    notifyListeners();
    if (Desktop.available && processing.echoCancellation != on) {
      await setProcessing(processing.copyWith(echoCancellation: on));
    }
  }

  Timer? _headphonesTimer;
  Timer? _headphonesPoll;
  Future<void>? _headphonesCheck;
  bool _headphonesAgain = false;

  /// Looks again (soon: devices change several times while one connects) whether you use headphones.
  void _headphonesSoon() {
    _headphonesTimer?.cancel();
    _headphonesTimer = Timer(const Duration(milliseconds: 700), () => unawaited(checkHeadphones()));
  }

  /// Looks whether you use headphones now, and turns echo cancellation off with them and on without (straight away
  /// if you're in voice).
  Future<void> checkHeadphones() async {
    // The Windows app before the voice library is there: nothing to look at yet (joining looks).
    if (!VoiceLibrary.loaded) return;
    // One look at a time; asked again meanwhile (a device was just picked), it looks once more afterwards.
    final running = _headphonesCheck;
    if (running != null) {
      _headphonesAgain = true;
      await running;
      return;
    }
    final done = Completer<void>();
    _headphonesCheck = done.future;
    try {
      do {
        _headphonesAgain = false;
        if (Desktop.available && _headphonesPoll != null) await _followWindowsDefaults();
        final attempt = _joins;
        final now = await usingHeadphones(outputId: outputId, inputId: inputId);
        if (isIOS && attempt != _joins) continue;
        // An iOS route notification can be missed while a game is in
        // front. Software echo control alone can't restore Apple's path.
        if (isIOS && _room != null && now != iphoneGameAudio.value && (!now || now != headphones)) {
          _headsetChanged(now);
        }
        if (now != headphones) {
          headphones = now;
          notifyListeners();
        }
        // The Windows app: your choice in Settings ([windowsEcho]); Windows often can't tell a USB headset from
        // speakers, so it doesn't follow headphones there.
        final echo = Desktop.available ? windowsEcho : !now;
        if (processing.echoCancellation != echo) await setProcessing(processing.copyWith(echoCancellation: echo));
      } while (_headphonesAgain);
    } catch (e) {
      debugPrint('Headphones: $e');
    } finally {
      _headphonesCheck = null;
      done.complete();
    }
  }

  /// iPhone: whether game audio mode was on when you joined. It's then used only while headphones are in, so the
  /// call switches between game audio and call mode when they go in or out ([_headsetChanged]).
  bool _gameAudioAsked = false;
  Timer? _headsetTimer;

  void _headsetChanged(bool headset) {
    if ((_room == null && !connecting) || !_gameAudioAsked || iphoneFix('callMode') || iphoneFix('speakerGame')) return;
    if (headset == iphoneGameAudio.value) {
      _headsetTimer?.cancel();
      _headsetTimer = null;
      return;
    }
    // Repeated reports of the same change mustn't keep delaying it.
    if (_headsetTimer?.isActive == true) return;
    final attempt = _joins;
    bool inCall() => attempt == _joins && (_room != null || connecting);
    late final Timer timer;
    _headsetTimer = timer = Timer(iphoneRouteDelay(headset), () async {
      if (!inCall()) return;
      final before = iphoneGameAudio.value;
      await applyAudioMode(
        gameAudio: true,
        routeChange: true,
        current: () => inCall() && _headsetTimer == timer,
      );
      if (!inCall() || before == iphoneGameAudio.value) return;
      // The microphone picked in the app (phone_audio.dart) is set again in the new mode.
      await PhoneAudio.instance.modeChanged();
      if (!inCall()) return;
      // The voice engine's own noise suppression is on in game audio and off in call mode.
      await _applyEngineProcessing();
      if (iphoneGameAudio.value && iphoneFix('appleVoice')) {
        unawaited(Future<void>.delayed(const Duration(seconds: 1), appleDuckingAgain));
      }
      notifyListeners();
    });
  }

  MicProcessing processing = MicProcessing.recommended();

  // ---- Push to talk. Kept on this device only (another device has other keys), not synced with the account. ----

  /// Push to talk: your microphone is only sent while [talkKey] is held. Off: it's sent whenever you're unmuted.
  bool pushToTalk = false;
  TalkKey? talkKey;

  /// Keeps sending for a moment after the key is let go, so the end of a word isn't cut.
  bool talkReleaseDelay = true;
  static const releaseDelay = Duration(milliseconds: 200);

  /// Whether push to talk hears the key while another window (a game) is in front: only the Windows app can.
  static bool get talkKeyWorksInBackground => Desktop.available;

  bool _talkHeld = false;
  Timer? _releaseTimer;
  bool _keyboardHooked = false;
  AppLifecycleListener? _lifecycle;

  // ---- Mute and deafen shortcuts: pressing one toggles (kept on this device only, like push to talk). ----

  ToggleKey? muteKey;
  ToggleKey? deafenKey;

  /// The Windows app's shortcut for the chat box over a game (ui/game_overlay.dart): heard anywhere in Windows, it
  /// calls [onChatKey].
  ToggleKey? chatKey;
  void Function()? onChatKey;

  Future<void> setChatKey(ToggleKey? key) async {
    chatKey = key;
    notifyListeners();
    await _listenForTalkKey();
    await _saveToggleKey('gameChatKey', key);
  }

  /// While Settings waits for a new shortcut (outside the Windows app): the keys pressed for it don't toggle anything.
  bool pickingKey = false;

  /// Sets ([key]) or clears (null) the mute ([deafen] false) or deafen shortcut.
  Future<void> setToggleKey({required bool deafen, ToggleKey? key}) async {
    if (deafen) {
      deafenKey = key;
    } else {
      muteKey = key;
    }
    notifyListeners();
    await _listenForTalkKey();
    await _saveToggleKey(deafen ? 'deafenKey' : 'muteKey', key);
  }

  static Future<void> _saveToggleKey(String name, ToggleKey? key) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (key == null) {
        await prefs.remove(name);
        await prefs.remove('${name}Mods');
        await prefs.remove('${name}Name');
      } else {
        await prefs.setInt(name, key.code);
        await prefs.setInt('${name}Mods', key.mods);
        await prefs.setString('${name}Name', key.name);
      }
    } catch (e) {
      debugPrint('Saving shortcut: $e');
    }
  }

  static ToggleKey? _loadToggleKey(SharedPreferences prefs, String name) {
    final code = prefs.getInt(name);
    if (code == null || code == 0) return null;
    return ToggleKey(code, prefs.getInt('${name}Mods') ?? 0, prefs.getString('${name}Name') ?? 'Key $code');
  }

  /// A shortcut was pressed: 0 mute, 1 deafen, 2 the in-game chat.
  Future<void> _toggleKeyPressed(int which) async {
    if (which == 2) {
      if (!pickingKey && chatKey != null) onChatKey?.call();
      return;
    }
    final key = which == 0 ? muteKey : deafenKey;
    if (key == null || pickingKey) return;
    // While you type in the app, a key that types or edits does only that, with or without Ctrl, Shift or Alt. F1 and
    // the like still work: with the app open the message box nearly always has the keyboard.
    if (!key.typesNothing && _typingHere() && (!Desktop.available || await Desktop.focused() == true)) return;
    if (which == 0) {
      await toggleMic();
    } else {
      await toggleDeafen();
    }
  }

  /// Whether [event] is the mute or deafen shortcut, with the same Ctrl, Shift and Alt held. Typing anywhere in the
  /// app leaves these keys alone: otherwise the first press would put the cursor in the message box, and every press
  /// after it would count as typing there instead of muting or unmuting.
  bool isToggleShortcut(KeyEvent event) {
    if (muteKey == null && deafenKey == null) return false;
    final keyboard = HardwareKeyboard.instance;
    final mods =
        (keyboard.isControlPressed ? ToggleKey.ctrl : 0) |
        (keyboard.isShiftPressed ? ToggleKey.shift : 0) |
        (keyboard.isAltPressed ? ToggleKey.alt : 0);
    // The Windows app keeps Windows key codes; elsewhere Flutter's key ids.
    final code = Desktop.available ? _windowsKeyCode(event.logicalKey) : event.logicalKey.keyId;
    if (code == null) return false;
    return [muteKey, deafenKey].any((key) => key != null && key.code == code && key.mods == mods);
  }

  /// The Windows key code of a key that types something or is a function key (the ones typing could catch).
  static int? _windowsKeyCode(LogicalKeyboardKey key) {
    final id = key.keyId;
    if (id >= 0x61 && id <= 0x7a) return id - 0x20; // a-z: VK 'A'-'Z'
    if (id >= 0x30 && id <= 0x39) return id; // 0-9
    if (id == 0x20) return 0x20; // Space
    final f = _functionKeys.indexOf(key);
    return f < 0 ? null : 0x70 + f; // VK_F1 onwards
  }

  static final _functionKeys = [
    LogicalKeyboardKey.f1,
    LogicalKeyboardKey.f2,
    LogicalKeyboardKey.f3,
    LogicalKeyboardKey.f4,
    LogicalKeyboardKey.f5,
    LogicalKeyboardKey.f6,
    LogicalKeyboardKey.f7,
    LogicalKeyboardKey.f8,
    LogicalKeyboardKey.f9,
    LogicalKeyboardKey.f10,
    LogicalKeyboardKey.f11,
    LogicalKeyboardKey.f12,
  ];

  static bool _typingHere() {
    final context = FocusManager.instance.primaryFocus?.context;
    return context != null &&
        (context.widget is EditableText || context.findAncestorStateOfType<EditableTextState>() != null);
  }

  /// Whether your microphone is going out right now: unmuted, not deafened, and (in push to talk) the key held.
  bool get sending => micOn && !deafened && (!pushToTalk || _talkHeld) && !serverMuted;

  /// Muted in this server by a moderator (/mute): you can listen, but your microphone can't go out until it ends.
  bool serverMuted = false;

  /// Whether your microphone is on as the buttons show it: not muted by you, nor deafened, nor muted by a moderator.
  bool get micLive => micOn && !deafened && !serverMuted;

  Future<void> _loadPushToTalk() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      screenQuality = ScreenQuality.values.asNameMap()[prefs.getString('screenQuality')] ?? screenQuality;
      if (canTestSingleConnection) singleConnection = prefs.getBool('testSingleConnection') ?? false;
      if (Desktop.available) {
        _screenPreference = ScreenCodec.values.asNameMap()[prefs.getString(_codecKey)] ?? ScreenCodec.auto;
      }
      final noAv1 = prefs.getString('screenAv1None');
      if (noAv1 != null && noAv1 == _av1NoneKey) {
        _codecFailed.add('av1');
        _codecGone.add('av1');
        codecTrouble['av1'] = 'this graphics card has no AV1 encoder';
      }
      // Discard the old absolute override so rate adaptation remains enabled.
      if (prefs.containsKey('screenKbps')) unawaited(prefs.remove('screenKbps'));
      if (prefs.containsKey('highMotionScreen')) unawaited(prefs.remove('highMotionScreen'));
      shareScreenSound = prefs.getBool('screenSound') ?? true;
      if (Desktop.available) {
        sharpenScreen = prefs.getBool('screenSharpen') ?? false;
        gentleSharpen = prefs.getBool('gentleSharpen') ?? false;
        await Desktop.screenSharpen(sharpenScreen, gentle: gentleSharpen);
      }
      // The phone apps have no input mode setting for now (phoneInputMode): always voice activity.
      pushToTalk = (phoneInputMode || !isPhone) && (prefs.getBool('pttOn') ?? false);
      talkReleaseDelay = prefs.getBool('pttDelay') ?? true;
      final code = prefs.getInt('pttKey');
      talkKey = code == null || code == 0 ? null : TalkKey(code, prefs.getString('pttKeyName') ?? 'Key $code');
      muteKey = _loadToggleKey(prefs, 'muteKey');
      deafenKey = _loadToggleKey(prefs, 'deafenKey');
      chatKey = _loadToggleKey(prefs, 'gameChatKey');
      await _listenForTalkKey();
      notifyListeners();
    } catch (e) {
      debugPrint('Push to talk settings: $e');
    }
  }

  Future<void> _savePushToTalk() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('pttOn', pushToTalk);
      await prefs.setBool('pttDelay', talkReleaseDelay);
      if (talkKey == null) {
        await prefs.remove('pttKey');
        await prefs.remove('pttKeyName');
      } else {
        await prefs.setInt('pttKey', talkKey!.code);
        await prefs.setString('pttKeyName', talkKey!.name);
      }
    } catch (e) {
      debugPrint('Saving push to talk: $e');
    }
  }

  Future<void> setPushToTalk({bool? on, TalkKey? key, bool? releaseDelay}) async {
    if (on != null) pushToTalk = on;
    if (key != null) talkKey = key;
    if (releaseDelay != null) talkReleaseDelay = releaseDelay;
    _releaseTimer?.cancel();
    _releaseTimer = null;
    _talkHeld = false;
    notifyListeners();
    await _listenForTalkKey();
    unawaited(_applyMic());
    await _savePushToTalk();
  }

  /// Starts (or stops) listening for the talk key and the mute and deafen shortcuts: the Windows app's own keyboard
  /// hook, else Flutter's keyboard.
  Future<void> _listenForTalkKey() async {
    if (Desktop.available) {
      await _hearTalkKey();
      final toggles = muteKey != null || deafenKey != null || chatKey != null;
      await Desktop.setToggleKeys(
        muteKey?.packed ?? 0,
        deafenKey?.packed ?? 0,
        toggles ? _toggleKeyPressed : null,
        chat: chatKey?.packed ?? 0,
      );
      return;
    }
    final key = pushToTalk ? talkKey : null;
    final listen = key != null || muteKey != null || deafenKey != null;
    if (listen && !_keyboardHooked) {
      HardwareKeyboard.instance.addHandler(_onKey);
      // A key let go while the app isn't in front never reaches it, so leaving the app counts as letting go.
      _lifecycle = AppLifecycleListener(
        onStateChange: (state) {
          if (state != AppLifecycleState.resumed) _talkKeyChanged(false);
        },
      );
      _keyboardHooked = true;
    } else if (!listen && _keyboardHooked) {
      HardwareKeyboard.instance.removeHandler(_onKey);
      _lifecycle?.dispose();
      _lifecycle = null;
      _keyboardHooked = false;
    }
  }

  /// The Windows app hears the talk key only in a call, or while joining one: hearing a mouse button anywhere makes
  /// Windows wait for this app at every movement of the mouse, in every game. [held]: the key counts from now on if
  /// it's down already, as when you join while holding it (not when it has just been picked in Settings).
  Future<void> _hearTalkKey({bool held = false}) {
    final key = pushToTalk && (connected || connecting) ? talkKey : null;
    return Desktop.setPushToTalkKey(key?.code ?? 0, key == null ? null : _talkKeyChanged, held: held);
  }

  bool _onKey(KeyEvent event) {
    if (event is KeyDownEvent && !pickingKey) {
      final keyboard = HardwareKeyboard.instance;
      final mods =
          (keyboard.isControlPressed ? ToggleKey.ctrl : 0) |
          (keyboard.isShiftPressed ? ToggleKey.shift : 0) |
          (keyboard.isAltPressed ? ToggleKey.alt : 0);
      for (final (i, toggle) in [muteKey, deafenKey].indexed) {
        if (toggle != null && toggle.code == event.logicalKey.keyId && toggle.mods == mods) {
          unawaited(_toggleKeyPressed(i));
        }
      }
    }
    final key = talkKey;
    if (!pushToTalk || key == null || event.logicalKey.keyId != key.code) return false;
    if (event is KeyDownEvent) _talkKeyChanged(true);
    if (event is KeyUpEvent) _talkKeyChanged(false);
    return false; // the key still types where you're typing
  }

  void _talkKeyChanged(bool down) {
    if (down) {
      _releaseTimer?.cancel();
      _releaseTimer = null;
      if (_talkHeld) return;
      _talkHeld = true;
    } else {
      if (!_talkHeld || _releaseTimer != null) return;
      if (talkReleaseDelay) {
        _releaseTimer = Timer(releaseDelay, () {
          _releaseTimer = null;
          _talkHeld = false;
          notifyListeners();
          unawaited(_applyMic());
        });
        return;
      }
      _talkHeld = false;
    }
    notifyListeners();
    unawaited(_applyMic());
  }

  // The microphone is switched one change at a time, to what it should be by then (a quickly tapped key mustn't leave
  // it in the wrong state).
  Future<void> _micChange = Future.value();
  bool _micPermission = false;
  bool _restartOnUnmute = false; // a new device or settings selected on push-to-talk standby
  bool _micStopped = false; // muted by closing the microphone (which then has to be reopened)

  /// Your microphone as this app opened it, until it's closed. LiveKit only mutes and stops what it lists as published:
  /// not a microphone it is sending again after a lost connection, which records on (see [_micOnItsWay]).
  LocalAudioTrack? _mic;
  bool _micWaits = false; // what you chose while it was being sent again is done once it's there
  bool _micHushed = false; // silenced by this app (see [_hushMic]), not by LiveKit

  /// Nobody hears you from this moment, also while LiveKit is busy, or before a mute has had its turn.
  void _hushMic() {
    unawaited(setVoiceGoesOut(false));
    // The apps silence your voice in the sound itself (a phone can go on sending its screen's sound with it).
    if (!appMicrophone) _silenceMic();
  }

  void _silenceMic() {
    final mic = _mic;
    if (mic == null || mic.muted) return;
    _micHushed = true;
    unawaited(mic.disable());
  }

  void _voiceAgain() {
    unawaited(setVoiceGoesOut(true));
    _micThrough();
  }

  /// Undoes [_silenceMic]. A muted phone may need it for its screen's sound alone: your voice stays silenced.
  void _micThrough() {
    if (!_micHushed) return;
    _micHushed = false;
    final mic = _mic;
    // One that was just opened is let through once it has settled (see [_unsilenceMic]).
    if (mic != null && !mic.muted && !_micStartup.warming(mic)) unawaited(mic.enable());
  }

  /// An unmute that ended while LiveKit was sending your microphone again told the voice server about the old one: it
  /// has the new one as muted, and nobody hears you.
  static bool _micMisheard(LocalTrackPublication? it) => it != null && it.muted && it.track?.muted == false;

  /// Whether LiveKit is still sending your microphone again after a lost connection. It can't be muted then, as it isn't
  /// listed: it's silent at once, and the rest waits until it's there. A second microphone opened meanwhile would be
  /// heard after you muted the first. False when a new one is there sooner than this one: it was closed by a mute, or
  /// the connection was lost once more and LiveKit has lost sight of it.
  bool _micOnItsWay(LocalParticipant local, {required bool live}) {
    final mic = _mic;
    if (mic == null || local.getTrackPublicationBySource(TrackSource.microphone) != null) return false;
    if (live && (!reconnecting || _micStopped || !mic.isActive)) {
      _mic = null;
      _micWaits = false;
      unawaited(_closeTrack(mic));
      return false;
    }
    _micWaits = true;
    if (!live) {
      _silenceMic();
    } else if (sending) {
      _voiceAgain();
    } else {
      _micThrough();
    }
    return true;
  }

  /// Stops recording or filming, also when LiveKit doesn't list the track.
  static Future<void> _closeTrack(LocalTrack track) async {
    try {
      await track.stop();
      if (!track.isDisposed) await track.dispose();
    } catch (e) {
      debugPrint('Closing ${track.source}: $e');
    }
  }

  // A change asked for while one is already waiting to run joins it (it reads the state when it starts), so a burst of
  // presses doesn't queue a microphone restart per press.
  Future<void>? _micWaiting;
  Future<void> _applyMic() {
    // A broadcast can still be reading the phone's mic while a previous
    // track change is pending. Silence it immediately on key release or mute.
    if (!sending) _hushMic();
    if (_micWaiting case final waiting?) return waiting;
    late final Future<void> change;
    change = _micChange.then((_) {
      if (_micWaiting != change) return null; // for a call you have switched from since (see [join])
      _micWaiting = null;
      return _applyMicNow();
    });
    return _micWaiting = _micChange = change;
  }

  Future<void> _applyMicNow() async {
    final room = _room;
    final local = room?.localParticipant;
    if (room == null || local == null) return;
    _announce(local);
    final want = sending;
    final mic = _mic;
    try {
      if (serverMuted) {
        // LiveKit has taken the microphone off already; stop recording too. Nothing may be published meanwhile.
        if (_micOnItsWay(local, live: false)) return;
        await closeMicrophone(local, stopped: _micStopped);
        _micStopped = true;
        return;
      }
      if (Desktop.available && micLive) {
        // A listen-only join or a long mute never needs to hold a model.
        // Push-to-talk keeps capture active between key presses.
        await setAppMicCleanup(processing.noiseStrength, _noiseEngine);
        if (_room != room || !micLive || want != sending) return;
      }
      if (isPhone && !_micPermission && (want || (pushToTalk && micOn && !deafened))) {
        final allowed = await _phoneMicrophonePermission(request: true);
        if (_room != room) return;
        _micPermission = allowed;
        if (!allowed) {
          micOn = false;
          _announce(local);
          notifyListeners();
          onMicError?.call('Allow microphone access in your phone’s settings, then unmute to try again.');
          return;
        }
        // The user may have muted or left while the system permission sheet was up.
        if (isAndroid) await _androidSession.enableMicrophone();
        if (_room != room || !micOn || deafened || serverMuted || want != sending) return;
      }
      if (_micOnItsWay(local, live: want || _screenSoundOn)) return;
      final publication = local.getTrackPublicationBySource(TrackSource.microphone);
      if ((want || _screenSoundOn) && _micMisheard(publication)) {
        // LiveKit only tells the voice server of a change, so it gets one. The microphone itself stays on.
        // ignore: invalid_use_of_internal_member
        publication!.track!.updateMuted(true, shouldNotify: false);
        // ignore: invalid_use_of_internal_member
        publication.track!.updateMuted(false, shouldSendSignal: true);
      }
      // The publication itself only says so a moment after its track, too late for a change that comes right after one.
      final muted = publication?.track?.muted ?? false;
      // An ordinary unmute reopens capture. Some audio drivers keep the same
      // processor, including its old open gate. Push-to-talk keeps capture live.
      final reopening = (_micStopped || _restartOnUnmute) && muted && (want || _screenSoundOn);
      // When sharing the phone's sound the track can already be live at unmute.
      final liveCue = _screenSoundOn && want && publication != null && _micStartup.waitingForSound;
      bool current() => _room == room && !serverMuted && (sending || _screenSoundOn);
      // Re-read the current key and mute state when the timer expires.
      // An early press mustn't bypass the fallback, or replay after release.
      if (!reopening && muted && _micStartup.warming(publication?.track) && current()) return;
      if (appMicrophone && (reopening || liveCue)) {
        await _micStartup.settle();
        if (!current()) return;
      }
      // Stopping a screen share mustn't reopen a muted mic. The phone's
      // broadcast writer also reads this flag when no screen is shared.
      if (sending) {
        _voiceAgain();
      } else if (_screenSoundOn) {
        _micThrough();
      }
      if (reopening) {
        final track = publication?.track;
        if (!current()) return;
        _micStartup.cancelWait();
        if (appMicrophone && track is LocalAudioTrack) {
          if (!_micStartup.attached) {
            // restartTrack replaces the sender with an enabled microphone.
            // If we can't arm a guard first, publish a disabled one instead.
            await local.removePublishedTrack(publication!.sid);
            if (!current()) return;
            await _publishMic(room, local);
          } else {
            final ready = await _micStartup.prepareUnmute(
              track,
              options: () => _captureOptions(room),
              current: current,
              changes: this,
            );
            if (!ready || !current()) return;
            await publication!.unmute(stopOnMute: false);
          }
          _micStopped = _restartOnUnmute = false;
          return;
        }
        if (track is LocalAudioTrack) track.currentOptions = _captureOptions(room);
        await publication!.unmute(stopOnMute: true);
        _micStopped = _restartOnUnmute = false;
        return;
      }
      if (_screenSoundOn) {
        // A phone sharing its screen's sound: it goes out in the microphone's stream, so the microphone stays on and
        // only your voice is silenced (above) while you're muted, deafened or not holding the talk key.
        if (publication == null) {
          await _publishMic(room, local);
        } else if (muted) {
          await publication.unmute(stopOnMute: _micStopped);
        }
        _micStopped = false;
        return;
      }
      if (pushToTalk && micOn && !deafened) {
        // In push to talk the microphone stays open between presses and is only silenced, so your first word isn't
        // lost while it reopens. Joining publishes it silenced, ready for the key.
        if (publication == null) {
          await _publishMic(room, local);
        } else if (want) {
          await publication.unmute(stopOnMute: _micStopped);
        } else {
          await publication.mute(stopOnMute: false);
          // A mic closed by a previous regular mute still needs a restart on the next press.
          return;
        }
        _micStopped = false;
        return;
      }
      if (publication == null && want) {
        await _publishMic(room, local);
        _micStopped = false;
        return;
      }
      if (!want) {
        await closeMicrophone(local, stopped: _micStopped);
        _micStopped = true;
      } else if (muted) {
        await publication!.unmute();
        _micStopped = false;
      }
    } catch (e) {
      debugPrint('Microphone: $e');
      // One you no longer want has its own turn right after this.
      if (_room != room || e is _NoLongerWanted) return;
      if ((want || pushToTalk) && micOn && !deafened && !serverMuted && !local.isMicrophoneEnabled()) {
        // A refused microphone used to leave the button showing an open mic.
        // Stay in the call to listen and let Unmute try the device again.
        micOn = false;
        // The phone's screen sound can still open it: without your voice.
        _hushMic();
        _announce(local);
        notifyListeners();
        onMicError?.call(microphoneProblem(e));
      }
    } finally {
      if (mic != null && (_room != room || !identical(mic, _mic))) {
        // You left, or a moderator muted you, while the browser was opening it again: it was closed before it was there.
        unawaited(_closeTrack(mic));
      }
      if (_room == room && !appMicrophone && !sending) {
        // Muted while the browser was still opening it: that mute's own turn can come a moment later (see [_toggled]).
        _silenceMic();
      }
      // Phones keep it until the call ends, so unmuting never waits for the model.
      if (Desktop.available && _room == room && !micLive) releaseMicCleanup(standby: true);
    }
  }

  // How long a newly opened microphone without its own startup gate sends silence. Joining plays a chime, and
  // noise suppression and echo cancelling need a moment to learn your room. Until then the chime and a burst of
  // hiss went out. Worse, the voice service's silence saving (DTX) then had the others' apps keep playing that hiss
  // as "comfort noise" until you next spoke, for seconds. The microphone records (and learns) meanwhile.
  final _micStartup = MicStartup();

  void _openingSound(MicCue cue) {
    final mode = appMicrophone ? micSounds : MicSounds.full;
    final chime = Sounds.instance.opening(cue, mode, headphones: headphones);
    if (cue == MicCue.join) _filter?.joining(chime);
    _micStartup.opening(chime, headphones: headphones);
  }

  AudioCaptureOptions _captureOptions(Room room) => processing.captureOptions(
    deviceId: _micId,
    filter: _filters[room],
    nativeCleanup: _micStartup.attached,
  );

  /// Opens and publishes the microphone, already silent if waiting for the push-to-talk key.
  Future<void> _publishMic(Room room, LocalParticipant local) async {
    MicTarget target() {
      if (_room != room || serverMuted) return MicTarget.closed;
      if (sending || _screenSoundOn) return MicTarget.live;
      if (pushToTalk && micOn && !deafened) return MicTarget.standby;
      return MicTarget.closed;
    }

    if (target() == MicTarget.closed) return;
    _micStartup.cancelWait();
    final filter = _filters[room];
    filter?.set(strength: processing.noiseStrength, chain: processing.chain);
    bool current() => target() != MicTarget.closed;
    LocalAudioTrack? opening;
    try {
      final guarded = await _micStartup.startCapture(() async {
        final track = opening = await LocalAudioTrack.create(_captureOptions(room));
        if (current()) await track.start();
      }, current: current);
      final track = opening;
      if (track == null) return;
      if (!track.isActive || !current()) {
        await closeUnusedMicrophone(track);
        return;
      }
      // A processor can appear (or be replaced) while permission is pending.
      if (appMicrophone) await MicStartup.updateLive(track, _captureOptions(room));
      if (_room == room) _mic = track;
      await publishMicrophone(
        local: local,
        track: track,
        target: target,
        guarded: guarded || (filter?.guardsStart ?? false),
        unsilence: () => _unsilenceMic(room, track),
        publish: () => _send(local, track, wanted: current, () => local.publishAudioTrack(track)),
      );
      if (identical(track, _mic) && track.isDisposed) _mic = null; // muted before it was there
      if (_room == room) _restartOnUnmute = false;
    } catch (_) {
      if (identical(opening, _mic)) _mic = null;
      await opening?.stop();
      rethrow;
    }
  }

  /// What this call sent last, once it's there, and what the voice server has yet to hear was taken out again.
  static final _sent = Expando<Future<void>>(), _takenOut = Expando<Future<void>>();

  /// Sends a microphone, camera or screen, one after another as LiveKit does itself. LiveKit tells the voice server where
  /// a track is while it asks whether it may be sent, and leaves that place in the connection when nobody answers (the
  /// connection was lost just then, or a moderator muted you). The voice server gives such a place to the next track of
  /// its kind: nobody would hear that microphone, or see that camera or screen, until you leave the call. So the place is
  /// taken out, and the next one waits until the voice server knows.
  /// What isn't [wanted] any more by then (you muted or left, or a moderator muted you) stops waiting and isn't sent.
  Future<T> _send<T>(LocalParticipant local, LocalTrack track, Future<T> Function() publish,
      {required bool Function() wanted}) async {
    final before = _sent[local];
    final done = Completer<void>();
    _sent[local] = done.future;
    try {
      await before;
      // After a lost connection LiveKit first sends again what it had. This would come right behind it, and get the place
      // of one that couldn't be sent.
      // ignore: invalid_use_of_internal_member
      for (var i = 0; i < 300 && reconnecting && wanted() && !local.room.engine.isClosed; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      if (_takenOut[local] case final told?) await told;
      // The voice server wouldn't answer any more, and what you send next, also in the next call, would wait for that.
      if (!wanted()) throw const _NoLongerWanted();
      return await publish();
    } catch (_) {
      _takeOut(local, track);
      rethrow;
    } finally {
      done.complete();
    }
  }

  /// Takes out the place of a [track] that couldn't be sent (see [_send]). Call it before the track is closed.
  void _takeOut(LocalParticipant local, LocalTrack track) {
    // ignore: invalid_use_of_internal_member
    final room = local.room, pc = room.engine.publisher?.pc;
    final sender = track.sender;
    // Without its track it was taken out already.
    if (_room != room || pc == null || sender?.track == null) return;
    if (local.trackPublications.values.any((p) => identical(p.track, track))) return;
    _tellTakenOut(local, () async {
      debugPrint('Taking out a ${track.source.name} that could not be sent');
      await pc.removeTrack(sender!);
      if (track is LocalVideoTrack) unawaited(_freeEndedVideos(room));
    });
  }

  /// Has the voice server told of what [remove] takes out of the connection. Nothing new is sent until it knows.
  void _tellTakenOut(LocalParticipant local, [Future<void> Function()? remove]) {
    final before = _takenOut[local];
    late final Future<void> told;
    told = _takenOut[local] = () async {
      try {
        await remove?.call();
        // ignore: invalid_use_of_internal_member
        await _answered(local.room);
      } catch (e) {
        debugPrint('Taking out: $e'); // it was in a connection that is gone
      }
      await before;
      if (identical(_takenOut[local], told)) _takenOut[local] = null;
    }();
  }

  /// Once the voice server has answered what changed in the connection just now, or that connection is gone. At most 10 s:
  /// what comes next has to try some time, and is no worse off then than without this.
  Future<void> _answered(Room room) async {
    // ignore: invalid_use_of_internal_member
    final engine = room.engine, publisher = engine.publisher;
    if (publisher == null) return;
    // ignore: invalid_use_of_internal_member
    final asked = publisher.latestOfferId;
    var answered = false;
    // ignore: invalid_use_of_internal_member
    final stop = engine.signalClient.events.on<SignalAnswerEvent>((e) {
      // An old voice server doesn't say which question it answers.
      if (e.offerId == 0 || e.offerId > asked) answered = true;
    });
    // ignore: invalid_use_of_internal_member
    await engine.negotiate();
    // ignore: invalid_use_of_internal_member
    for (var i = 0; i < 200 && !answered && _room == room && engine.publisher == publisher; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    await stop();
  }

  /// The microphone and the speakers/headphones picked in Settings (their device ids); null for the system's default.
  String? _inputId;
  String? _outputId;
  int _deviceRevision = 0;

  // A phone chooses for itself; a device picked once in a phone's browser may be gone the next time (its ids
  // change), and asking for a missing one leaves you with no microphone at all.
  String? get inputId => onPhone ? null : _inputId;
  set inputId(String? id) {
    _deviceRevision++;
    _inputId = id;
  }
  String? get outputId => onPhone ? null : _outputId;
  set outputId(String? id) {
    _deviceRevision++;
    _outputId = id;
    unawaited(Desktop.screenSoundDevice(id)); // a shared screen's sound follows it (see [Desktop.screenSoundDevice])
  }

  /// The microphones (input) or speakers/headphones (output) this device has. In a browser their names only show once
  /// the site may use the microphone, so that's asked first.
  Future<List<MediaDevice>> devices({required bool input}) async {
    await VoiceLibrary.load();
    var list = await (input ? Hardware.instance.audioInputs() : Hardware.instance.audioOutputs());
    if (kIsWeb && list.every((d) => d.label.isEmpty)) {
      try {
        // Opening the microphone for a moment asks for permission; then the names are there.
        final probe = await LocalAudioTrack.create();
        await probe.stop();
        await probe.dispose();
        list = await (input ? Hardware.instance.audioInputs() : Hardware.instance.audioOutputs());
      } catch (_) {}
    }
    // Browsers list "Default" and "Communications" as devices of their own; the app offers its own "System default".
    return [
      for (final d in list)
        if (d.deviceId.isNotEmpty && d.deviceId != 'default' && d.deviceId != 'communications') d,
    ];
  }

  /// Switches the microphone ([input]) or the speakers/headphones to [device] (null: the system's default), straight
  /// away if you're in voice.
  Future<void> setDevice({required bool input, MediaDevice? device}) async {
    await VoiceLibrary.load();
    if (input) {
      inputId = device?.deviceId;
    } else {
      outputId = device?.deviceId;
    }
    _discardPrepared(); // a room got ready ahead with the old device
    notifyListeners();
    final room = _room;
    if (room != null && (input || appMicrophone)) {
      // Wait until any opening mic is published before switching. Skip superseded requests.
      final change = _micChange.then((_) async {
        if (_room == room && (input ? inputId : outputId) == device?.deviceId) {
          await _switchDevice(room, input, device);
        }
      });
      _micChange = change.catchError((Object e) => debugPrint('Mic switch: $e'));
      return _micChange;
    }
    await _switchDevice(room, input, device);
  }

  Future<void> _switchDevice(Room? room, bool input, MediaDevice? device, {bool following = false}) async {
    bool selected() => _room == room && (input ? inputId : outputId) == (following ? null : device?.deviceId);
    if (!selected()) return;
    // In a call, a newly opened microphone is protected as when joining (see [MicStartup]): its
    // noise suppression starts over and sent a loud hiss that faded over a few seconds. In the apps, new speakers start
    // the voice engine's clean-up over too (the native mic chain also holds the sound back then).
    final mic = (input || !kIsWeb) && room != null ? _localMic(room.localParticipant) : null;
    if (input && mic != null && device == null) {
      await _refreshWindowsMic();
      if (!selected()) return;
    }
    if (input && mic != null && mic.muted) {
      // LiveKit also restarts a muted track when selecting a browser device.
      // Keep the user's choice for the next press or unmute instead.
      if (following) _windowsMic = device!.deviceId;
      _restartOnUnmute = await MicStartup.restart(mic, _captureOptions(room!));
      if (!following) unawaited(checkHeadphones());
      return;
    }
    final settled = mic != null && await _micStartup.settle();
    if (!selected()) return;
    final warming = _micStartup.warming(mic);
    if (mic != null) _micStartup.cancelWait();
    final previous = _windowsMic;
    if (following && input) _windowsMic = device!.deviceId;
    if (mic != null && !settled) await mic.disable().catchError((Object _) => false);
    try {
      if (device == null) {
        // Back to the default: reopen the microphone without a device, or let the system choose the output again.
        if (input) {
          if (mic != null) {
            _restartOnUnmute = await MicStartup.restart(mic, _captureOptions(room!));
          }
        } else {
          final fallback = await _defaultOutput() ?? (await devices(input: false)).firstOrNull;
          if (fallback != null && selected()) {
            await (room?.setAudioOutputDevice(fallback) ?? Hardware.instance.selectAudioOutput(fallback));
            if (Desktop.available && _room == room) _windowsOutput = fallback.deviceId;
          }
        }
      } else if (room != null) {
        await (input ? room.setAudioInputDevice(device) : room.setAudioOutputDevice(device));
        if (!input && Desktop.available && _room == room) _windowsOutput = device.deviceId;
      } else if (!kIsWeb) {
        await (input ? Hardware.instance.selectAudioInput(device) : Hardware.instance.selectAudioOutput(device));
      }
    } catch (e) {
      if (following && input && _room == room) _windowsMic = previous;
      debugPrint('Switching audio device: $e');
    }
    // The SDK may finish opening a replacement track after the old room disconnected.
    if (input && room != null && _room != room) {
      await mic?.stop();
      return;
    }
    if (_room != room) return;
    // The device switch may have replaced the native processor. Confirm it is still guarding the mic.
    final guarded = mic != null && await _micStartup.settle();
    if (_room != room) return;
    if (mic != null) {
      syncTrackStats(mic);
      if (appMicrophone && !mic.muted) await MicStartup.updateLive(mic, _captureOptions(room!));
      if (_room != room) return;
      if (!guarded && _filters[room!]?.guardsStart != true) {
        _unsilenceMic(room, mic);
      } else if ((warming || !settled) && !serverMuted && !mic.muted && (sending || _screenSoundOn)) {
        await mic.enable();
      }
    }
    if (!following) unawaited(checkHeadphones()); // echo cancellation follows the new device
  }

  /// Last resort for an engine with no speech guard. A standby mic is
  /// unmuted only if the talk key is still held at the end of startup.
  void _unsilenceMic(Room room, LocalAudioTrack mic) {
    if (_room != room) return;
    unawaited(mic.disable().catchError((Object _) => false));
    _micStartup.waitForCleanup(mic, () {
      if (_room != room || serverMuted || !(sending || _screenSoundOn)) return;
      if (!identical(mic, _mic)) return;
      if (mic.muted) {
        unawaited(_applyMic());
      } else {
        unawaited(mic.enable().catchError((Object _) => false));
      }
    });
  }

  /// On PCs and phones the speakers are chosen for the whole app (in a browser, per call, through the room's options).
  /// With "System default" in Windows, the voice engine (WebRTC) plays calls on Windows' default *communications*
  /// device, not the one other apps play on. On some PCs that's a Bluetooth headset's call side (hands-free), which
  /// turns the headset's sound down and worse for everything as soon as someone else joins, or a stream Windows
  /// counts as a call and turns other sounds down for. So the app plays on Windows' usual default device, like other
  /// apps do. Null elsewhere, or where it isn't among the engine's devices.
  Future<MediaDevice?> _defaultOutput() async {
    if (!VoiceLibrary.loaded) return null;
    if (!Desktop.available) return null;
    final id = await Desktop.defaultDeviceId(input: false);
    if (id == null) return null;
    return (await Hardware.instance.audioOutputs()).where((d) => d.deviceId == id).firstOrNull;
  }

  /// Windows' default microphone (see [_defaultOutput]): with "System default", the voice engine would otherwise
  /// open the first microphone in its list, or with its own echo canceller Windows' *communications* one. Read before
  /// joining; null elsewhere.
  String? _windowsMic;
  String? _windowsOutput;

  /// Follow the user's normal Windows defaults during a call, even if a
  /// new default was already plugged in. The regular headset check coalesces
  /// notifications. Don't restart capture for unrelated device events.
  Future<void> _followWindowsDefaults() async {
    final room = _room;
    if (room == null) return;
    final revision = _deviceRevision;
    bool current() => _room == room && _deviceRevision == revision && _headphonesPoll != null;
    final next = await changedWindowsDefaults(
      followInput: inputId == null,
      followOutput: outputId == null,
      lastInput: _windowsMic,
      lastOutput: _windowsOutput,
      read: Desktop.defaultDeviceId,
      enumerate: Hardware.instance.enumerateDevices,
    );
    if (!current() || (next.input == null && next.output == null)) return;
    return _micChange = _micChange.then((_) async {
      if (current() && next.output != null && _windowsOutput != next.output!.deviceId) {
        await _switchDevice(room, false, next.output, following: true);
      }
      if (current() && next.input != null && _windowsMic != next.input!.deviceId) {
        await _switchDevice(room, true, next.input, following: true);
      }
    }).catchError((Object error) => debugPrint('Windows audio devices: $error'));
  }

  Future<String?> _refreshWindowsMic() async =>
      _windowsMic = Desktop.available ? await Desktop.defaultDeviceId(input: true) : null;

  /// The microphone to open: the one picked in Settings, else Windows' default (in the Windows app).
  String? get _micId => inputId ?? _windowsMic;

  Future<void> _useChosenOutput() async {
    if (!VoiceLibrary.loaded) return;
    if (kIsWeb) return;
    try {
      final id = outputId;
      final room = _room;
      if (Desktop.available) {
        // Only the id counts, and the voice engine finds it by itself (an error if it isn't there). Its list to look
        // it up in goes through every microphone, speaker and camera, all on the window's thread.
        final want = id ?? await Desktop.defaultDeviceId(input: false);
        if (want == null || want.isEmpty || _room != room || id != outputId) return;
        final hardware = Hardware.instance;
        final before = hardware.selectedAudioOutput;
        final device = MediaDevice(want, '', 'audiooutput', null);
        try {
          await hardware.selectAudioOutput(device);
        } catch (_) {
          // LiveKit takes it as the one in use before asking.
          if (identical(hardware.selectedAudioOutput, device)) hardware.selectedAudioOutput = before;
          return;
        }
        if (_room == room && id == outputId) _windowsOutput = want;
        return;
      }
      final device = id == null
          ? await _defaultOutput()
          : (await Hardware.instance.audioOutputs()).where((d) => d.deviceId == id).firstOrNull;
      if (device == null || _room != room || id != outputId) return;
      await Hardware.instance.selectAudioOutput(device);
    } catch (_) {}
  }

  Room? _room;
  EventsListener<RoomEvent>? _events;

  /// The iPhone: whether anybody sees your shared screen, for its screen extension.
  final _screenViewers = ScreenViewers();
  EventsListener? _screenAsked;
  String? roomId;
  String? roomName;
  String? groupId;
  bool connecting = false;
  bool reconnecting = false;

  /// When you got into the call you're in (for its timer).
  DateTime? since;
  bool micOn = true;
  bool deafened = false;
  String? error;
  ValueChanged<String>? onMicError;

  /// Your screen went live, but its sound couldn't be sent.
  VoidCallback? onScreenSilent;

  /// A cached pass can expire if the device clock changed, or while a permission prompt was open.
  /// Only the app server can issue a replacement. A refusal there (e.g. the room filled up) stands.
  static Future<void> connectWithPass(
    VoicePass pass, {
    required Future<void> Function(VoicePass) connect,
    required Future<VoicePass> Function() renew,
    required bool Function() current,
    bool single = false,
    Future<bool> Function()? mediaReleased,
  }) async {
    try {
      await connect(pass);
    } on LiveKitException catch (error) {
      if (!current()) return;
      if (error is ConnectException && error.reason == ConnectionErrorReason.NotAllowed && error.statusCode == 401) {
        pass = await renew();
        if (!current()) return;
      } else if (!VoiceJoin.retryWithStandard(error, single: single)) {
        rethrow;
      } else if (error is! ConnectException && mediaReleased != null) {
        if (!await mediaReleased()) rethrow;
        if (!current()) return;
      }
      // A single retry also covers a voice server that didn't answer in time.
      await connect(pass);
    }
  }

  static String joinProblem(Object error) {
    if (error is ApiException) return error.message;
    if (error is ConnectException) {
      switch (error.reason) {
        case ConnectionErrorReason.NotAllowed:
          return 'Voice access was refused. Try joining again to get a new pass.';
        case ConnectionErrorReason.Timeout:
          return 'Voice connection timed out. Check your connection or try a different network.';
        case ConnectionErrorReason.InternalError:
        case ConnectionErrorReason.ServiceNotFound:
          return 'The voice server is unavailable. Try again in a moment.';
      }
    }
    if (error is TimeoutException || error is MediaConnectException) {
      return 'Couldn’t connect to voice. Check your connection or try a different network.';
    }
    return 'Couldn’t join voice. Check your audio settings and try again.';
  }

  static String microphoneProblem(Object error) {
    final text = error.toString().toLowerCase();
    if (text.contains('notallowed') || text.contains('permission') || text.contains('denied')) {
      return kIsWeb
          ? 'Allow microphone access in your browser’s site settings, then unmute to try again.'
          : 'Allow microphone access in your device settings, then unmute to try again.';
    }
    if (text.contains('notfound') || text.contains('no audio input')) {
      return 'No microphone found. Connect a microphone or choose another input in Settings, then unmute.';
    }
    return 'Couldn’t start your microphone. Check your audio input in Settings, then unmute to try again.';
  }
  Set<String> _blocked = {};

  /// Called once you've hung up (the app tells the server, so others see you gone sooner). [switching]: you're going
  /// straight into another room (a click or a move), so the server isn't told: its "this device left voice" would
  /// take you out of the new room too if you got into it first.
  void Function(String roomId, {required bool switching, required bool dmCall})? onLeft;

  /// Called once you're connected to a room (the app tells the server, so others see you there at once).
  void Function(String roomId, ({bool micOff, bool deafened})? initial)? onJoined;
  void Function(String)? onJoinTiming;

  /// Called when a room's connection was closed without you ever being in it: you hung up or picked another room
  /// while it was still connecting, or it failed part-way. The voice server may have had you in it for a moment, so
  /// the app tells the server, and nobody keeps seeing you there. [dmCall]: it was a DM's or group chat's call.
  void Function(String roomId, {required bool dmCall})? onJoinDropped;

  /// Alone in a voice room (nobody else in it) for [aloneLimit], you're taken out of voice. [aloneWarning] before
  /// that, a popup asks whether you're still there ("Stay" starts the time again). Not in calls (they ring instead).
  static const aloneLimit = Duration(minutes: 5);
  static const aloneWarning = Duration(minutes: 1);

  /// When you'll be taken out of voice for being alone, while the "Still there?" popup is up; null otherwise.
  final aloneLeaveAt = ValueNotifier<DateTime?>(null);

  /// Shows the "Still there?" popup (the app's screen does it; it closes itself when [aloneLeaveAt] goes null).
  void Function()? onAloneWarning;

  /// Shows that you were taken out of voice because nobody else was in it.
  void Function()? onLeftAlone;
  Timer? _aloneTimer;

  // Whether you're alone in a server room's voice right now. Not while reconnecting: a full reconnect makes LiveKit
  // report everyone else as gone, then puts them back without saying they came (no ParticipantConnectedEvent), so
  // the time alone ran on while people were talking and they were taken out (ticket #10).
  bool get _alone {
    final room = _room;
    return room != null && !dmCall && !reconnecting && room.remoteParticipants.isEmpty;
  }

  void _checkAlone() {
    if (!_alone) {
      _stopAloneTimer();
    } else {
      _aloneTimer ??= Timer(aloneLimit - aloneWarning, _warnAlone);
    }
  }

  void _warnAlone() {
    // Looked at again: someone may be back without an event saying so.
    _aloneTimer = null;
    if (!_alone) {
      _checkAlone();
      return;
    }
    _aloneTimer = Timer(aloneWarning, () => unawaited(_leaveAlone()));
    aloneLeaveAt.value = DateTime.now().add(aloneWarning);
    onAloneWarning?.call();
  }

  Future<void> _leaveAlone() async {
    final alone = _alone;
    _stopAloneTimer();
    if (!alone) {
      _checkAlone();
      return;
    }
    await leave();
    onLeftAlone?.call();
  }

  /// Tells the server you chose to stay (it takes people alone too long out itself; see server/alone.mjs).
  void Function(String roomId)? onStayAlone;

  /// "Stay" in the "Still there?" popup: the time alone starts again, here and on the server.
  void stayAlone() {
    _stopAloneTimer();
    _checkAlone();
    final id = roomId;
    if (_room != null && !dmCall && id != null) onStayAlone?.call(id);
  }

  void _stopAloneTimer() {
    _aloneTimer?.cancel();
    _aloneTimer = null;
    aloneLeaveAt.value = null;
  }

  // The room you just left and when: your name is hidden there at once, before the server catches up.
  String? _leftRoom;
  DateTime? _leftAt;
  bool justLeft(String roomId) => _leftRoom == roomId && leftEnds != null;

  /// When [justLeft] is over; null if you didn't just leave a room.
  DateTime? get leftEnds {
    final end = _leftRoom == null ? null : _leftAt?.add(leftShown);
    return end != null && end.isAfter(DateTime.now()) ? end : null;
  }

  @visibleForTesting
  static Duration leftShown = const Duration(seconds: 15);

  /// Goes up each time this says something changed, like [AppState.rev].
  int rev = 0;

  @override
  void notifyListeners() {
    rev++;
    super.notifyListeners();
  }

  // Made ahead of time so joining is quicker: a voice pass for each room of the open group, and a connection to the
  // voice service that's already been looked up.
  final _passes = VoicePassCache();

  /// Forgets a pass fetched ahead for a room, so joining it asks the server again (a room with a people limit).
  void dropPass(String roomId) => _passes.drop(roomId);

  /// Passes and prepared rooms belong to the account that fetched them.
  void forgetSession() {
    _passes.clear();
    _discardPrepared();
  }
  Room? _prepared;
  MicProcessing? _preparedWith;

  // Phones rely on the server's speaker events during conversation. Only
  // a quiet room needs the extra check for voices the server missed.
  Timer? _levelTimer;
  PhoneSpeakerLevels? _phoneLevels;
  int _callViews = 0;
  int _levelRevision = 0;
  Set<String> _talking = {};

  /// Changes when someone starts or stops talking, and only then: just what shows who's talking (the people in a
  /// call) listens to it. On the controller itself it rebuilt the whole app and chat several times a second in a
  /// call, which made phones stutter.
  final speakers = SpeakersChanged();
  final _lastLoud = <String, DateTime>{};
  final _energy = <String, (num, num)>{};
  bool _measuring = false;
  int _levelTick = 0;
  // Windows: your own ring follows the sound you send, read 20 times a second straight from the app's sound chain
  // (micLoudAgo), instead of WebRTC's stats 4 times a second, which made it light up late. Live while that works.
  Timer? _ownLevelTimer;
  bool _ownLevelLive = false;
  bool _readingOwn = false;
  static const _loudEnough = 0.012; // average loudness (0–1) that counts as talking; background hiss is far below
  static const _hold = Duration(milliseconds: 450); // stays lit between words

  bool get connected => _room != null;
  @visibleForTesting
  Future<void> simulateReconnect({required bool full}) async {
    await _room?.sendSimulateScenario(fullReconnect: full, signalReconnect: !full);
  }

  /// How long a message takes to the voice server and back, in milliseconds; null until it's been measured.
  ///
  /// Taken from the call's own connection (WebRTC times it natively, see [_measureLoss]). LiveKit's signal ping is only
  /// the fallback: it's timed in the app, so whenever the app was busy for a moment (a picture being sent, a long
  /// session on a slow tablet) the wait showed as ping, and one bad sample stayed up until the next (1.5 s spikes).
  int? get ping {
    final media = _mediaPing;
    if (media != null) return media;
    // LiveKit measures it (a ping to its server every few seconds) but only offers it internally; the package's
    // version is pinned, so a change there shows up when it's upgraded.
    // ignore: invalid_use_of_internal_member
    final rtt = _room?.engine.signalClient.rtt ?? 0;
    return rtt > 0 ? rtt : null;
  }

  int? _mediaPing; // ms, the call connection's round trip, from WebRTC's stats every [_lossEvery]; null if not known

  /// The round trip of the call's connection in use, in ms: the best of its connections (yours out, the others' in).
  static int? _connectionRoundTrip(List<rtc.StatsReport> reports) {
    final selected = {
      for (final r in reports)
        if (r.type == 'transport' && r.values['selectedCandidatePairId'] is String) r.values['selectedCandidatePairId'],
    };
    num? best;
    for (final r in reports) {
      if (r.type != 'candidate-pair') continue;
      final v = r.values;
      final inUse = selected.isNotEmpty
          ? selected.contains(r.id)
          : v['state'] == 'succeeded' && (v['nominated'] == true || v['selected'] == true);
      if (!inUse) continue;
      final seconds = v['currentRoundTripTime'];
      if (seconds is! num || seconds <= 0) continue;
      if (best == null || seconds < best) best = seconds;
    }
    return best == null ? null : max(1, (best * 1000).round());
  }

  /// How the call's connections in use reach the voice server, for the performance report: "UDP, direct" (the
  /// fastest), "TCP, direct" (UDP blocked), or "through the relay (UDP/TCP/TLS)", with each distinct path joined by
  /// " + " (you out and the others in can differ). Null while not in a call or not known.
  static String? connectionPath(List<rtc.StatsReport> reports) {
    final byId = {for (final r in reports) r.id: r};
    final selected = {
      for (final r in reports)
        if (r.type == 'transport' && r.values['selectedCandidatePairId'] is String) r.values['selectedCandidatePairId'],
    };
    final paths = <String>{};
    for (final r in reports) {
      if (r.type != 'candidate-pair') continue;
      final v = r.values;
      final inUse = selected.isNotEmpty
          ? selected.contains(r.id)
          : v['state'] == 'succeeded' && (v['nominated'] == true || v['selected'] == true);
      if (!inUse) continue;
      final local = byId[v['localCandidateId']]?.values;
      if (local == null) continue;
      final protocol = '${local['protocol'] ?? '?'}'.toUpperCase();
      if (local['candidateType'] == 'relay') {
        final relay = local['relayProtocol'];
        paths.add('through the relay (${relay == null ? protocol : '$relay'.toUpperCase()})');
      } else {
        paths.add('$protocol, direct');
      }
    }
    if (paths.isEmpty) return null;
    return (paths.toList()..sort()).join(' + ');
  }

  /// How good your connection is, 0 (lost) to 3 (great), measured on this device: the worse of the ping and how much
  /// sound is lost on the way (yours to the voice server, and the others' to you). Null while it isn't known yet.
  ///
  /// The voice server's own verdict isn't used while these are known: it rates the whole call (any one stream that
  /// stalls, even someone else's, makes it "poor" or "lost"), so it showed red and orange beside a 30 ms ping.
  int? get connectionLevel {
    final ms = ping;
    final byPing = ms == null ? null : (ms < 120 ? 3 : ms < 250 ? 2 : ms < 500 ? 1 : 0);
    final byLoss = _lossLevel;
    if (byPing == null && byLoss == null) {
      return switch (_room?.localParticipant?.connectionQuality) {
        ConnectionQuality.excellent => 3,
        ConnectionQuality.good => 2,
        ConnectionQuality.poor => 1,
        ConnectionQuality.lost => 0,
        _ => null,
      };
    }
    if (byPing == null) return byLoss;
    if (byLoss == null) return byPing;
    return min(byPing, byLoss);
  }

  // Lost sound (see connectionLevel), counted every few seconds from WebRTC's totals.
  Timer? _lossTimer;
  Timer? _quietTimer;
  Api? _quietApi;
  ({num sent, num sentLost, Map<String, (num, num)> received})? _lossTotals;
  int? _lossLevel;
  static const _lossEvery = Duration(seconds: 5);
  static const _lossEnough = 50; // packets in a stretch needed to judge it (silence sends very few)

  Future<void> _measureLoss() async {
    final room = _room;
    if (room == null || reconnecting) return;
    final visible = !onPhone || windowActive.value;
    if (!visible) {
      // No signal bars while the phone is locked. Don't include this
      // whole interval in the next visible packet-loss sample.
      _lossTotals = null;
      _lossLevel = null;
      _mediaPing = null;
      if (!sending || _screenSoundOn) {
        _micPackets = null;
        _micStuckChecks = 0;
        return;
      }
    }
    // The background mic watchdog needs only the sending connection.
    final reports = await _allStats(room, incoming: visible);
    if (_room != room || reconnecting) return;
    _checkMicGoesOut(room, reports);
    if (!visible) return;
    num sent = 0, sentLost = 0;
    final received = <String, (num, num)>{};
    for (final r in reports) {
      final v = r.values;
      if (v['kind'] != 'audio') continue;
      final lost = max<num>(0, (v['packetsLost'] as num?) ?? 0);
      switch (r.type) {
        case 'outbound-rtp':
          sent += (v['packetsSent'] as num?) ?? 0;
        case 'remote-inbound-rtp': // what the voice server says it lost of yours
          sentLost += lost;
        case 'inbound-rtp':
          received[r.id] = ((v['packetsReceived'] as num?) ?? 0, lost);
      }
    }
    _mediaPing = _connectionRoundTrip(reports);
    final before = _lossTotals;
    _lossTotals = (sent: sent, sentLost: sentLost, received: received);
    if (before == null) return;
    final sentNow = sent - before.sent, lostNow = sentLost - before.sentLost;
    final deltas = <(num, num)>[];
    for (final MapEntry(:key, :value) in received.entries) {
      final was = before.received[key];
      if (was != null) deltas.add((value.$1 - was.$1, value.$2 - was.$2));
    }
    final result = CoreOp.loss.numbers([
      _lossEnough, sentNow, lostNow,
      for (final (got, lost) in deltas) ...[got, lost],
    ]);
    if (result != null) {
      _lossLevel = result.firstOrNull;
      return;
    }
    double? share(num got, num lost) =>
        got < 0 || lost < 0 || got + lost < _lossEnough ? null : lost / (got + lost);
    final send = share(sentNow - lostNow, lostNow);
    double? best;
    for (final (got, lost) in deltas) {
      final loss = share(got, lost);
      if (loss != null && (best == null || loss < best)) best = loss;
    }
    final worst = send == null ? best : best == null ? send : max(send, best);
    _lossLevel = worst == null ? null : worst <= 0.03 ? 3 : worst <= 0.08 ? 2 : 1;
  }

  // The microphone's sound stopped going out with the app still showing it on: sometimes, after someone else left and
  // came back into the call (an app update), nobody heard you until you rejoined. Every [_lossEvery] the packets
  // your microphone sent are counted; an open microphone always sends some (silence too, a few a second), so none in
  // two checks in a row means it's stuck, and it's opened and published again, as rejoining did.
  Room? _micWatchRoom;
  num? _micPackets;
  int _micStuckChecks = 0;
  bool _micCounted = false; // this call's reports have shown the microphone's packets (judged only then)
  DateTime _micReopened = DateTime.fromMillisecondsSinceEpoch(0);

  void _checkMicGoesOut(Room room, List<rtc.StatsReport> reports) {
    if (_micWatchRoom != room) {
      _micWatchRoom = room;
      _micPackets = null;
      _micStuckChecks = 0;
      _micCounted = false;
    }
    final local = room.localParticipant;
    final publication = local?.getTrackPublicationBySource(TrackSource.microphone);
    final mic = publication?.track;
    // Opening it again (a new device or setting) failed, or the browser closed it: nothing goes out, so there are no
    // packets to judge either.
    if (local != null && sending && !serverMuted && !reconnecting && _micGone(local)) {
      _micPackets = null;
      _micStuckChecks = 0;
      unawaited(_reopenMic(room, onlyIfGone: true));
      return;
    }
    // Only while it should be live: not muted (a muted one may be closed), not reconnecting, not a phone's screen sound.
    if (local == null || mic == null || publication!.muted || !sending || reconnecting || _screenSoundOn) {
      _micPackets = null;
      _micStuckChecks = 0;
      return;
    }
    // Its packets: the outbound stream fed by its media source. Neither there counts as none sent.
    final source = _report(reports, 'media-source', mic.mediaStreamTrack.id);
    num packets = 0;
    var found = false;
    for (final r in reports) {
      if (source != null &&
          r.type == 'outbound-rtp' &&
          r.values['kind'] == 'audio' &&
          r.values['mediaSourceId'] == source.id) {
        packets += (r.values['packetsSent'] as num?) ?? 0;
        found = true;
      }
    }
    // A platform whose reports don't tie the packets to the microphone isn't judged; once this call's have, none is
    // stuck.
    _micCounted |= found;
    if (!_micCounted) return;
    final before = _micPackets;
    _micPackets = packets;
    if (before == null) return;
    _micStuckChecks = packets > before ? 0 : _micStuckChecks + 1;
    if (_micStuckChecks < 2 || DateTime.now().difference(_micReopened) < const Duration(seconds: 30)) return;
    debugPrint('Microphone: nothing sent for ${_micStuckChecks * _lossEvery.inSeconds} s; opening it again');
    _micReopened = DateTime.now();
    _micPackets = null;
    _micStuckChecks = 0;
    unawaited(_reopenMic(room));
  }

  /// Not published, or left closed by a failed restart.
  static bool _micGone(LocalParticipant local) {
    final publication = local.getTrackPublicationBySource(TrackSource.microphone);
    return publication == null || (!publication.muted && publication.track?.isActive != true);
  }

  /// Takes the microphone off and publishes it again, freshly opened (see [_checkMicGoesOut]). When it can't be opened,
  /// [_applyMicNow] shows it muted and says why.
  Future<void> _reopenMic(Room room, {bool onlyIfGone = false}) => _micChange = _micChange.then((_) async {
    final local = room.localParticipant;
    if (_room != room || local == null || !sending || serverMuted) return;
    // A change that was still going when this was asked for may have opened it.
    if (onlyIfGone && !_micGone(local)) return;
    try {
      final mic = _mic;
      _mic = null;
      final old = local.getTrackPublicationBySource(TrackSource.microphone);
      if (old != null) await local.removePublishedTrack(old.sid);
      if (mic != null) await _closeTrack(mic);
    } catch (e) {
      debugPrint('Microphone (opening again): $e');
    }
    await _applyMicNow();
  });

  /// The browser closed the open microphone itself (unplugged, or its permission taken back). Its clean-up goes on
  /// sending silence, so the packets don't show it.
  void _micEnded(Room room) {
    if (_room != room) return;
    debugPrint('Microphone: closed by the browser; opening it again');
    _restartOnUnmute = true; // between push-to-talk presses: at the next one
    unawaited(_reopenMic(room));
  }

  set blocked(Set<String> ids) {
    _blocked = ids;
    _applyListening();
    notifyListeners();
  }

  /// Tells the others in the room (a message in the call, which LiveKit marks with who sent it, so no one can speak for
  /// someone else) and the server (for people not in the room, see [onAnnounce]) whether your microphone is off or
  /// you're deafened: push to talk only silences the microphone between presses, which isn't muted. The room also
  /// hears whose screens you watch, so someone live sees how many are watching (see [yourViewers]).
  ///
  /// With [newcomer], only that person is told, as everyone else knows it. When that isn't sure (a change whose turn
  /// hasn't come yet, or that is still on its way or couldn't be sent), everyone is, whoever it's for.
  void _announce(LocalParticipant local, {bool again = false, String? newcomer}) {
    final micOff = !micOn || serverMuted;
    final watching = _watching.toList()..sort();
    final plays = _plays;
    final mine = '$micOff $deafened';
    final key = '$mine ${watching.join(',')} ${plays?.join(',')}';
    if (!again && newcomer == null && _announced[local] == key) return;
    final previous = _announced[local];
    final toAll = newcomer == null || _allHeard[local] != key;
    final micChanged = previous == null ? _initialState[local] != (micOff: micOff, deafened: deafened)
        : !previous.startsWith('$mine ');
    _announced[local] = key;
    if (toAll) {
      _allHeard[local] = null;
      for (final person in _room?.remoteParticipants.values ?? const <RemoteParticipant>[]) {
        if (person.state != ParticipantState.active) _comingIn.add(person.identity);
      }
    }
    unawaited(
      local
          .publishData(
            utf8.encode(
              jsonEncode({
                'micOff': micOff,
                'deafened': deafened,
                'watching': watching,
                // The video codecs this app plays (see _plays), for whoever shares a screen with you watching.
                'plays': ?plays,
              }),
            ),
            reliable: true,
            destinationIdentities: toAll ? null : [newcomer],
            topic: _stateTopic,
          )
          .then(
            (_) {
              if (toAll && _announced[local] == key) _allHeard[local] = key;
            },
            onError: (Object e) {
              _allHeard[local] = null; // the next time someone comes in, everyone hears it again
              debugPrint('Voice state: $e');
            },
          ),
    );
    final id = roomId;
    // Also when it's told again: someone may come in between a mute and its turn here (see [_applyMic]).
    if (id != null && micChanged) onAnnounce?.call(id, micOff: micOff, deafened: deafened);
  }

  /// Tells the room whose screens you watch now (see [_announce]).
  void _announceWatching() {
    final local = _room?.localParticipant;
    if (local != null) _announce(local);
  }

  static const _stateTopic = 'voice-state';

  /// The video codecs this app plays ("h264", "h265", "av1", …), as WebRTC lists them; null until read (once, at the
  /// first call). Told to the room with what you watch (see [_announce]), so someone sharing a screen in H.265 knows
  /// whether everyone watching can play it (see [_watchersPlay]). The Windows app lists what its graphics card
  /// can also encode, which is what plays there without loading the processor.
  /// Phones prefer a layered H.264 stream even with a hardware HEVC or AV1 decoder. Without H.264, still avoid
  /// software AV1: a single 1440p60 screen took most of an iPhone 13 core just to decode.
  static List<String>? _plays;

  /// For the performance report: the codecs this app tells the room it plays.
  static List<String>? get playsHere => _plays;
  static Future<void>? _playsRead;

  Future<void> _readPlays() => _playsRead ??= () async {
    try {
      final caps = await rtc.getRtpReceiverCapabilities('video');
      const notCodecs = {'rtx', 'red', 'ulpfec', 'flexfec-03'};
      // An Android phone whose chip has no AV1 decoder would decode an AV1 stream on its processor, as the iPhone
      // did (most of a core at 1440p): it doesn't ask for AV1 either. Not known (an older app shell): as before.
      var softAv1 = _iPhone;
      if (isAndroid) {
        try {
          softAv1 = await const MethodChannel('destinova/device').invokeMethod<bool>('hardwareAv1') == false;
        } catch (_) {}
      }
      _plays = screenPlaybackCodecs(
        {
          for (final c in caps.codecs ?? const <rtc.RTCRtpCodecCapability>[])
            if (c.mimeType.toLowerCase().startsWith('video/')) c.mimeType.toLowerCase().substring(6),
        }.where((c) => !notCodecs.contains(c) && !_wontPlay.contains(c) && !(softAv1 && c == 'av1')),
        mobile: onPhone,
      );
    } catch (e) {
      debugPrint('Video codecs played: $e');
      _plays = const [];
    }
    _announceWatching();
  }();

  /// Codecs this app said it plays but that showed nothing here (see [_checkWatchedPlays]): left out of [_plays]
  /// until the app is opened again.
  static final _wontPlay = <String>{};

  /// For the performance report: why a codec was given up on for watching, if one was.
  static String? playTrouble;

  Timer? _playCheck;
  final _playStuck = <String, ({int packets, int times})>{};
  final _playNothing = <String, int>{};
  final _playChecked = <String>{};

  /// A watched H.265 or AV1 screen that arrives but never shows a frame (a WebRTC library or graphics driver whose
  /// decoder doesn't work): after 6 seconds of that, this app tells the room it doesn't play that codec, and the
  /// sharer's app changes to one it does (see [_checkScreenCodec]). The same for one that doesn't arrive at all for
  /// 8 seconds while it's on screen: the voice server sends a codec only to an app that took it when connecting,
  /// and Chrome lists H.265 as played without always taking it. Stops once every watched one has shown a frame.
  void _checkWatchedPlays() {
    if (reconnecting || _playCheck != null || _watchedInBetter().isEmpty) return;
    var reading = false;
    _playCheck = Timer.periodic(const Duration(seconds: 2), (timer) async {
      if (reading) return;
      final watched = _watchedInBetter();
      final todo = watched.where((p) => !_playChecked.contains(p.sid)).toList();
      if (todo.isEmpty) {
        timer.cancel();
        if (_playCheck == timer) _playCheck = null;
        _playStuck.clear();
        _playNothing.clear();
        if (watched.isEmpty) _playChecked.clear();
        return;
      }
      reading = true;
      try {
        for (final pub in todo) {
          if (onPhone && !pub.enabled) {
            _playNothing.remove(pub.sid);
            _playStuck.remove(pub.sid);
            continue;
          }
          final stats = await pub.track?.receiver?.getStats() ?? const <rtc.StatsReport>[];
          if (!timer.isActive || reconnecting || !_watchedInBetter().contains(pub)) return;
          final v = stats.where((r) => r.type == 'inbound-rtp' && r.values['kind'] == 'video').firstOrNull?.values;
          num n(String key) => v?[key] is num ? v![key] as num : num.tryParse('${v?[key]}') ?? 0;
          if (n('framesDecoded') > 0) {
            _playChecked.add(pub.sid);
            _playStuck.remove(pub.sid);
            _playNothing.remove(pub.sid);
            continue;
          }
          // Nothing of it arrives, though it's on screen (the voice server sends nothing for one that isn't shown).
          final packets = n('packetsReceived').toInt();
          final nothing = packets == 0 && pub.enabled && !reconnecting ? (_playNothing[pub.sid] ?? 0) + 1 : 0;
          _playNothing[pub.sid] = nothing;
          // It arrives without a frame showing (only counted while more of it comes in).
          final before = _playStuck[pub.sid];
          final times = packets > (before?.packets ?? 0) ? (before?.times ?? 0) + 1 : 0;
          _playStuck[pub.sid] = (packets: packets, times: times);
          if (times >= 3 && packets > 100 || nothing >= 4) {
            final codec = pub.mimeType.toLowerCase().substring(6);
            _wontPlay.add(codec);
            playTrouble = nothing >= 4
                ? '${_codecName(codec)} never arrived here (the voice server sends it only to an app that takes '
                      'it), so this app asks for another codec until it’s opened again'
                : '${_codecName(codec)} arrived but never showed a frame here '
                      '(${v?['decoderImplementation'] ?? 'no decoder'}), so this app asks for another codec until '
                      'it’s opened again';
            debugPrint('Watching: $playTrouble');
            _plays = _plays?.where((c) => c != codec).toList();
            _announceWatching();
            notifyListeners();
            break;
          }
        }
      } catch (e) {
        debugPrint('Watched screens: $e');
      } finally {
        reading = false;
      }
    });
  }

  /// The screens you watch that are shared in H.265 or AV1 (and that this app hasn't given up on playing), also
  /// one that hasn't arrived yet.
  List<RemoteTrackPublication> _watchedInBetter() {
    final room = _room;
    if (room == null) return const [];
    bool better(String mime) =>
        (mime == 'video/h265' || mime == 'video/av1') && !_wontPlay.contains(mime.substring(6));
    return [
      for (final person in room.remoteParticipants.values)
        if (_watching.contains(person.identity))
          for (final p in person.videoTrackPublications)
            if (p.source == TrackSource.screenShareVideo && better(p.mimeType.toLowerCase())) p,
    ];
  }
  final _announced = Expando<String>();

  /// What the last message to everyone said (see [_announce]), once it's sent. Null while another is on its way.
  final _allHeard = Expando<String>();

  /// Who may not hear it yet, as they're only just coming in (by id): they're told once more when their media
  /// connection is up (see [_announce]).
  final _comingIn = <String>{};
  final _initialState = Expando<({bool micOff, bool deafened})>();

  /// What the others in the room said about themselves (see [_announce]), by id. Older apps say nothing.
  final _peerStates = <String, ({bool micOff, bool deafened, Set<String> watching, Set<String>? plays})>{};

  /// Whether everyone watching your shared screen plays [codec] ("h265"). Someone whose app doesn't say what it
  /// plays (an older app) counts as not playing it.
  bool _watchersPlay(String codec) {
    final room = _room;
    final me = room?.localParticipant?.identity;
    if (room == null || me == null) return true;
    for (final p in room.remoteParticipants.values) {
      final state = _peerStates[p.identity];
      if (state == null || !state.watching.contains(me)) continue;
      if (!(state.plays?.contains(codec) ?? false)) return false;
    }
    return true;
  }

  /// The others in the call watching your shared screen, by name. Only apps that say what they watch are counted
  /// (older ones say nothing).
  List<String> get yourViewers {
    final room = _room;
    final id = room?.localParticipant?.identity;
    if (room == null || id == null) return [];
    return [
      for (final p in room.remoteParticipants.values)
        if (_peerStates[p.identity]?.watching.contains(id) ?? false) p.name.isEmpty ? 'Someone' : p.name,
    ];
  }

  /// Someone's track went silent or came back. Push to talk does that to the microphone at every press, for everyone
  /// in the room. Someone whose app says itself whether they're muted, and you (your own switch has already said it),
  /// only have a ring that can change by it, so the whole window isn't built again for each press.
  @visibleForTesting
  void trackMuteChanged(Participant person, TrackPublication track) {
    if (track.source == TrackSource.microphone &&
        (person is LocalParticipant || _peerStates.containsKey(person.identity))) {
      _refreshSpeakers();
    } else {
      notifyListeners();
    }
  }

  @visibleForTesting
  void heard(DataReceivedEvent e) {
    final id = e.participant?.identity;
    if (e.topic != _stateTopic || id == null) return;
    try {
      final json = jsonDecode(utf8.decode(e.data)) as Map<String, dynamic>;
      final me = _room?.localParticipant?.identity;
      final before = _peerStates[id];
      final wasWatching = me != null && (before?.watching.contains(me) ?? false);
      final now = _peerStates[id] = (
        micOff: json['micOff'] == true,
        deafened: json['deafened'] == true,
        watching: {...?(json['watching'] as List?)?.whereType<String>()},
        plays: json['plays'] is List ? {...(json['plays'] as List).whereType<String>()} : null,
      );
      // Someone started or stopped watching your stream: a light tick (not for people you blocked).
      final watchingNow = me != null && now.watching.contains(me);
      // Usually a moment before the voice server asks for the picture.
      if (sharingScreen && watchingNow && !wasWatching) _screenViewers.somebody();
      if (sharingScreen && watchingNow != wasWatching && !_blocked.contains(id)) {
        if (watchingNow) {
          Sounds.instance.viewerJoined();
        } else {
          Sounds.instance.viewerLeft();
        }
      }
      _checkScreenCodec();
      // It's said more than once (see [_announce]), and older apps tell everyone again whenever someone joins:
      // mostly what we knew.
      final same = before != null &&
          before.micOff == now.micOff &&
          before.deafened == now.deafened &&
          setEquals(before.watching, now.watching) &&
          setEquals(before.plays, now.plays);
      if (!same) notifyListeners();
    } catch (_) {}
  }

  // ---------- Stream sounds ----------

  /// Who is live in the room (by id) as last heard, to chime when a stream starts or ends. Null outside a room.
  Set<String>? _live;
  Timer? _liveCheck;

  /// You stopped your own stream: it counts as ended from that moment, while it's still being taken down.
  bool _ownStreamStopped = false;

  Set<String> _liveNow(Room room) {
    final local = room.localParticipant;
    return {
      if (local != null && sharingScreen) local.identity,
      for (final person in room.remoteParticipants.values)
        if (!_blocked.contains(person.identity) &&
            person.videoTrackPublications.any((p) => p.source == TrackSource.screenShareVideo))
          person.identity,
    };
  }

  /// A stream started or ended in the room (yours or someone else's): its chime. Checked a moment after the change,
  /// and an ended one once more two seconds later, so switching what you share or its codec (off and straight back
  /// on) plays nothing. Someone leaving the room with a stream on only plays the leave chime.
  void _checkStreams(Room room, {bool again = false}) {
    _liveCheck?.cancel();
    _liveCheck = Timer(Duration(milliseconds: again ? 2000 : 400), () {
      // Reconnecting can take everyone away for a moment: checked again once it's back.
      if (_room != room || _live == null || reconnecting) return;
      final now = _liveNow(room);
      final started = now.difference(_live!).isNotEmpty;
      final here = {room.localParticipant?.identity, for (final p in room.remoteParticipants.values) p.identity};
      final ended = _live!.difference(now).any(here.contains);
      if (ended && !started && !again) return _checkStreams(room, again: true);
      _live = now;
      if (started) {
        Sounds.instance.streamStarted();
      } else if (ended) {
        Sounds.instance.streamEnded();
      }
    });
  }

  /// You stopped your stream (the Stop button, or iOS's own stop on the iPhone): its chime plays right away, not after
  /// the checks above (about 2.5 s), which only wait out a switch that turns it straight back on.
  void _endOwnStreamNow() {
    _ownStreamStopped = true;
    _syncScreenSound();
    final me = _room?.localParticipant?.identity;
    final live = _live;
    if (me == null || live == null || !live.contains(me)) return;
    _live = {...live}..remove(me);
    Sounds.instance.streamEnded();
  }

  /// Your microphone or deafen changed in a room (not a DM call): the app tells the server.
  void Function(String roomId, {required bool micOff, required bool deafened})? onAnnounce;

  // ---------- Watching shared screens ----------

  /// Whose shared screens you're watching (by id). Someone's screen only shows once you choose to watch it, and the
  /// voice service sends nothing for one that isn't shown (adaptiveStream).
  final _watching = <String>{};

  bool isWatching(String id) => _watching.contains(id);

  // Follow the watched screen through track changes, including in the system player on native phones.
  late final phoneScreens = PhoneScreenPlayback(windowShown, _applyScreenPlayback);
  String? _preferredScreen;

  String? get preferredScreen => _preferredScreen;

  void preferScreen(String id) {
    if (!isPhone || !_watching.contains(id)) return;
    _preferredScreen = id;
    _syncPhoneScreens();
  }

  void _syncPhoneScreens() {
    if (_watching.isEmpty && phoneScreens.selected == null) return;
    final watched = screens.where((s) => !s.isYou && isWatching(s.id));
    final screen = watched.where((s) => s.id == _preferredScreen).firstOrNull ?? watched.firstOrNull;
    phoneScreens.select(screen?.track);
  }

  /// Watching someone's screen also plays its sound (see [_applyListening]).
  void watch(String id) {
    if (!_watching.add(id)) return;
    _preferredScreen = id;
    _checkWatchedPlays();
    _announceWatching();
    _applyListening();
    notifyListeners();
  }

  /// Watches [id]'s screen as soon as it's there: you just joined the call to watch it (Watch on their profile card),
  /// and their screen takes a moment to arrive. Given up on after 15 seconds, or when you leave the call.
  void watchSoon(String id) {
    _watchSoon?.cancel();
    var tries = 0;
    bool look() {
      if (!screens.any((s) => s.id == id && !s.isYou)) return false;
      watch(id);
      return true;
    }

    if (_room == null || look()) return;
    _watchSoon = Timer.periodic(const Duration(milliseconds: 300), (timer) {
      if (_room == null || look() || ++tries >= 50) {
        timer.cancel();
        if (_watchSoon == timer) _watchSoon = null;
      }
    });
  }

  Timer? _watchSoon;

  void stopWatching(String id) {
    if (!_watching.remove(id)) return;
    _announceWatching();
    _applyListening();
    notifyListeners();
  }

  /// Forgets watching people who stopped sharing, so sharing again asks again. Not at once: a screen that's shared
  /// again within a few seconds (the sharer's app changing its codec or quality) keeps its viewers.
  void _forgetStoppedScreens() {
    if (reconnecting) return;
    final sharing = {for (final s in screens) s.id};
    for (final id in _watching) {
      if (sharing.contains(id)) {
        _stoppedScreens.remove(id)?.cancel();
        continue;
      }
      _stoppedScreens[id] ??= Timer(const Duration(seconds: 6), () {
        _stoppedScreens.remove(id);
        if (screens.any((s) => s.id == id) || !_watching.remove(id)) return;
        _announceWatching();
        _applyListening();
        notifyListeners();
      });
    }
  }

  final _stoppedScreens = <String, Timer>{};

  void _stopWatchingChecks() {
    for (final t in _stoppedScreens.values) {
      t.cancel();
    }
    _stoppedScreens.clear();
    _playCheck?.cancel();
    _playCheck = null;
    _playStuck.clear();
    _playNothing.clear();
    _playChecked.clear();
  }

  /// Whether you're talking: the same check that puts the green ring on you in the call.
  bool get youSpeaking {
    final local = _room?.localParticipant;
    return local != null && sending && (local.isSpeaking || _talking.contains(local.identity));
  }

  /// Look up just one ring without constructing the room's camera and track list.
  bool speakingNow(String id) {
    final room = _room;
    if (room == null) return false;
    if (room.localParticipant?.identity == id) return youSpeaking;
    final p = room.remoteParticipants[id];
    return p != null && !p.isMuted && (p.isSpeaking || _talking.contains(id));
  }

  /// Whether nothing can come from someone right now: their microphone is off, or (push to talk) let go. That ends
  /// their ring at once, unlike a pause between words.
  bool silent(String id) {
    final room = _room;
    if (room == null) return true;
    if (room.localParticipant?.identity == id) return !sending;
    return room.remoteParticipants[id]?.isMuted ?? true;
  }

  List<VoiceMember> get members => _members(includeVideo: true);

  /// Speaker changes need names and audio state only. Don't enumerate
  /// camera or screen tracks, or keep video tracks alive in the overlay.
  List<VoiceMember> get overlayMembers => _members(includeVideo: false);

  List<VoiceMember> _members({required bool includeVideo}) {
    final room = _room;
    if (room == null) return [];
    final local = room.localParticipant;
    return [
      if (local != null)
        VoiceMember(
          id: local.identity,
          name: local.name,
          speaking: youSpeaking,
          muted: !sending,
          isYou: true,
          deafened: deafened,
          sharing: includeVideo && sharingScreen,
          camera: includeVideo ? _cameraOf(local) : null,
          mirrorCamera: frontCamera,
        ),
      for (final p in room.remoteParticipants.values)
        VoiceMember(
          id: p.identity,
          name: p.name.isEmpty ? 'Someone' : p.name,
          speaking: !p.isMuted && (p.isSpeaking || _talking.contains(p.identity)),
          // Newer apps say whether their microphone is off (push to talk is silenced between presses, not muted).
          muted: switch (_peerStates[p.identity]) {
            final said? => said.micOff || said.deafened,
            null => p.isMuted,
          },
          isYou: false,
          deafened: _peerStates[p.identity]?.deafened ?? false,
          sharing: includeVideo && p.videoTrackPublications.any((t) => t.source == TrackSource.screenShareVideo),
          camera: !includeVideo || _blocked.contains(p.identity) ? null : _cameraOf(p),
        ),
    ];
  }

  /// Someone's camera picture, if it's on and has arrived. Only the camera: a shared screen is a video too, shown on
  /// its own (see [screens]).
  VideoTrack? _cameraOf(Participant person) {
    for (final p in person.videoTrackPublications) {
      final track = p.track;
      if (p.source == TrackSource.camera && !p.muted && track is VideoTrack) return track;
    }
    return null;
  }

  // ---------- Your camera ----------

  /// The camera picked in Settings (its device id); null for the system's default. Phones (and phone browsers, whose
  /// ids change) use [frontCamera] instead.
  String? _cameraId;
  String? get cameraId => onPhone ? null : _cameraId;
  set cameraId(String? id) => _cameraId = id;

  /// The selfie camera (the default) or, on phones, the one on the back.
  bool frontCamera = true;

  /// Whether your camera is on in the call. It always starts off, and goes off when you leave.
  bool get cameraOn {
    final local = _room?.localParticipant;
    if (local == null) return false;
    // LiveKit doesn't list it while it's being sent again after a lost connection, but it films on.
    return local.isCameraEnabled() || (_camera != null && !_cameraBusy && _cameraPublications(local).isEmpty);
  }

  /// Your camera as this app opened it, until it's switched off. LiveKit only stops what it lists as published: not a
  /// camera that is still starting, that the voice server refused, or that is being sent again after a lost connection.
  LocalVideoTrack? _camera;

  /// The one that is being changed for another camera (see [_changeCamera]), and when that's done.
  LocalVideoTrack? _changingCamera;
  Future<void> _cameraChanged = Future.value();

  /// When every camera that was switched off has closed. Android closes one beside the app, which goes on, and the next
  /// one mustn't open before (in the next call, say): many phones can't have two on.
  Future<void> _camerasClosed = Future.value();

  static List<LocalTrackPublication<LocalVideoTrack>> _cameraPublications(LocalParticipant local) =>
      local.videoTrackPublications.where((p) => p.source == TrackSource.camera).toList();

  bool _cameraBusy = false;
  AppLifecycleListener? _cameraLifecycle;
  final _cameraRates = PhoneCameraRates();
  Future<void> _cameraLimit = Future.value();

  void _limitCamera() {
    if (!isPhone || !cameraOn) return;
    // Serialize parameter writes. Re-read publication and heat when ready
    // in case the camera was replaced or the user hung up during a write.
    _cameraLimit = _cameraLimit.then((_) async {
      if (reconnecting || !cameraOn) return;
      final sender = _room?.localParticipant?.getTrackPublicationBySource(TrackSource.camera)?.track?.sender;
      if (sender != null) await _cameraRates.apply(sender, DeviceHeat.call.value);
    }).catchError((Object error) => debugPrint('Camera frame rate: $error'));
  }

  // 720p is plenty for a tile; LiveKit also sends smaller copies (simulcast), so people showing you small get those.
  CameraCaptureOptions _cameraOptions({bool chosen = true}) => CameraCaptureOptions(
    deviceId: chosen ? cameraId : null,
    cameraPosition: frontCamera ? CameraPosition.front : CameraPosition.back,
    params: VideoParametersPresets.h720_169,
  );

  /// The cameras this device has. In a browser their names only show once the site may use the camera, so that's
  /// asked first (the camera turns on for a moment).
  Future<List<MediaDevice>> cameras() async {
    await VoiceLibrary.load();
    var list = await Hardware.instance.videoInputs();
    if (kIsWeb && list.every((d) => d.label.isEmpty)) {
      try {
        final probe = await LocalVideoTrack.createCameraTrack();
        await probe.stop();
        await probe.dispose();
        list = await Hardware.instance.videoInputs();
      } catch (_) {}
    }
    return [
      for (final d in list)
        if (d.deviceId.isNotEmpty && d.deviceId != 'default') d,
    ];
  }

  /// Picks the camera (null: the system's default), switching to it straight away if yours is on.
  Future<void> setCameraDevice(MediaDevice? device) async {
    cameraId = device?.deviceId;
    notifyListeners();
    await _changeCamera();
  }

  /// Turns your camera on or off. Gives the reason when it couldn't be turned on (not allowed, no camera, muted by
  /// a moderator), to show to you.
  Future<String?> setCamera(bool on) async {
    final local = _room?.localParticipant;
    if (local == null || _cameraBusy) return null;
    // A moderator's mute takes away publishing altogether (LiveKit's canPublish), so the camera is blocked too:
    // otherwise someone muted could still hold up signs or show things to the room.
    const muted = 'A moderator muted you here, so your camera can’t be on until that ends.';
    if (on && serverMuted) return muted;
    _cameraBusy = true;
    notifyListeners();
    // Left the call, or muted, while the camera was starting.
    bool left() => _room?.localParticipant != local;
    bool gone() => left() || serverMuted;
    String? why() => serverMuted && !left() ? muted : null;
    try {
      if (!on) {
        await _stopCamera(local);
        return null;
      }
      if (isAndroid && !(await Permission.camera.request()).isGranted) {
        return 'Allow camera access for Destinova in your phone’s settings to turn your camera on.';
      }
      // One that was being changed for another when you turned it off closes first.
      await _cameraChanged.timeout(const Duration(seconds: 10), onTimeout: () {});
      if (isAndroid) await _camerasClosed;
      if (gone()) return why();
      final picked = _pickedCamera;
      LocalVideoTrack? track;
      var opened = false;
      try {
        track = await _startCamera(local, _cameraOptions(), gone, opened: () => opened = true);
      } catch (e) {
        // The camera picked in Settings may be unplugged: the default one instead. One that did open and only couldn't
        // be sent (the connection was lost) gets another try itself.
        if (cameraId == null || gone()) rethrow;
        debugPrint('Chosen camera: $e');
        track = await _startCamera(local, _cameraOptions(chosen: opened), gone);
      }
      // Left (the call, or a phone's app: see below) while the camera was starting: it mustn't stay on.
      final away = onPhone && WidgetsBinding.instance.lifecycleState == AppLifecycleState.paused;
      if (away || gone() || !identical(track, _camera)) {
        await _stopCamera(local);
        if (track != null) await _closeCamera(track);
      }
      // A phone can't film from the background (and it would be a surprise): the camera goes off when you leave the
      // app, and you turn it on again when you're back.
      if (onPhone) {
        _cameraLifecycle ??= AppLifecycleListener(
          onStateChange: (state) {
            if (state == AppLifecycleState.paused && cameraOn) unawaited(setCamera(false));
          },
        );
      }
      _cameraBusy = false;
      // Another one was picked while this one started.
      if (picked != _pickedCamera) unawaited(_changeCamera());
      return why();
    } catch (e) {
      debugPrint('Camera: $e');
      return gone() ? why() : _cameraProblem(e);
    } finally {
      _cameraBusy = false;
      notifyListeners();
    }
  }

  /// Opens the camera and sends it. Null when you were [gone] once it had [opened].
  Future<LocalVideoTrack?> _startCamera(
      LocalParticipant local, CameraCaptureOptions options, bool Function() gone, {void Function()? opened}) async {
    // One that's there already (switched off by something other than this app) only has to go on again.
    if (_cameraPublications(local).firstOrNull?.track case final track?) {
      _camera = track;
      await local.setCameraEnabled(true, cameraCaptureOptions: options);
      return track;
    }
    // Not all in one with setCameraEnabled: that leaves the camera on when it can't be sent, and sends the iPhone's
    // with the room's own options, which are the shared screen's there.
    final track = await LocalVideoTrack.createCameraTrack(options);
    opened?.call();
    if (gone()) {
      await _closeCamera(track);
      return null;
    }
    _camera = track;
    try {
      await _send(local, track, wanted: () => !gone(),
          () => local.publishVideoTrack(track, publishOptions: _iPhone ? iPhoneCamera : null));
      return track;
    } catch (_) {
      if (identical(track, _camera)) _camera = null;
      await _closeCamera(track);
      rethrow;
    }
  }

  /// Turns the camera off by unpublishing it (rather than muting it), so the camera light goes off, the next start
  /// uses whatever camera is picked by then, and nothing of it is left in the call.
  Future<void> _stopCamera(LocalParticipant local) async {
    final track = _camera;
    _camera = null;
    for (final publication in _cameraPublications(local)) {
      try {
        await local.removePublishedTrack(publication.sid);
      } catch (e) {
        debugPrint('Camera off: $e');
      }
    }
    if (track != null) await _closeCamera(track);
  }

  /// Stops filming, also when LiveKit doesn't list the camera (see [_camera]).
  Future<void> _closeCamera(LocalVideoTrack track) {
    final closed = _closeTrack(track);
    // One that never says so doesn't keep the next one off for good.
    _camerasClosed = Future.wait([_camerasClosed, closed.timeout(const Duration(seconds: 10), onTimeout: () {})]);
    return closed;
  }

  /// Front to back camera or back (phones).
  Future<void> switchCamera() async {
    frontCamera = !frontCamera;
    notifyListeners();
    await _changeCamera();
  }

  /// Which camera you want by now: a computer's (see [cameraId]) or a phone's.
  (String?, bool) get _pickedCamera => (cameraId, frontCamera);

  /// Goes over to the camera you picked, if yours is on. One change at a time: two at once each opened a camera, and
  /// only one of them was ever switched off. Another pick meanwhile comes right after it.
  Future<void> _changeCamera() async {
    final track = _camera;
    if (track == null || _cameraBusy || !cameraOn || identical(track, _changingCamera)) return;
    _changingCamera = track;
    final done = Completer<void>();
    _cameraChanged = done.future;
    final options = track.currentOptions;
    var works = options is CameraCaptureOptions ? options.cameraPosition : CameraPosition.front;
    try {
      while (true) {
        final picked = _pickedCamera;
        final next = _cameraOptions();
        await track.restartTrack(next);
        // Turned off, or the call left, before the new one was there: it's nobody's.
        if (!identical(track, _camera)) return await _closeCamera(track);
        works = next.cameraPosition;
        if (picked == _pickedCamera) break;
      }
      syncTrackStats(track);
      _limitCamera();
    } catch (e) {
      debugPrint('Switching camera: $e');
      // The one before is off already, so nothing is filming. The phone's button for this is on your own picture:
      // turned on again, it's the camera that did start.
      final local = _room?.localParticipant;
      if (local == null || !identical(track, _camera)) return;
      frontCamera = works == CameraPosition.front;
      await _stopCamera(local);
      onMicError?.call(_cameraProblem(e));
    } finally {
      if (identical(track, _changingCamera)) _changingCamera = null;
      done.complete();
      notifyListeners();
    }
  }

  /// What went wrong turning the camera on, in words. Browsers name their errors (NotAllowedError and so on); the
  /// apps pass on the system's message, so both are looked for.
  static String _cameraProblem(Object e) {
    final text = e.toString().toLowerCase();
    if (text.contains('notallowed') || text.contains('permission') || text.contains('denied')) {
      return kIsWeb
          ? 'Your browser didn’t let this site use the camera. Allow it (the icon by the address) and try again.'
          : 'Destinova isn’t allowed to use your camera. Allow it in your system’s privacy settings and try again.';
    }
    if (text.contains('notfound') || text.contains('not found') || text.contains('no device') ||
        text.contains('overconstrained')) {
      return 'No camera found. Plug one in and try again.';
    }
    if (text.contains('notreadable') || text.contains('in use') || text.contains('could not start')) {
      return 'Your camera couldn’t start. Another app may be using it.';
    }
    return 'Couldn’t turn your camera on.';
  }

  // ---------- Sharing your screen ----------

  /// Whether this device can share its screen: the website on a computer, the Windows, iPhone and Android apps.
  /// (Phone browsers can watch.)
  static bool get canShareScreen {
    final phoneOs = defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS;
    return kIsWeb ? !phoneOs : defaultTargetPlatform == TargetPlatform.windows || _iPhone || isAndroid;
  }

  /// The iPhone app shares through its broadcast extension (app/ios/Broadcast): the system's "Start Broadcast" sheet
  /// starts it, and LiveKit publishes the screen once it's running (and stops when it ends, also from Control Center).
  static bool get _iPhone => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  /// Whether you choose what to share and its quality in the app (GoLiveDialog, Settings): not on phones, where the
  /// system's own prompt chooses (the iPhone's "Start Broadcast" sheet; Android's "Start recording or casting?", which
  /// on Android 14 and newer can share a single app).
  static bool get choosesWhatToShare => canShareScreen && !isPhone;

  /// Android's screen sharing service and its notification (ScreenShareService.kt).
  static const _screenService = MethodChannel('destinova/screen');

  /// A phone's shared screen (the iPhone and Android): 1080p at 30 fps at most.
  static const _phoneScreen = VideoParameters(
    dimensions: VideoDimensions(1920, 1080),
    encoding: VideoEncoding(maxBitrate: 5000 * 1000, maxFramerate: 30),
  );

  /// How the iPhone's and iPad's shared screen goes out: in H.264, which they encode in hardware (VP8, LiveKit's
  /// default, is encoded on the processor and made iPads overheat while sharing in a call), as one full copy. No
  /// smaller copies: the broadcast frames reach WebRTC as "native" frames, which its simulcast adapter hands to every
  /// copy's encoder unscaled, and the H.264 encoder then wrote each full frame into a 720p- or 360p-sized buffer,
  /// overwriting memory until the app crashed (in CopyVideoFrameToNV12PixelBuffer). The one copy must also keep its
  /// full size (scale 1, see [_limitOwnScreen]) for the same reason.
  static const _iPhonePublish = VideoPublishOptions(
    videoCodec: 'h264',
    screenShareEncoding: VideoEncoding(maxBitrate: 5000 * 1000, maxFramerate: 30),
    simulcast: false,
    degradationPreference: DegradationPreference.maintainFramerate,
  );

  /// How the iPhone's and iPad's camera goes out: in H.264 too, with a smaller copy for everyone who shows it small.
  /// The camera's frames can be scaled, which the shared screen's can't (see [_iPhonePublish]). Both copies have limits
  /// of their own, which is also what lets a warm phone send fewer frames (PhoneCameraRates).
  @visibleForTesting
  static const iPhoneCamera = VideoPublishOptions(
    videoCodec: 'h264',
    videoEncoding: VideoEncoding(maxBitrate: 2500 * 1000, maxFramerate: 30),
    videoSimulcastLayers: [
      VideoParameters(
        dimensions: VideoDimensions(640, 360),
        encoding: VideoEncoding(maxBitrate: 700 * 1000, maxFramerate: 30),
      ),
    ],
    degradationPreference: DegradationPreference.maintainFramerate,
  );

  /// Whether you're live: any screen you publish, as the others see it (LiveKit's isScreenShareEnabled looks only at
  /// the first, and calls a muted one off, while viewers still see it as live). Off as soon as you stop it, while it's
  /// still being taken down. Also on while it's being sent again after a lost connection (see [_screen]).
  bool get sharingScreen =>
      !_ownStreamStopped &&
      ((_room?.localParticipant?.videoTrackPublications.any((p) => p.source == TrackSource.screenShareVideo) ?? false) ||
          (reconnecting && _screen != null));

  /// Your shared screen (or capture card) and its sound, from when they're sent until you stop. LiveKit only stops what
  /// it lists as published: not one it is sending for the first time, or again after a lost connection, which would go
  /// on capturing or come back. The iPhone's is LiveKit's own: known once it's there, and [_screenComing] until then.
  LocalVideoTrack? _screen;
  LocalAudioTrack? _screenSound;
  bool _screenComing = false;
  static final _closedShares = Expando<bool>();

  /// You no longer share those. With one of them still on its way both stop here, at once. Otherwise LiveKit stops them
  /// itself as they're taken down, but not when you left ([local] null).
  Future<void> _closeScreen(LocalParticipant? local) async {
    final tracks = [?_screenSound, ?_screen];
    for (final track in tracks) {
      _closedShares[track] = true;
    }
    _screen = null;
    _screenSound = null;
    _screenComing = false;
    final listed = {...?local?.trackPublications.values.map((p) => p.track)};
    if (!listed.containsAll(tracks)) await Future.wait(tracks.map(_closeTrack));
  }

  /// The iPhone started or stopped recording its screen. LiveKit shares it by itself, and takes it down again.
  void _broadcastChanged() {
    _syncScreenSound();
    final neverCame = _screenComing;
    _screenComing = BroadcastManager().isBroadcasting;
    if (_screenComing) return;
    if (_screen == null) {
      // LiveKit doesn't say when it couldn't share it (see [_send]).
      final local = _room?.localParticipant;
      if (neverCame && local != null) unawaited(_dropLostScreens(local));
      return;
    }
    // Stopped from iOS itself while it was being sent again: it doesn't come back.
    unawaited(_closeScreen(_room?.localParticipant));
    if (reconnecting) _endOwnStreamNow();
    notifyListeners();
  }

  /// What the voice server asks your shared screen to send right now, per codec (it asks for another codec when a
  /// viewer can't play the one the screen is shared in), and the extra codecs this app has started for it. For the
  /// performance report; null when you share nothing.
  String? get screenCodecsAsked {
    for (final p in _room?.localParticipant?.videoTrackPublications ?? const <LocalTrackPublication<LocalVideoTrack>>[]) {
      if (p.source != TrackSource.screenShareVideo) continue;
      final track = p.track;
      if (track == null) continue;
      final asked = [
        // ignore: invalid_use_of_internal_member
        for (final c in track.subscribedCodecs)
          '${c.codec} ${c.qualities.any((q) => q.enabled) ? [for (final q in c.qualities) if (q.enabled) q.quality.name.toLowerCase()].join('+') : 'off'}',
      ];
      final extra = track.simulcastCodecs.keys.toList();
      return '${asked.isEmpty ? 'nothing yet' : asked.join(', ')}; '
          'extra codecs started: ${extra.isEmpty ? 'none' : extra.join(', ')}';
    }
    return null;
  }

  /// Phones share the screen's sound over the microphone track. The voice
  /// mute is applied before the mixer, so the two controls stay independent.
  late final _phoneScreenSound = PhoneScreenSound(() {
    if (_room == null) return;
    _syncScreenSpeaker();
    unawaited(_applyMic());
  });
  bool get _screenSoundOn => isPhone && _phoneScreenSound.active;

  void _syncScreenSpeaker() {
    final room = _room;
    if (isIOS && _screenSoundOn && room != null) {
      unawaited(setScreenSpeaker(room.remoteParticipants.values.any((p) => p.isSpeaking)));
    }
  }

  void _syncScreenSound() {
    if (!isPhone) return;
    final allowed = shareScreenSound && !_ownStreamStopped && !serverMuted;
    unawaited(_phoneScreenSound.sync(allowed ? _room?.localParticipant : null));
  }

  /// How your shared screen goes out (Settings → Voice & audio); saved on this device. Used from the next share.
  ScreenQuality screenQuality = ScreenQuality.p1080fps60;

  Future<void> setScreenQuality(ScreenQuality quality) async {
    screenQuality = quality;
    notifyListeners();
    try {
      await (await SharedPreferences.getInstance()).setString('screenQuality', quality.name);
    } catch (e) {
      debugPrint('Saving screen quality: $e');
    }
  }

  /// AV1 and H.265 normally send just the full picture on Windows.
  /// H.264 can send smaller copies when viewers need them.
  String uploadHint(ScreenQuality quality, {ScreenLimit limit = ScreenLimit.none, AppLocalizations? strings}) {
    final full = limit.capKbps(quality.kbps) ~/ 1000;
    final extra = quality.copyKbps.fold(0, (a, k) => a + k) / 1000;
    return (strings ?? englishStrings).uploadSpeed(Desktop.available ? 'H.264 ' : '', extra, '$full');
  }

  static const _testApp = bool.fromEnvironment('TEST_APP');

  static const _codecKey = _testApp ? 'testScreenCodec' : 'screenCodec';
  ScreenCodec _screenPreference = ScreenCodec.auto;
  ScreenCodec get screenCodec => Desktop.available ? _screenPreference : ScreenCodec.auto;

  Future<void> setScreenCodec(ScreenCodec codec) async {
    if (!Desktop.available || codec == _screenPreference) return;
    _screenPreference = codec;
    notifyListeners();
    try {
      await (await SharedPreferences.getInstance()).setString(_codecKey, codec.name);
    } catch (e) {
      debugPrint('Saving the screen codec: $e');
    }
  }

  /// Send one compatible format at a time. Re-evaluate the preference
  /// whenever the set of viewers changes (see [_checkScreenCodec]).
  List<String> get _autoCodecs => screenCodec.preferred;

  /// A tester's H.265 share that fails stays H.265 (kept for the stream statistics and report) instead of switching
  /// to another codec, so the test shows the failure.
  /// Not when H.265 is only Automatic's fallback after AV1: that one falls back to H.264 as usual.
  bool get _holdH265 => _testApp && screenCodec == ScreenCodec.h265;

  /// Whether the WebRTC library this start uses sends an H.265 share's 720p and 360p copies too (one hardware encoder
  /// per copy). Only the trial library webrtc-win-h265-copies so far; the usual one makes a single H.265 copy, and
  /// asked for more it sent nothing.
  static bool get _h265MakesCopies {
    final now = WebRtcLibrary.inUse;
    return WebRtcLibrary.trials.any((t) => t.id == now && t.name.startsWith('webrtc-win-h265-copies'));
  }

  static String _codecName(String codec) => switch (codec) {
    'av1' => 'AV1',
    'h265' => 'H.265',
    _ => 'H.264',
  };

  /// The better codec a screen shared now would go out in, null for H.264: the best of [_autoCodecs] that this
  /// computer, the voice server and everyone watching can do, and that didn't fail earlier. From what's known
  /// already (see [_betterCodec]).
  String? _betterCodecNow(LocalParticipant local) {
    for (final codec in _autoCodecs) {
      if (_codecFailed.contains(codec) || !(_encodes[codec] ?? false)) continue;
      if (_serverTakes(local, codec) && _watchersPlay(codec)) return codec;
    }
    return null;
  }

  Future<String?> _betterCodec(LocalParticipant local) async {
    for (final codec in _autoCodecs) {
      await canShareIn(codec);
    }
    return _betterCodecNow(local);
  }

  /// The codec your live screen goes out in ("av1", "h265", or "h264" for the usual one); null: nothing shared, or
  /// not from this kind of device.
  String? _liveCodec;

  /// For the performance report: why your screen goes out in a lesser codec than the best one now (null: it
  /// doesn't).
  String? get screenCodecNote {
    final room = _room;
    final me = room?.localParticipant?.identity;
    final live = _liveCodec;
    if (room == null || me == null || live == null) return null;
    final lines = <String>[];
    for (final codec in _autoCodecs) {
      if (codec == live) break;
      final name = _codecName(codec);
      if (_codecFailed.contains(codec)) {
        final until = _codecGone.contains(codec) ? '' : ' until you go live again';
        lines.add('$name given up on$until: ${codecTrouble[codec] ?? '?'}');
        continue;
      }
      if (!(_encodes[codec] ?? false)) {
        lines.add('Not in $name: this computer doesn’t make it');
        continue;
      }
      final cant = [
        for (final p in room.remoteParticipants.values)
          if (_peerStates[p.identity] case final state? when state.watching.contains(me))
            if (!(state.plays?.contains(codec) ?? false))
              '${p.name.isEmpty ? 'someone' : p.name} (${state.plays == null ? 'an app from before this was told' : 'plays ${state.plays!.join(', ')}'})',
      ];
      lines.add(
        cant.isEmpty
            ? 'Not in $name for now: back to it a little after the last viewer who couldn’t play it'
            : 'Not in $name while someone watches who can’t play it: ${cant.join('; ')}',
      );
    }
    return lines.isEmpty ? null : 'Screen in ${_codecName(live)}. ${lines.join('. ')}';
  }

  Timer? _codecSwitch;
  bool _codecSwitchDown = false;

  /// Your live screen's codec follows who watches: a lesser one at once when someone starts watching who can't play
  /// it (they see nothing until then), and back to the better one a while after the last of them stopped, so people
  /// coming and going don't make it flip. Switching shares the same screen again (viewers keep watching, see
  /// [_forgetStoppedScreens]); two streams side by side would cost the sharer more than H.264 alone.
  void _checkScreenCodec() {
    if (reconnecting) return;
    const order = ['h264', 'h265', 'av1'];
    final live = _liveCodec;
    final local = _room?.localParticipant;
    if (live == null || local == null) return;
    final wanted = _betterCodecNow(local) ?? 'h264';
    if (wanted == live) {
      _codecSwitch?.cancel();
      _codecSwitch = null;
      return;
    }
    final down = order.indexOf(wanted) < order.indexOf(live);
    if (_codecSwitch != null && _codecSwitchDown == down) return;
    _codecSwitch?.cancel();
    _codecSwitchDown = down;
    final change = _shareChangeId;
    _codecSwitch = Timer(down ? const Duration(milliseconds: 300) : const Duration(seconds: 20), () async {
      _codecSwitch = null;
      final now = _room?.localParticipant;
      final source = _liveSource;
      if (now == null || now != local || source == null || _liveCodec != live || change != _shareChangeId) return;
      if (source.sourceId == null && source.cameraId == null) return;
      try {
        final next = await _betterCodec(now) ?? 'h264';
        if (reconnecting || next == live || _liveCodec != live || change != _shareChangeId || _room?.localParticipant != local) return;
        debugPrint('Screen: sharing again in ${_codecName(next)} (was ${_codecName(live)}): who watches changed');
        await setScreenShare(
          true,
          sourceId: source.sourceId,
          cameraId: source.cameraId,
          label: source.label,
          window: source.window,
        );
      } catch (e) {
        debugPrint('Screen codec: $e');
      }
    });
  }

  /// Whether this computer can share in [codec] ("h265" or "av1"): the Windows app, whose WebRTC library lists it.
  /// For H.265 that means a graphics card that encodes it; AV1 is always listed (the processor can make it too, far
  /// too heavily for a game), so whether the graphics card makes it shows only once it's shared (see
  /// [_checkScreenEncoder]).
  static Future<bool> canShareIn(String codec) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.windows) return false;
    await VoiceLibrary.load();
    if (_encodes.isEmpty) {
      await (_encodesRead ??= () async {
        try {
          final caps = await rtc.getRtpSenderCapabilities('video');
          final listed = {for (final c in caps.codecs ?? const <rtc.RTCRtpCodecCapability>[]) c.mimeType.toLowerCase()};
          _encodes['h265'] = listed.contains('video/h265');
          _encodes['av1'] = listed.contains('video/av1');
          // Reuse the same native capability query for the fallback codec.
          if (listed.contains('video/h264')) _screenCodecFound = 'h264';
        } catch (e) {
          debugPrint('Video codecs: $e');
        }
      }());
    }
    // A transient failure at startup mustn't permanently disqualify hardware.
    if (_encodes.isEmpty) _encodesRead = null;
    return _encodes[codec] ?? false;
  }

  static final _encodes = <String, bool>{};
  static Future<void>? _encodesRead;

  /// Whether the voice server takes H.265 (its LiveKit config lists it; see vps/setup.sh). When it doesn't, LiveKit
  /// quietly sends the screen in the server's first codec instead (VP8, on the processor), so the share goes out in
  /// H.264 on the graphics card. Unknown (an older server that doesn't say) counts as yes.
  /// The video codecs the voice server takes (its join answer), e.g. "VP8, H264, H265"; null when it didn't say.
  String? get serverVideoCodecs {
    // ignore: invalid_use_of_internal_member
    final codecs = _room?.engine.enabledPublishCodecs;
    if (codecs == null || codecs.isEmpty) return null;
    return codecs
        .map((c) => c.mime)
        .where((m) => m.toLowerCase().startsWith('video/') && !m.toLowerCase().endsWith('/rtx'))
        .map((m) => m.substring(6))
        .join(', ');
  }

  static bool _serverTakes(LocalParticipant local, String codec) {
    // ignore: invalid_use_of_internal_member
    final codecs = local.room.engine.enabledPublishCodecs;
    if (codecs == null || codecs.isEmpty) return true;
    return codecs.any((c) => c.mime.toLowerCase() == 'video/$codec');
  }

  /// The better codecs your screen didn't go out in (see [_checkScreenEncoder]): shares skip them until the app is
  /// opened again or you go live yourself again. Your choice is kept.
  static final _codecFailed = <String>{};

  /// Those of them that can't work on this computer with this WebRTC library (no AV1 encoder on the graphics card):
  /// not tried again when you go live.
  static final _codecGone = <String>{};

  /// For the performance report: whether [codec] was given up on for good on this computer.
  static bool codecGone(String codec) => _codecGone.contains(codec);

  /// Why each of those was given up on: shown in the share picker and the performance report.
  static final codecTrouble = <String, String>{};

  /// A graphics card without an AV1 encoder is remembered for this app build and WebRTC library, so Automatic doesn't
  /// try AV1 again at every start.
  static String get _av1NoneKey => '$appBuild ${WebRtcLibrary.reportLine ?? 'usual'}';

  Timer? _encoderCheck;

  /// Your screen going out in a better codec than H.264: checked every couple of seconds for as long as it's shared.
  /// WebRTC starts the encoder anew each time the screen gets its first viewer again, and any of those starts can
  /// fail: it then sends VP8 made on the processor (which the voice server doesn't pass on for a stream announced as
  /// H.265, so viewers see black), or, with our own library, the encoder's name says it isn't running and why. AV1
  /// can come from WebRTC's processor encoder (libaom) when the graphics card has none or its own didn't start: far
  /// too heavy for a game. In any of those cases, or when the encoder has sent nothing a few seconds after the first
  /// viewer came, the same screen is shared again in the next best codec, at the same quality.
  void _checkScreenEncoder(
    LocalVideoTrack track,
    String codec,
    ({String? sourceId, String? cameraId, String? label, bool window}) source,
  ) {
    _encoderCheck?.cancel();
    DateTime? onSince;
    var worked = false;
    var reading = false;
    _encoderCheck = Timer.periodic(const Duration(seconds: 2), (timer) async {
      final sender = track.sender;
      final stillLive = _room?.localParticipant?.videoTrackPublications.any((p) => identical(p.track, track)) ?? false;
      if (reconnecting) {
        onSince = null;
        return;
      }
      if (sender == null || !stillLive) return timer.cancel();
      if (reading) return;
      reading = true;
      try {
        final on = sender.parameters.encodings?.any((e) => e.active) ?? true;
        if (!on) {
          onSince = null; // nobody watches: nothing is encoded, as it should be
          return;
        }
        onSince ??= DateTime.now();
        num frames = 0;
        String? trouble;
        var noAv1 = false;
        final reports = await sender.getStats();
        if (!timer.isActive || reconnecting) return;
        for (final r in ScreenSenderStats.read(reports, trackId: track.mediaStreamTrack.id)) {
          final encoder = r.encoderImplementation ?? '';
          final name = encoder.toLowerCase();
          if (name.contains('libvpx')) {
            // A 1440p 60 fps screen in VP8 also loads the processor heavily.
            trouble = 'the encoder didn’t start and the screen went out in VP8';
          } else if (name.contains('not running')) {
            trouble = encoder;
          } else if (codec == 'av1' && name.contains('libaom')) {
            trouble = 'this graphics card has no AV1 encoder (or it didn’t start), and the processor’s is too heavy';
            noAv1 = true;
          }
          frames += r.framesEncoded ?? 0;
        }
        if (trouble == null) {
          if (frames > 0) worked = true;
          if (worked || DateTime.now().difference(onSince!) < const Duration(seconds: 6)) return;
          trouble = 'the graphics card’s encoder sent nothing';
        }
        if (!timer.isActive) return; // shared anew or stopped while this was read
        timer.cancel();
        if (codec == 'h265' && _holdH265) {
          codecTrouble[codec] = trouble;
          debugPrint('H.265 trial failed: $trouble. Keeping the publication for diagnostics.');
          notifyListeners();
          return;
        }
        debugPrint('Screen: ${_codecName(codec)} isn’t working ($trouble); sharing in another codec instead');
        _codecFailed.add(codec);
        codecTrouble[codec] = trouble;
        if (noAv1) {
          _codecGone.add(codec);
          unawaited(() async {
            try {
              await (await SharedPreferences.getInstance()).setString('screenAv1None', _av1NoneKey);
            } catch (e) {
              debugPrint('Saving the AV1 result: $e');
            }
          }());
        }
        if (source.sourceId == null && source.cameraId == null) return;
        await setScreenShare(
          true,
          sourceId: source.sourceId,
          cameraId: source.cameraId,
          label: source.label,
          window: source.window,
        );
      } catch (e) {
        debugPrint('Screen check: $e');
      } finally {
        reading = false;
      }
    });
  }

  /// What your live screen is encoded on, from what's being sent: true for the graphics card, false for the processor,
  /// null until it's known (see [_limitOwnScreen]).
  bool? screenOnGraphicsCard;

  /// What's holding your live screen back right now, from what's being sent (WebRTC's own verdict): 'upload' when your
  /// internet can't send it all, 'computer' when the encoder can't keep up, null when nothing is.
  String? screenHeldBack;

  /// How your live stream is doing, checked every 5 seconds while live (null before the first check, and when not
  /// live). Its own notifier, so the numbers changing don't redraw everything that follows the call.
  final screenHealth = ValueNotifier<StreamHealth?>(null);
  final screenStartup = StreamStartup();

  // Report IDs separate old senders even when they reuse a layer's rid.
  final _healthBytes = <String, ({num bytes, num at})>{};

  /// The frame rate a stream is judged by: a game that draws 45 pictures a second is shared whole at 45, whatever the
  /// chosen quality allows (the Windows app takes each picture once, as it's drawn).
  @visibleForTesting
  static double reachableFps(int targetFps, double? capturedFps) =>
      capturedFps == null || capturedFps < 1 ? targetFps.toDouble() : min(targetFps.toDouble(), capturedFps);

  void _judgeStream(List<ScreenSenderStats> stats, List<rtc.RTCRtpEncoding> encodings, int targetFps) {
    final samples = <(ScreenSenderStats, double)>[];
    for (final s in stats) {
      final key = s.id.isEmpty ? s.rid ?? '' : s.id;
      final bytes = s.bytesSent;
      final before = _healthBytes[key];
      if (bytes == null) continue;
      // In milliseconds: Windows' WebRTC gives stats times in microseconds (a time in milliseconds since 1970 is far
      // below 1e14), which made every stream there look like it sent nothing.
      final at = s.timestamp > 1e14 ? s.timestamp / 1000 : s.timestamp;
      _healthBytes[key] = (bytes: bytes, at: at);
      if (before == null || at <= before.at || bytes < before.bytes) continue;
      final kbps = (bytes - before.bytes) * 8 / (at - before.at);
      samples.add((s, kbps.toDouble()));
    }
    if (samples.isEmpty) return;
    final reachable = reachableFps(
      targetFps,
      samples.map((s) => s.$1.capturedFps).whereType<double>().fold<double?>(null, (a, fps) => max(a ?? 0, fps)),
    );
    final decision = CoreOp.stream.numbers([
      reachable,
      for (final (s, kbps) in samples) ...[
        kbps, s.framesPerSecond ?? double.nan,
        switch (s.qualityLimitationReason) {'cpu' => 2, 'bandwidth' => 1, _ => 0},
      ],
    ]);
    final (best, bestKbps) = decision == null
        ? samples.reduce((a, b) => b.$2 > a.$2 ? b : a)
        : samples[decision.first];
    final measuredLevel = decision == null ? null : StreamLevel.values[decision.last];
    final StreamHealth health;
    if (measuredLevel == StreamLevel.waiting || (measuredLevel == null && bestKbps < 30)) {
      health = StreamHealth(level: StreamLevel.waiting, targetFps: targetFps);
    } else {
      final fps = best.framesPerSecond?.toDouble();
      final heldBack = switch (best.qualityLimitationReason) {
        'bandwidth' => 'upload',
        'cpu' => 'computer',
        _ => null,
      };
      final level = measuredLevel ?? (heldBack == 'computer' || (fps != null && fps < reachable * .7)
          ? StreamLevel.poor
          : heldBack == 'upload' || (fps != null && fps < reachable * .9)
          ? StreamLevel.fair
          : StreamLevel.good);
      final encoding = encodings.where((e) => e.rid == best.rid).firstOrNull ?? encodings.lastOrNull;
      health = StreamHealth(
        level: level,
        fps: fps,
        capturedFps: best.capturedFps,
        targetFps: targetFps,
        kbps: bestKbps,
        requestedKbps: best.requestedKbps,
        targetKbps: encoding?.maxBitrate == null ? null : encoding!.maxBitrate! ~/ 1000,
        width: best.frameWidth?.toInt(),
        height: best.frameHeight?.toInt(),
        onGraphicsCard: onGraphicsCard(best.encoderImplementation),
        codec: StreamHealth.sentCodec(best.mimeType, best.encoderImplementation),
        encoderTotals: StreamHealth.rateCounts(best.encoderImplementation),
        heldBack: heldBack,
      );
    }
    // A lower simulcast layer can run below the requested FPS by design.
    // Preserve the iPhone encoder's fixed frame size.
    if (!_iPhone && best.rid == encodings.last.rid) {
      final now = _shareClock.elapsed;
      final lossy = _traffic.sample(
        now,
        sent: best.packetsSent,
        lost: best.packetsLost,
        fps: best.framesPerSecond,
        kbps: bestKbps,
        unconstrained: best.qualityLimitationReason == 'none',
      );
      _pressure.sample(now, health, min(_sentAt.height, screenLimit.height), lossy: lossy);
    } else {
      _traffic.reset();
    }
    screenStartup.add(_shareClock.elapsed, health);
    screenHealth.value = health;
  }

  /// Whether a video encoder or decoder (WebRTC's name for it, as its stats give it) runs on the graphics card: ours on
  /// Windows (WMF_…), Android's (MediaCodec, c2.… that isn't Android's software one) and Apple's (VideoToolbox);
  /// OpenH264, libvpx and FFmpeg run on the processor, as does one that fell back to them.
  static bool? onGraphicsCard(String? implementation) {
    if (implementation == null || implementation.isEmpty) return null;
    final name = implementation.toLowerCase();
    // The Windows app's H.265 decoder when it couldn't start at all (the name says why).
    if (name.contains('not running')) return null;
    if (name.contains('fallback') || name.contains('processor') || name.contains('openh264') || name.contains('libvpx') || name.contains('ffmpeg')) {
      return false;
    }
    if (name.contains('c2.android') || name.contains('omx.google')) return false;
    return name.contains('wmf') || name.contains('mediacodec') || name.contains('c2.') || name.contains('videotoolbox');
  }

  /// What someone's shared screen is decoded on here (see [onGraphicsCard]); null when it can't be told.
  Future<bool?> streamOnGraphicsCard(String userId) async => onGraphicsCard(await streamDecoder(userId));

  /// The decoder playing someone's shared screen here, as WebRTC names it (e.g. WMF_H265, FFmpeg_H265 in the Windows
  /// app); null when it can't be told.
  Future<String?> streamDecoder(String userId) async {
    final person = _room?.remoteParticipants.values.where((p) => p.identity == userId).firstOrNull;
    final track = person?.videoTrackPublications
        .where((p) => p.source == TrackSource.screenShareVideo)
        .firstOrNull
        ?.track;
    if (track == null) return null;
    try {
      return (await track.getReceiverStats())?.decoderImplementation;
    } catch (_) {
      return null;
    }
  }

  // Shared screens the voice server said it holds back (their track ids), kept from its own notices: the package's
  // own value starts as "paused" and only changes when the server says something.
  final _heldBack = <String>{};

  /// For a shared screen you watch that no video comes in for: what was agreed for it, to tell where it stops (the
  /// stream stats and the performance report show it). Null when the screen isn't someone else's.
  Future<StreamArrival?> streamArrival(VideoTrack track) async {
    final room = _room;
    if (room == null) return null;
    RemoteTrackPublication? pub;
    for (final person in room.remoteParticipants.values) {
      for (final p in person.videoTrackPublications) {
        if (identical(p.track, track)) pub = p;
      }
    }
    if (pub == null) return null;
    List<String>? plays;
    var turnedDown = false;
    try {
      // Match the remote track to our local codec list by mid. With one
      // connection the server answers our offer on the publisher instead.
      // ignore: invalid_use_of_internal_member
      final pc = (room.engine.subscriber ?? room.engine.publisher)?.pc;
      final id = track.mediaStreamTrack.id;
      final offer = (await pc?.getRemoteDescription())?.sdp;
      final answer = (await pc?.getLocalDescription())?.sdp;
      if (id != null && offer != null && answer != null) {
        List<String> sections(String sdp) => sdp.split(RegExp(r'\r?\n(?=m=)'));
        String? mid(String section) => RegExp(r'^a=mid:(\S+)', multiLine: true).firstMatch(section)?.group(1);
        final offered = sections(offer).where((m) => m.startsWith('m=video') && m.contains(id)).firstOrNull;
        final wanted = offered == null ? null : mid(offered);
        final mine = wanted == null ? null : sections(answer).where((m) => mid(m) == wanted).firstOrNull;
        if (mine != null) {
          turnedDown = RegExp(r'^m=video 0 ').hasMatch(mine);
          plays = {
            for (final m in RegExp(r'^a=rtpmap:\d+ ([\w-]+)/', multiLine: true).allMatches(mine))
              if (!const {'rtx', 'red', 'ulpfec', 'flexfec-03'}.contains(m.group(1)!.toLowerCase())) m.group(1)!,
          }.toList();
        }
      }
    } catch (e) {
      debugPrint('Stream arrival: $e');
    }
    final mime = pub.mimeType;
    return StreamArrival(
      codec: mime.isEmpty ? null : mime.split('/').last.toUpperCase(),
      heldBack: _heldBack.contains(pub.sid),
      muted: pub.muted,
      plays: plays,
      turnedDown: turnedDown,
    );
  }

  /// Windows desktop capture only. Changes apply to the next frame, including while live.
  bool sharpenScreen = false;
  bool gentleSharpen = false;

  Future<void> setGentleSharpen(bool gentle) async {
    if (!Desktop.available || gentle == gentleSharpen) return;
    gentleSharpen = gentle;
    notifyListeners();
    await Desktop.screenSharpen(sharpenScreen, gentle: gentle);
    try {
      await (await SharedPreferences.getInstance()).setBool('gentleSharpen', gentle);
    } catch (e) {
      debugPrint('Saving sharpening strength: $e');
    }
  }

  Future<void> setSharpenScreen(bool on) async {
    if (!Desktop.available || on == sharpenScreen) return;
    sharpenScreen = on;
    notifyListeners();
    await Desktop.screenSharpen(on, gentle: gentleSharpen);
    try {
      await (await SharedPreferences.getInstance()).setBool('screenSharpen', on);
    } catch (e) {
      debugPrint('Saving screen sharpening: $e');
    }
  }

  /// Whether your shared screen's sound goes out with it (the Go live dialog, or Settings → Screen sharing);
  /// saved on this device. Phones apply a change at once; the Windows app and the website from the next share.
  bool shareScreenSound = true;

  Future<void> setShareScreenSound(bool on) async {
    shareScreenSound = on;
    notifyListeners();
    _syncScreenSound();
    try {
      await (await SharedPreferences.getInstance()).setBool('screenSound', on);
    } catch (e) {
      debugPrint('Saving screen sound: $e');
    }
  }

  /// How many screens are shared in the call, yours included (also blocked people's: they still load the server).
  int get screenCount {
    final room = _room;
    if (room == null) return 0;
    var count = 0;
    for (final Participant person in [?room.localParticipant, ...room.remoteParticipants.values]) {
      count += person.videoTrackPublications.where((p) => p.source == TrackSource.screenShareVideo).length;
    }
    return count;
  }

  /// The most each shared screen in this call sends now (see [ScreenLimit]).
  ScreenLimit get screenLimit => ScreenLimit.forStreams(screenCount);

  /// The limit your screen would go out under if you went live now (or are live).
  ScreenLimit get screenLimitIfLive => ScreenLimit.forStreams(screenCount + (sharingScreen ? 0 : 1));

  /// The quality your live screen goes out at (not on phones); changed while live by [setLiveScreenQuality].
  ScreenQuality? _liveQuality;

  /// The quality your live screen is captured at (frame rate, and size except for a Windows screen, which is always
  /// captured whole): going above it needs a new capture (see [setLiveScreenQuality]).
  ScreenQuality? _capturedQuality;

  /// What your live screen was shared from (the Windows app's screen or window, or a camera), to share it again at a
  /// higher quality without asking (see [setLiveScreenQuality]).
  ({String? sourceId, String? cameraId, String? label, bool window})? _liveSource;

  /// What you're live with (see [_liveSource]), for the Go live dialog to open on it; null when you aren't live.
  ({String? sourceId, String? cameraId, String? label, bool window})? get liveSource =>
      sharingScreen ? _liveSource : null;

  /// The quality your live screen goes out at (what you picked; the call's limit may lower it, see [screenLoweredTo]).
  ScreenQuality get liveScreenQuality => _liveQuality ?? screenQuality;

  /// The quality your live screen goes out at, before the call's limit (the iPhone's and Android's: 1080p 30 fps).
  ({int height, int fps, int kbps}) get _sharedAt {
    if (isPhone) return (height: 1080, fps: 30, kbps: 5000);
    final q = liveScreenQuality;
    return (height: q.height, fps: q.fps, kbps: q.kbps);
  }

  /// Use the native size and bitrate for smaller sources unless Windows is scaling
  /// to 1440p. Sender stats may still describe the previous frame after a switch.
  ({int height, int fps, int kbps}) get _sentAt {
    final shared = _sharedAt;
    final short = _sourceSize?.short;
    if (_upscaling || isPhone || short == null || short + 8 >= shared.height) return shared;
    final height = short.round();
    final preset = ScreenQuality.values.where((v) => v.height == height && v.fps == shared.fps).firstOrNull;
    final kbps = preset == null
        ? (shared.kbps * height * height / (shared.height * shared.height)).round()
        : preset.kbps;
    return (height: height, fps: shared.fps, kbps: kbps);
  }

  /// The short side of your live screen's captured picture in pixels, once it's known (see [_limitOwnScreen]).
  double? get liveSourceHeight => sharingScreen ? _sourceSize?.short : null;

  /// The short side of your biggest screen in pixels, in the Windows app (null on the website and phones, where it
  /// isn't known). Verified Windows admins can also choose an upscaled share.
  static double? get biggestScreen {
    if (kIsWeb || isPhone) return null;
    double? most;
    for (final d in WidgetsBinding.instance.platformDispatcher.displays) {
      final short = min(d.size.width, d.size.height);
      if (short > 0 && (most == null || short > most)) most = short;
    }
    return most;
  }

  /// Whether [q] is more than a picture [short] pixels tall needs (null: not known, so it fits): a lower quality at
  /// the same frame rate already covers it. Pass null when admin upscaling is available.
  static bool tallerThan(ScreenQuality q, double? short) =>
      short != null && ScreenQuality.values.any((v) => v.index < q.index && v.fps == q.fps && v.height + 8 >= short);

  /// [q], or the best quality below it that fits a picture [short] pixels tall.
  static ScreenQuality fitting(ScreenQuality q, double? short) => !tallerThan(q, short)
      ? q
      : ScreenQuality.values.lastWhere((v) => v.index < q.index && !tallerThan(v, short), orElse: () => ScreenQuality.values.first);

  // Only a fresh /api/me response grants the exception. Never use saved.admin.
  bool _screenAdmin = false;
  bool get canUpscaleScreen => mayUpscale(admin: _screenAdmin);

  static bool mayUpscale({required bool admin, bool camera = false}) =>
      Desktop.available && admin && !camera;

  void setScreenAdmin(bool admin) {
    if (_screenAdmin == admin) return;
    _screenAdmin = admin;
    if (!admin) unawaited(_setUpscale(false));
    if (sharingScreen) unawaited(_applyScreenLimit());
    notifyListeners();
  }

  bool _upscaleFor(ScreenQuality quality, ScreenLimit limit, {required bool camera}) =>
      quality == ScreenQuality.p1440fps60 && limit.height >= quality.height && mayUpscale(admin: _screenAdmin, camera: camera);

  bool _upscaling = false;
  Future<void> _setUpscale(bool on, {bool starting = false}) async {
    if (!Desktop.available || (!starting && on == _upscaling)) return;
    _upscaling = on;
    // The encoder now sees a different source. Discard its old high-water mark.
    _sourceSize = null;
    _limitChanged = DateTime.now();
    await Desktop.screenUpscale(on);
  }

  bool _changingLiveQuality = false;

  void _forgetLiveQuality() {
    unawaited(_setUpscale(false));
    _liveQuality = null;
    _capturedQuality = null;
    _liveSource = null;
    _liveCodec = null;
  }

  /// Changes your live screen's quality (also your default), mostly without sharing it again, so viewers keep
  /// watching: lower is only the encoder sending less; higher too where the capture already has it (a Windows
  /// screen is captured whole, so only a higher frame rate needs more). Otherwise the website asks the browser to
  /// capture more (it asks nobody), and the Windows app shares the same screen, window or camera again at the new
  /// quality (viewers see it pause for a moment). Not on phones (see [choosesWhatToShare]).
  Future<void> setLiveScreenQuality(ScreenQuality quality) async {
    final session = shareSession;
    if (quality != screenQuality) await setScreenQuality(quality);
    if (session != shareSession) return;
    if (!choosesWhatToShare || !sharingScreen || _changingLiveQuality || quality == _liveQuality) return;
    _changingLiveQuality = true;
    try {
      final captured = _capturedQuality ?? quality;
      final source = _liveSource;
      final camera = source?.cameraId != null;
      // A publication started at 1080p can retain its original encoding ceiling.
      // Republish at the new dimensions when switching into admin upscaling.
      final needsLargerTrack = quality.height > captured.height && _upscaleFor(quality, ScreenLimit.none, camera: camera);
      final fitsCapture = !needsLargerTrack && quality.fps <= captured.fps &&
          (quality.height <= captured.height || (!kIsWeb && !camera));
      if (!fitsCapture && kIsWeb) {
        // The browser can capture more of the same screen, tab or window without asking again.
        var track = _screen;
        for (final p in _room?.localParticipant?.videoTrackPublications ?? const <LocalTrackPublication<LocalVideoTrack>>[]) {
          if (p.source == TrackSource.screenShareVideo && p.track != null) track = p.track;
        }
        try {
          await track?.mediaStreamTrack.applyConstraints(quality.params.toMediaConstraintsMap());
          if (session != shareSession) return;
          _capturedQuality = quality;
        } catch (e) {
          // It keeps sending what it captures.
          debugPrint('Screen capture quality: $e');
        }
      } else if (!fitsCapture && source != null) {
        await setScreenShare(
          true,
          sourceId: source.sourceId,
          cameraId: source.cameraId,
          label: source.label,
          window: source.window,
          quality: quality,
        );
        return;
      }
      if (session != shareSession) return;
      _pressure.reset();
      _traffic.reset();
      _liveQuality = quality;
      notifyListeners();
      await _applyScreenLimit();
    } finally {
      _changingLiveQuality = false;
    }
  }

  ScreenLimit get _effectiveScreenLimit =>
      _pressure.cap(screenLimit, androidHeat: isAndroid ? DeviceHeat.call.value : 0);

  /// What your live screen actually goes out at, when the call's limit (see [ScreenLimit]) or the size of what you
  /// share (see [_sentAt]) makes it lower than the quality picked; else null.
  String? get screenLoweredTo {
    if (!sharingScreen) return null;
    final shared = _sharedAt, sent = _sentAt, limit = _effectiveScreenLimit;
    final height = min(sent.height, limit.height), fps = _senderFps(min(sent.fps, limit.fps));
    if (height >= shared.height && fps >= shared.fps) return null;
    return '${height}p, $fps fps';
  }

  // Keeping your live screen within the call's limit (see _limitOwnScreen).
  final _pressure = ScreenPressure();
  final _traffic = ScreenTraffic();

  int _senderFps(int requested) => _traffic.fpsCap(
    requested,
    heat: isPhone ? DeviceHeat.call.value : 0,
    autoDesktop: !isPhone && _liveSource?.cameraId == null,
  );
  final _shareClock = Stopwatch()..start();
  bool _limiting = false;
  bool _limitAgain = false;
  Timer? _limitTimer;
  // Web creates a new Dart sender wrapper on each read. LiveKit retains
  // the transceiver, so repeated checks keep the original encoding limits.
  rtc.RTCRtpTransceiver? _limitedTransceiver;
  ({int? bitrate, int? fps, double scale, List<int?> smallerRates})? _senderBase;
  ({double short, double long})? _sourceSize;
  DateTime _limitChanged = DateTime(0);

  /// Keeps your live screen within the call's [screenLimit], one run at a time (runs asked for meanwhile run after).
  Future<void> _applyScreenLimit() async {
    if (_limiting) {
      _limitAgain = true;
      return;
    }
    _limiting = true;
    try {
      do {
        _limitAgain = false;
        await _limitOwnScreen();
      } while (_limitAgain);
    } catch (e) {
      debugPrint('Screen limit: $e');
    } finally {
      _limiting = false;
    }
  }

  /// Whether your live screen is told to keep its frame rate and sharpness both (see [_keepWhole]).
  bool _keptWhole = false;

  /// A screen encoded on the graphics card keeps every frame at full size (the Windows app; see
  /// .github/whole-game-share.ps1). WebRTC takes the time a frame spends in the graphics card's encoder for processor
  /// load, so while a game kept the card busy it left out frames to relieve a processor that had little to do. Your
  /// upload still sets the bitrate. Encoded on the processor it can lower the frame rate, as before.
  Future<void> _keepWhole(LocalVideoTrack track) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.windows) return;
    final whole = screenOnGraphicsCard == true;
    if (whole == _keptWhole) return;
    _keptWhole = whole;
    await track.setDegradationPreference(
      whole ? DegradationPreference.maintainFramerateAndResolution : DegradationPreference.maintainResolution,
    );
  }

  /// Lowers (or raises back) your live screen's sharpness, frame rate and bitrate to the call's [screenLimit], without
  /// sharing it again: the top copy's encoder is told to scale down, so viewers keep watching. Smaller copies (720p,
  /// 360p; phones send none) keep those heights, from the real picture, and go at the same frame rate as the top one. Changes nothing when nothing
  /// needs lowering.
  Future<void> _limitOwnScreen() async {
    if (reconnecting) return;
    final local = _room?.localParticipant;
    LocalVideoTrack? track;
    for (final p in local?.videoTrackPublications ?? const <LocalTrackPublication<LocalVideoTrack>>[]) {
      if (p.source == TrackSource.screenShareVideo && p.track != null) track = p.track;
    }
    final transceiver = track?.transceiver;
    if (track == null || transceiver == null) {
      _forgetScreenLimit();
      return;
    }
    final sender = transceiver.sender;
    final encodings = sender.parameters.encodings;
    if (encodings == null || encodings.isEmpty) return;
    // The encodings go from the smallest copy to the full one.
    final top = encodings.last;
    if (!identical(transceiver, _limitedTransceiver)) {
      _forgetScreenLimit();
      _limitedTransceiver = transceiver;
      _senderBase = (
        bitrate: top.maxBitrate,
        fps: top.maxFramerate,
        scale: top.scaleResolutionDownBy ?? 1,
        smallerRates: [for (var i = 0; i < encodings.length - 1; i++) encodings[i].maxBitrate],
      );
      _screenViewers.somebody();
      // Checked every few seconds while live: the screen's real size is learned from what's sent (below).
      _limitTimer = Timer.periodic(const Duration(seconds: 5), (_) => unawaited(_applyScreenLimit()));
    }
    final paused = !encodings.any((e) => e.active);
    if (paused && !watchingOwnScreen && !ScreenViewers.wanted(track)) {
      _screenViewers.nobody();
    } else {
      _screenViewers.somebody();
    }
    final shared = _sharedAt;
    final base = _senderBase!;
    // The captured picture's size (a screen can be smaller than the quality chosen), read from what's being sent
    // once the last change has settled; the most seen is kept, as the encoder also sends smaller while it's short of
    // upload or processor. Sides are short and long, so a phone turned on its side stays the same. Until it's known:
    // Android's screen (it captures the whole screen as it is), the iPhone's 1080p-sized frames, else the chosen height.
    if (paused) {
      // Dynacast has suspended every layer. Keep checking for a restart,
      // but skip building a full WebRTC report while nobody receives it.
      _healthBytes.clear();
      _pressure.reset();
      _traffic.reset();
      if (screenHealth.value?.level != StreamLevel.waiting) {
        screenHealth.value = StreamHealth(level: StreamLevel.waiting, targetFps: shared.fps);
      }
    } else if (DateTime.now().difference(_limitChanged) > const Duration(seconds: 3)) {
      try {
        final topScale = top.scaleResolutionDownBy ?? 1;
        final changed = _limitChanged;
        final stats = ScreenSenderStats.read(await sender.getStats(), trackId: track.mediaStreamTrack.id);
        if (reconnecting || changed != _limitChanged || !identical(transceiver, _limitedTransceiver)) return;
        _judgeStream(stats, encodings, top.maxFramerate ?? _sharedAt.fps);
        for (final s in stats) {
          if (s.rid != null && s.rid != top.rid) continue;
          final gpu = onGraphicsCard(s.encoderImplementation);
          if (gpu != null && gpu != screenOnGraphicsCard) {
            screenOnGraphicsCard = gpu;
            notifyListeners();
          }
          final heldBack = switch (s.qualityLimitationReason) {
            'bandwidth' => 'upload',
            'cpu' => 'computer',
            _ => null,
          };
          if (heldBack != screenHeldBack) {
            screenHeldBack = heldBack;
            notifyListeners();
          }
          final size = s.sourceSize(topScale, desktopHeight: isPhone ? null : shared.height);
          if (size == null) continue;
          final seen = _sourceSize;
          _sourceSize = (
            short: max(seen?.short ?? 0, size.short),
            long: max(seen?.long ?? 0, size.long),
          );
        }
        await _keepWhole(track);
      } catch (_) {}
    }
    final limit = _effectiveScreenLimit;
    // Avoid upscaling only to shrink the same frame again under a room or network limit.
    final upscale = _upscaleFor(liveScreenQuality, limit, camera: _liveSource?.cameraId != null);
    if (upscale != _upscaling && _liveSource != null) {
      await _setUpscale(upscale);
      if (reconnecting || !identical(transceiver, _limitedTransceiver)) return;
    }
    final source = _sourceSize ?? _guessSourceSize(shared.height * base.scale);
    final sent = _sentAt;
    final maxShort = min(sent.height, limit.height).toDouble();
    // A phone's one copy also keeps its long side within 1080p's (a phone's screen is often bigger, up to 1440x3200,
    // which made Android's encoder fall behind and the picture choppy). The iPhone's one copy keeps its
    // full size: its H.264 encoder is handed the full frame whatever the copy's size, and wrote past a smaller copy's
    // buffer until the app crashed (see _iPhonePublish). Its lower limit then comes from bitrate and frame rate.
    final scale = _iPhone
        ? base.scale
        : base.scale *
            max(1.0, max(source.short / base.scale / maxShort, isPhone ? source.long / base.scale / (maxShort * 16 / 9) : 0));
    // The frame rate and bitrate of the quality it goes out at (see setLiveScreenQuality), within the limit.
    final fps = _senderFps(min(isPhone ? base.fps ?? sent.fps : sent.fps, limit.fps));
    final bitrate = isPhone
        ? min(base.bitrate ?? sent.kbps * 1000, limit.kbps * 1000)
        : limit.capKbps(sent.kbps) * 1000;
    final changed = await applyScreenLimits(
      sender,
      sourceHeight: source.short,
      fullScale: scale,
      fps: fps,
      bitrate: bitrate,
      smallerRates: base.smallerRates,
    );
    if (changed && !reconnecting && identical(transceiver, _limitedTransceiver)) {
      _limitChanged = DateTime.now();
      notifyListeners();
    }
  }

  /// The captured picture's size until it's learned from what's sent (see [_limitOwnScreen]).
  ({double short, double long}) _guessSourceSize(double height) {
    if (_iPhone) return (short: 1080, long: 1920);
    if (isAndroid) {
      final screen = WidgetsBinding.instance.platformDispatcher.displays.firstOrNull?.size;
      if (screen != null && screen.width > 0 && screen.height > 0) {
        return (short: min(screen.width, screen.height), long: max(screen.width, screen.height));
      }
    }
    return (short: height, long: height * 16 / 9);
  }

  void _forgetScreenLimit() {
    _screenViewers.forget();
    _limitTimer?.cancel();
    _limitTimer = null;
    _limitedTransceiver = null;
    _senderBase = null;
    _sourceSize = null;
    _limitChanged = DateTime(0);
    _keptWhole = false;
    screenHeldBack = null;
    screenStartup.clear();
    screenHealth.value = null;
    _pressure.reset();
    _traffic.reset();
    _healthBytes.clear();
  }

  /// Whether you see your own shared screen in the call (off by default: a picture of your own screen is rarely
  /// needed, and it costs a little).
  bool watchingOwnScreen = false;

  void setWatchingOwnScreen(bool on) {
    if (watchingOwnScreen == on) return;
    watchingOwnScreen = on;
    if (on) _screenViewers.somebody();
    notifyListeners();
  }

  /// A picker opened in another call, or before the stream was stopped,
  /// must never start sharing in the current call.
  (int, int, bool) get shareSession => (_joins, _shareChangeId, sharingScreen);
  int _shareChangeId = 0;

  /// What you share when you go live, chosen in the call (see GoLiveDialog): a screen or window ([sourceId] on
  /// Windows; on the website the browser asks), or a camera or capture card ([cameraId]) sent like a shared screen,
  /// so people watch it the same way.
  String? sharingFrom;

  /// Starts sharing (see [sharingFrom]), or stops. [quality] also becomes your default. Sent at that quality, with
  /// smaller copies (720p and 360p) for viewers who show it small or have slow internet, in H.264 where it can be
  /// (see [_screenCodec]). Sharing again while live switches over.
  /// [withSound]: whether the screen's sound goes too (also becomes your default; see [shareScreenSound]).
  /// [window]: [sourceId] is an app's window; closing that app ends the stream (see [_watchSharedWindow]).
  /// [fresh]: you went live yourself (the Go live dialog), not the app sharing the same screen again.
  Future<void> setScreenShare(
    bool on, {
    String? sourceId,
    bool window = false,
    String? cameraId,
    String? label,
    ScreenQuality? quality,
    bool? withSound,
    bool fresh = false,
  }) async {
    final local = _room?.localParticipant;
    if (local == null) return;
    if (_iPhone) {
      try {
        if (on) {
          await BroadcastManager().requestActivation();
        } else {
          sharingFrom = null;
          watchingOwnScreen = false;
          _endOwnStreamNow();
          final closed = _closeScreen(local);
          notifyListeners();
          // iOS stops recording the screen straight away, while the stream is taken down from the call.
          await Future.wait([local.setScreenShareEnabled(false), BroadcastManager().requestStop(), closed]);
          // One that never came: LiveKit doesn't say when it couldn't share it (see [_send]).
          await _dropLostScreens(local);
        }
      } catch (e) {
        debugPrint('Screen share: $e');
      } finally {
        notifyListeners();
      }
      return;
    }
    // One change at a time: a second change while the first is still capturing or publishing (another quality, the
    // Go live dialog, the share button) would otherwise publish a second screen next to the first.
    // Invalidate old encoder and viewer callbacks before awaiting anything.
    // They must never republish a source after Stop or another selection.
    final change = ++_shareChangeId;
    bool current() => _room?.localParticipant == local && change == _shareChangeId;
    _codecSwitch?.cancel();
    _codecSwitch = null;
    _encoderCheck?.cancel();
    _encoderCheck = null;
    _liveCodec = null;
    _watchSharedWindow(null);
    final previous = _screenShareChange;
    final done = Completer<void>();
    _screenShareChange = done.future;
    // Android may still be negotiating the video. Stop the mixer now.
    if (isAndroid && !on) _endOwnStreamNow();
    // One still on its way stops now, not once the voice server has answered.
    final closed = _closeScreen(local);
    await previous;
    await closed;
    try {
      if (_room?.localParticipant != local || (on && !current())) return;
      if (!isAndroid && !on) _endOwnStreamNow();
      await _unpublishOwnScreens(local);
      if (_room?.localParticipant != local || (on && !current())) return;
      if (!on) {
        sharingFrom = null;
        _forgetLiveQuality();
        watchingOwnScreen = false;
        if (isAndroid) await _stopScreenService();
        return;
      }
      if (quality != null && quality != screenQuality) await setScreenQuality(quality);
      if (withSound != null && withSound != shareScreenSound) await setShareScreenSound(withSound);
      // Going live yourself tries a codec again that didn't start earlier (a graphics card encoder can be busy for
      // a moment): only a graphics card without an AV1 encoder stays given up on.
      if (fresh) {
        _codecFailed.removeWhere((c) => !_codecGone.contains(c));
        codecTrouble.removeWhere((c, _) => !_codecGone.contains(c));
      }
      final q = screenQuality;
      await _setUpscale(_upscaleFor(q, screenLimitIfLive, camera: cameraId != null), starting: true);
      if (!current()) return;
      // Probe Windows hardware while awaiting capture. Recheck viewer support
      // at publish time, since viewers may change during the picker.
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows && _autoCodecs.isNotEmpty) {
        unawaited(canShareIn(_autoCodecs.first).catchError((Object _) => false));
      }
      final LocalVideoTrack track;
      LocalAudioTrack? sound;
      if (isAndroid) {
        // Android's "Start recording or casting?" prompt first; capturing may only start once the screen sharing
        // service runs (ScreenShareService.kt). Each share asks again (Android 14 and newer allow one use per yes).
        if (!await askToCapture() || !current()) return;
        if (await _screenService.invokeMethod<bool>('start') != true) throw StateError('screen sharing service');
        try {
          if (!current()) {
            await _stopScreenService();
            return;
          }
          track = await LocalVideoTrack.createScreenShareTrack(
            const ScreenShareCaptureOptions(maxFrameRate: 30, params: _phoneScreen),
          );
        } catch (_) {
          await _stopScreenService();
          rethrow;
        }
      } else if (cameraId != null) {
        final camera = await LocalVideoTrack.createCameraTrack(
          CameraCaptureOptions(deviceId: cameraId, params: q.params, maxFrameRate: q.fps.toDouble()),
        );
        // The same picture, published as a shared screen (LiveKit has no public way to do this).
        // ignore: invalid_use_of_internal_member
        track = LocalVideoTrack(TrackSource.screenShareVideo, camera.mediaStream, camera.mediaStreamTrack, camera.currentOptions);
      } else {
        (track, sound) = await _captureScreen(
          ScreenShareCaptureOptions(sourceId: sourceId, maxFrameRate: q.fps.toDouble(), params: q.params),
          // iOS sends ReplayKit audio through the cleaned microphone mix only.
          withSound: shareScreenSound && !isIOS,
        );
      }
      try {
        if (!current()) throw StateError('Screen capture cancelled');
        final better = await _betterCodec(local);
        final sendCodec = better ?? await _screenCodec();
        if (!current()) throw StateError('Screen codec selection cancelled');
        screenOnGraphicsCard = null;
        final sharedFps = isAndroid ? 30 : q.fps;
        if (!isPhone) {
          _liveQuality = _capturedQuality = q;
          _liveSource = (sourceId: sourceId, cameraId: cameraId, label: label, window: window);
        }
        // A Stop during publish must win over the later published event.
        if (isAndroid) _ownStreamStopped = false;
        _screen = track;
        _screenSound = sound;
        // The browser's own "Stop sharing": LiveKit only minds it once the screen is listed.
        // ignore: invalid_use_of_internal_member
        track.createListener().on<TrackEndedEvent>((_) {
          if (!identical(track, _screen) || local.videoTrackPublications.any((p) => identical(p.track, track))) return;
          unawaited(setScreenShare(false));
        });
        // LiveKit sends everything it lists once more when it had to connect all over again. A screen that goes out just
        // before that is asked for twice: the voice server never answers the second time, and the share ends 20 s later.
        for (var i = 0; reconnecting && current() && i < 300; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        if (!current()) throw StateError('Screen share cancelled');
        await _send(local, track, wanted: () => current() && !serverMuted, () => local.publishVideoTrack(
          track,
          publishOptions: VideoPublishOptions(
            videoCodec: sendCodec,
            // H.265 and AV1 go out as one full copy: Windows' H.265 encoder makes no smaller ones, and asked for
            // them it sent nothing at all (the stream stayed black for everyone); our AV1 encoder makes one layer
            // (whatever layering LiveKit asks AV1 for). While someone watches who can't play it, the screen is
            // shared in a codec they play instead (H.264 with its smaller copies).
            // Android also sends one copy, as the iPhone does: its hardware encoder made the full, 720p and 360p
            // copies one after another for every frame and fell behind, so the stream lagged for everyone.
            // A library whose H.265 encoder makes one copy per size (webrtc-win-h265-copies, on trial) sends the
            // smaller copies in H.265 too.
            simulcast: (better == null || (better == 'h265' && _h265MakesCopies)) && !isAndroid,
            // No second codec beside a better one: the whole stream changes instead (see _checkScreenCodec).
            backupVideoCodec: better != null ? const BackupVideoCodec(enabled: false) : VideoPublishOptions.defualtBackupVideoCodec,
            screenShareEncoding: isAndroid
                ? _phoneScreen.encoding
                : VideoEncoding(
                    maxBitrate: screenLimitIfLive.capKbps(q.kbps) * 1000,
                    maxFramerate: q.fps,
                  ),
            // The smaller copies are what most viewers get (LiveKit picks a copy by the tile's size in screen
            // points, so anything shown under about 1280 points wide gets the 720p or 360p one): at the chosen frame
            // rate, so a 60 fps screen stays smooth for them too.
            screenShareSimulcastLayers: [
              if (q != ScreenQuality.p720fps30)
                VideoParameters(
                  dimensions: VideoDimensionsPresets.h720_169,
                  encoding: VideoEncoding(
                    maxBitrate: screenCopyKbps(720, sharedFps) * 1000,
                    maxFramerate: sharedFps,
                  ),
                ),
              VideoParameters(
                dimensions: VideoDimensionsPresets.h360_169,
                encoding: VideoEncoding(
                  maxBitrate: screenCopyKbps(360, sharedFps) * 1000,
                  maxFramerate: sharedFps,
                ),
              ),
            ],
            // A computer's screen stays sharp (text stays readable) when upload or processor runs short; a phone's
            // stays smooth, as before.
            degradationPreference: isPhone ? DegradationPreference.maintainFramerate : DegradationPreference.maintainResolution,
          ),
        ));
        if (!current()) throw StateError('Screen publication cancelled');
        if (sound != null) {
          if (sound.mediaStreamTrack.id case final id?) (_screenSoundIds[local] ??= <String>{}).add(id);
          bool wanted() => current() && !serverMuted && identical(sound, _screenSound) && identical(track, _screen);
          Future<void> send() => _send(local, sound!, wanted: wanted,
              () => local.publishAudioTrack(sound!, publishOptions: _screenSoundOptions));
          // ignore: invalid_use_of_internal_member
          Object? connection() => local.room.engine.publisher?.pc;
          final first = connection();
          try {
            // LiveKit stops one it started itself when it can't be sent, and then it's gone for good.
            await sound.start();
            await send();
          } catch (e) {
            debugPrint('Screen sound: $e');
            // The connection was lost just as it went out, and LiveKit only sends again what it had sent. So it goes out
            // once more, after the picture: one that isn't listed yet looks like a leftover (see _dropLostScreens).
            bool back() => !reconnecting && local.trackPublications.values.any((p) => identical(p.track, track));
            for (var i = 0; i < 120 && wanted() && !back(); i++) {
              await Future<void>.delayed(const Duration(milliseconds: 250));
            }
            var out = false;
            if (wanted() && back() && !identical(connection(), first)) {
              try {
                await send();
                out = true;
              } catch (e) {
                debugPrint('Screen sound: $e');
              }
            }
            if (!out) {
              // The picture still goes out without its sound.
              if (wanted()) onScreenSilent?.call();
              if (identical(sound, _screenSound)) _screenSound = null;
              await sound.stop();
            }
          }
        }
        if (!current()) throw StateError('Screen sound publication cancelled');
        sharingFrom = label;
        if (window && sourceId != null && cameraId == null) _watchSharedWindow(sourceId);
        if (better != null) {
          _checkScreenEncoder(track, better, (sourceId: sourceId, cameraId: cameraId, label: label, window: window));
        }
        _liveCodec = isPhone ? null : better ?? 'h264';
        _checkScreenCodec();
        // Nothing else of yours goes out beside it (see _dropLostScreens).
        await _dropLostScreens(local);
        // At most what the call's limit allows (see ScreenLimit).
        unawaited(_applyScreenLimit());
      } catch (_) {
        _forgetLiveQuality();
        if (identical(track, _screen)) _screen = _screenSound = null;
        await track.stop();
        await sound?.stop();
        // A publish that failed halfway can leave its sender going out.
        await _dropLostScreens(local);
        if (isAndroid) await _stopScreenService();
        rethrow;
      }
    } catch (e) {
      await _setUpscale(false);
      // Cancelling the browser's "choose what to share" (or Android's prompt) lands here too.
      debugPrint('Screen share: $e');
    } finally {
      done.complete();
      notifyListeners();
    }
  }

  Future<void> _screenShareChange = Future.value();

  /// While you share an app's window (Windows app): checks every second that the window is still open, and ends the
  /// stream once the app is closed (else viewers would keep watching its last picture). Null stops checking.
  void _watchSharedWindow(String? sourceId) {
    _sharedWindowCheck?.cancel();
    _sharedWindowCheck = null;
    if (sourceId == null || sharedWindowOpen(sourceId) == null) return;
    _sharedWindowCheck = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!sharingScreen) {
        if (_room == null) timer.cancel();
        return;
      }
      if (sharedWindowOpen(sourceId) != false) return;
      timer.cancel();
      if (_sharedWindowCheck == timer) _sharedWindowCheck = null;
      debugPrint('Screen: the shared window was closed, ending the stream');
      unawaited(setScreenShare(false));
    });
  }

  Timer? _sharedWindowCheck;

  /// Takes down every screen (and screen sound) you publish. LiveKit's setScreenShareEnabled(false) takes down only
  /// the first, and only when it isn't muted, so a screen left over from an earlier share would stay up beside the
  /// new one (viewers then see your screen twice or more).
  Future<void> _unpublishOwnScreens(LocalParticipant local) async {
    // Stop audio first so the video-ended listener doesn't race us to unpublish it.
    final screens = [
      for (final source in [TrackSource.screenShareAudio, TrackSource.screenShareVideo])
        for (final pub in local.trackPublications.values)
          if (pub.source == source) pub.sid,
    ];
    for (final sid in screens) {
      if (!local.trackPublications.containsKey(sid)) continue;
      try {
        await local.removePublishedTrack(sid);
      } catch (e) {
        debugPrint('Unpublishing screen: $e');
      }
    }
    await _dropLostScreens(local);
  }

  /// The screen sounds you've shared (their track ids), to find one left sending (see [_dropLostScreens]).
  static final _screenSoundIds = Expando<Set<String>>();

  /// Stops and takes down any screen still being sent that LiveKit no longer lists as yours. LiveKit only takes down
  /// what's in its list, but a share can fall out of it and keep going out (a publish that failed halfway, or a
  /// reconnect while switching): viewers then see your screen twice, and still see it after you stop, even after
  /// they leave and rejoin. Any video sender no publication owns is such a leftover, but for your camera and the screen
  /// you share now: they may be on their way, or on it again (see [_camera]). Sounds only when they were a screen's.
  Future<void> _dropLostScreens(LocalParticipant local) async {
    // ignore: invalid_use_of_internal_member
    final engine = local.room.engine;
    // ignore: invalid_use_of_internal_member
    final pc = engine.publisher?.pc;
    if (pc == null) return;
    final owned = <String>{};
    for (final track in {_camera, _screen, _screenSound, for (final pub in local.trackPublications.values) pub.track}) {
      if (track == null) continue;
      if (track.mediaStreamTrack.id case final id?) owned.add(id);
      if (track is LocalVideoTrack) {
        for (final backup in track.simulcastCodecs.values) {
          if (backup.mediaStreamTrack.id case final id?) owned.add(id);
        }
      }
    }
    var dropped = false;
    try {
      final senders = await pc.getSenders();
      final sounds = _screenSoundIds[local];
      sounds?.retainAll({...owned, for (final sender in senders) ?sender.track?.id});
      for (final sender in senders) {
        final media = sender.track;
        if (media == null || media.id == null || owned.contains(media.id)) continue;
        if (media.kind != 'video' && sounds?.contains(media.id) != true) continue;
        debugPrint('Screen: taking down a leftover ${media.kind} that was still being sent');
        try {
          await media.stop();
        } catch (_) {
          // Already stopped.
        }
        try {
          await pc.removeTrack(sender);
          dropped = true;
        } catch (e) {
          debugPrint('Leftover screen: $e');
        }
        sounds?.remove(media.id);
      }
    } catch (e) {
      debugPrint('Leftover screens: $e');
    }
    if (dropped) _tellTakenOut(local);
    // ignore: invalid_use_of_internal_member
    if (dropped) unawaited(_freeEndedVideos(local.room));
  }

  /// Whether the voice server lets a connection with a stopped place in it go on after a short drop. LiveKit does since
  /// 1.14.0. An older one finds that the places don't match and refuses: you'd have to connect all over again, which
  /// everyone hears.
  static bool _takesStoppedPlaces(String? version) {
    final parts = RegExp(r'^(\d+)\.(\d+)').firstMatch(version ?? '');
    if (parts == null) return false;
    final major = int.parse(parts[1]!);
    return major > 1 || major == 1 && int.parse(parts[2]!) >= 14;
  }

  /// The connection whose ended videos are being let go of, and whether one ended since they were last counted.
  Object? _freeing;
  bool _endedMeanwhile = false;

  /// This many ended videos may wait for a quiet moment. One more, and one of them goes at once: they hold about 50 MB
  /// each (a camera) to 100 MB (a 1080p screen).
  static const _mostEndedVideos = 3;

  /// Lets go of the encoder and the pictures of every video you no longer send (about 50 MB for a camera, 100 MB for a
  /// 1080p screen). LiveKit only takes the track out: WebRTC then keeps the video's place in the connection ready to
  /// send again, until you leave the call. A stopped place goes, and the next thing you send gets it.
  ///
  /// While WebRTC shuts the encoder down nobody's voice comes through, yours neither: the thread all sound goes over
  /// waits for it. The phone or the graphics card decides how long that takes, and WebRTC sets no limit. So one goes at a
  /// time, when nobody would hear it (see [_mayFreeVideo]). Don't await this: it can take as long as people talk.
  ///
  /// By what the connection itself says, once LiveKit is done with the video, and not by the place LiveKit remembers:
  /// that one never learns its name (`mid`), by which iOS finds the one to stop, and Android has mostly let go of it.
  Future<void> _freeEndedVideos(Room room) async {
    // ignore: invalid_use_of_internal_member
    final engine = room.engine;
    // ignore: invalid_use_of_internal_member
    final pc = engine.publisher?.pc;
    if (pc == null || !_takesStoppedPlaces(room.serverVersion)) return;
    // With one connection for everything ([singleConnection], a try-out) what you receive could get the place: untested.
    // ignore: invalid_use_of_internal_member
    if (engine.signalClient.useV1SignalPath) return;
    _endedMeanwhile = true;
    if (_freeing == pc) return;
    _freeing = pc;
    // You left, or it's a new connection: the old one took all it had with it. One that's lost for a moment is looked
    // at again once it's back.
    bool over() =>
        // ignore: invalid_use_of_internal_member
        _room != room || reconnecting || engine.publisher?.pc != pc || room.connectionState != ConnectionState.connected;
    try {
      var waiting = 0; // as last counted
      for (var failed = 0;;) {
        final may = waiting > 0 && await _mayFreeVideo(room, waiting);
        if (over()) return;
        if (may || _endedMeanwhile) {
          _endedMeanwhile = false;
          var freed = false;
          try {
            // Listed again right before one goes: Android lets go of the places it listed before.
            final ended = await _endedVideos(pc);
            waiting = ended.length;
            if (waiting == 0 && !_endedMeanwhile) return;
            if (!may || waiting == 0) continue; // now it's known how many there are
            if (over()) return;
            await ended.first.stop();
            freed = true;
            waiting--;
            failed = 0;
          } catch (e) {
            // The Windows app can't list the places while one that was just stopped waits for the voice server's answer
            // (its plugin misspells that state), so a video that ended right after another is looked for again.
            debugPrint('Ended video: $e');
            _endedMeanwhile = true;
            failed++;
          }
          // It goes once the voice server knows. LiveKit asks a moment later, so together with what it just took down.
          // ignore: invalid_use_of_internal_member
          if (freed) await engine.negotiate();
          if (waiting == 0 && !_endedMeanwhile) return;
        }
        // Less often while it keeps failing, but it isn't given up: the others that wait would stay until you leave.
        await Future<void>.delayed(Duration(seconds: failed < 5 ? 1 : 10));
      }
    } finally {
      if (_freeing == pc) _freeing = null;
    }
  }

  /// The places in the connection of the videos you no longer send.
  static Future<List<rtc.RTCRtpTransceiver>> _endedVideos(rtc.RTCPeerConnection pc) async {
    final sdp = (await pc.getLocalDescription())?.sdp ?? '';
    // Everything you send goes through the connection of its first section. With that one stopped WebRTC would set
    // up a new connection, which the voice server doesn't expect: nobody would hear you any more. It's for
    // messages, unless a video was the first thing you sent.
    final first = RegExp(r'^a=mid:(\S+)', multiLine: true).firstMatch(sdp)?[1];
    if (first == null) return const [];
    return [
      for (final place in await pc.getTransceivers())
        if (place.receiver.track?.kind == 'video' && place.sender.track == null && place.mid.isNotEmpty && place.mid != first)
          // Only taking it down makes it inactive: one that is paused, or gets another picture, isn't.
          if (await place.getDirection() == rtc.TransceiverDirection.Inactive) place,
    ];
  }

  /// Whether one of the [waiting] ended videos may go now: when nobody would hear the gap it makes in every voice, or
  /// when too many wait.
  Future<bool> _mayFreeVideo(Room room, int waiting) async {
    if (waiting > _mostEndedVideos || room.remoteParticipants.isEmpty) return true;
    // A stream stops for that moment too, and is seldom without sound: a single video stays until it's over.
    if (waiting == 1 && (_watching.isNotEmpty || sharingScreen)) return false;
    // Two looks: a single one is often just between two words.
    if (!await _nothingToHear(room)) return false;
    await Future<void>.delayed(const Duration(seconds: 1));
    return _nothingToHear(room);
  }

  /// Whether nobody speaks and no stream plays, for you and for the others. The soundboard and the app's own sounds don't
  /// go through the call's connection, so they don't count.
  Future<bool> _nothingToHear(Room room) async {
    if (youSpeaking || !deafened && room.remoteParticipants.keys.any(speakingNow)) return false;
    // The voice server says who speaks a third of a second late (up to two thirds): the connections know at once.
    final yours = sending || sharingScreen, theirs = !deafened;
    for (final report in await _allStats(room, outgoing: yours, incoming: theirs)) {
      if (!(yours && report.type == 'media-source' || theirs && report.type == 'inbound-rtp')) continue;
      final level = report.values['audioLevel'];
      if (level is num && level >= _loudEnough * 2) return false;
    }
    return true;
  }

  /// A shared screen or window with its sound (the Windows app and the website). Windows: a whole screen sends
  /// everything you hear except this app (so the call's voices don't go back out); with a mixer like Elgato Wave Link
  /// playing, the sound of the apps on every output device but the mixer, so your microphone it plays back isn't sent
  /// (native/flutter_webrtc). A window sends only its app's sound.
  /// Browsers ask in their own "choose what to share" (a tab's sound, or on Windows the whole computer's for a
  /// screen), and leave this page's own sound out where they can. Without sound (none chosen, or it can't be
  /// captured, or [withSound] off), just the picture.
  static Future<(LocalVideoTrack, LocalAudioTrack?)> _captureScreen(
    ScreenShareCaptureOptions options, {
    bool withSound = true,
  }) async {
    final constraints = <String, dynamic>{
      // Safari 17 shares at a low resolution when given one (as LiveKit does there).
      'video': kIsWeb && lkBrowser() == BrowserType.safari && lkBrowserVersion().major == 17
          ? true
          : options.toMediaConstraintsMap(),
      // Game and video sound as it is: the microphone's clean-up would take it for echo or noise.
      'audio': withSound
          ? {
              'echoCancellation': false,
              'noiseSuppression': false,
              'autoGainControl': false,
              if (kIsWeb) ...{'restrictOwnAudio': true, 'suppressLocalAudioPlayback': false},
            }
          : false,
      if (kIsWeb) 'systemAudio': withSound ? 'include' : 'exclude',
    };
    final stream = await rtc.navigator.mediaDevices.getDisplayMedia(constraints);
    final video = stream.getVideoTracks();
    if (video.isEmpty) {
      await stream.dispose();
      throw StateError('No picture shared');
    }
    // ignore: invalid_use_of_internal_member
    final track = LocalVideoTrack(TrackSource.screenShareVideo, stream, video.first, options);
    final audio = withSound ? stream.getAudioTracks().firstOrNull : null;
    // Sound captured anyway (in case a capturer ignores 'audio': false) isn't sent.
    if (!withSound) {
      for (final a in stream.getAudioTracks()) {
        await a.stop();
      }
    }
    final audioStream = !kIsWeb && defaultTargetPlatform == TargetPlatform.windows && audio != null
        ? _ScreenAudioStream(stream)
        : stream;
    // ignore: invalid_use_of_internal_member
    final sound = audio == null ? null : LocalAudioTrack(TrackSource.screenShareAudio, audioStream, audio, const AudioCaptureOptions());
    return (track, sound);
  }

  /// A shared screen's sound: stereo at music quality, sent all the time (DTX would cut quiet parts).
  static const _screenSoundOptions = AudioPublishOptions(
    name: 'screen_audio',
    encoding: AudioEncoding.presetMusicHighQualityStereo,
    dtx: false,
    red: false,
  );

  /// Android's "Start recording or casting?". The plugin only asks on a real phone, so a test answers it itself.
  @visibleForTesting
  Future<bool> Function() askToCapture = rtc.Helper.requestCapturePermission;

  /// Ends Android's screen sharing service and its notification (ScreenShareService.kt).
  static Future<void> _stopScreenService() async {
    try {
      await _screenService.invokeMethod<void>('stop');
    } catch (e) {
      debugPrint('Screen sharing service: $e');
    }
  }

  /// The codec a shared screen goes out in: H.264 where this device can send it, else VP8 (LiveKit's default).
  /// VP8 is encoded on the processor, and a 1440p or 1080p 60 fps screen in VP8 (with its smaller copies) made
  /// computers lag, and the picture got blurrier as the encoder fell behind. H.264 is encoded by the graphics card
  /// where it can be (the Windows app: our own WebRTC library, native/libwebrtc, which also decodes it on the graphics
  /// card), and is lighter than VP8 where it can't; everyone can watch it. Anyone who can't gets a VP8 copy (LiveKit's
  /// backup codec).
  static String? _screenCodecFound;
  static Future<String> _screenCodec() async {
    if (_screenCodecFound != null) return _screenCodecFound!;
    await VoiceLibrary.load();
    var codec = 'vp8';
    try {
      final caps = await rtc.getRtpSenderCapabilities('video');
      if ((caps.codecs ?? const []).any((c) => c.mimeType.toLowerCase() == 'video/h264')) codec = 'h264';
    } catch (e) {
      debugPrint('Video codecs: $e');
      return codec; // Retry capability discovery on the next share.
    }
    return _screenCodecFound = codec;
  }

  /// The screens being shared in the call: yours first, then the others' (not people you blocked).
  List<SharedScreen> get screens {
    final room = _room;
    if (room == null) return const [];
    final local = room.localParticipant;
    return [
      if (local != null)
        for (final p in local.videoTrackPublications)
          if (p.source == TrackSource.screenShareVideo && p.track != null)
            SharedScreen(id: local.identity, name: local.name, track: p.track!, isYou: true),
      for (final person in room.remoteParticipants.values)
        if (!_blocked.contains(person.identity))
          for (final p in person.videoTrackPublications)
            if (p.source == TrackSource.screenShareVideo && p.subscribed && p.track != null)
              SharedScreen(
                id: person.identity,
                name: person.name.isEmpty ? 'Someone' : person.name,
                track: p.track!,
                isYou: false,
              ),
    ];
  }

  // Start the plugins while the join dialog is open. The model and the
  // microphone wait for a confirmed join with capture enabled.
  Future<void> prepareWindowsAudio() async {
    if (!Desktop.available || connected || connecting || (VoiceLibrary.loaded && _playsRead != null)) return;
    try {
      await VoiceLibrary.load();
      if (connected || connecting || !windowActive.value) return;
      await Future.wait([
        _readPlays(),
        Desktop.dontDuckOtherSounds(),
        setMicChain(processing),
      ]);
    } catch (e) {
      debugPrint('Preparing voice: $e');
    }
  }

  /// Gets the open group's rooms ready to join: fetches their voice passes and starts connecting to the voice
  /// service, so a click on a room only has to finish the last step.
  Future<void> warmUp(Api api, Iterable<String> roomIds) async {
    final session = (api.baseUrl, api.token, api.device);
    bool changed() => session != (api.baseUrl, api.token, api.device);
    final pass = await _passes.warm(api, roomIds);
    if (changed() || pass == null || connected || connecting) return;
    if (_canReusePrepared) return;
    await audioEngineReady;
    // Only with the voice library already there: opening a server doesn't start it (voice_library.dart).
    if (!VoiceLibrary.loaded) return;
    await Future.wait([
      if (inputId == null) _refreshWindowsMic().then((_) => null),
      _headphonesCheck ?? checkHeadphones(),
    ]);
    if (changed() || connected || connecting || _canReusePrepared) return;
    final room = _newRoom();
    _discardPrepared();
    _prepared = room;
    _preparedWith = processing;
    try {
      await room.prepareConnection(pass.url, pass.token);
    } catch (_) {}
  }

  // Each room's microphone clean-up in the browser (none elsewhere).
  final _filters = Expando<NoiseFilter>();
  NoiseFilter? get _filter => _room == null ? null : _filters[_room!];

  /// LiveKit gives the voice server 10 seconds to answer; slow or unsteady connections (some countries' networks,
  /// the relay on port 443) can need longer, so joining waits up to 25 (see where it's used for the retry).
  static Timeouts _timeouts({int debounceMs = 20}) => Timeouts(
    connection: const Duration(seconds: 25),
    debounce: Duration(milliseconds: debounceMs),
    publish: const Duration(seconds: 20),
    subscribe: const Duration(seconds: 20),
    peerConnection: const Duration(seconds: 25),
    iceRestart: const Duration(seconds: 20),
  );

  static final _connectOptions = ConnectOptions(
    // Not v2, whose data streams need the native library the app leaves out (packages/livekit_ffi).
    clientProtocolVersion: ClientProtocolVersion.v1,
    rtcConfiguration: const RTCConfiguration(isDscpEnabled: true),
    timeouts: _timeouts(),
  );

  // Windows test builds can start gathering network candidates as soon
  // as LiveKit creates the peers, while it negotiates media. Keep all
  // server-provided relays, network-change handling and timeout values.
  static final _windowsConnectOptions = _connectOptions.copyWith(
    rtcConfiguration: const RTCConfiguration(iceCandidatePoolSize: 1, isDscpEnabled: true),
  );

  // Compare one ICE/DTLS transport with LiveKit's separate send and receive
  // transports. The SDK falls back to two when /rtc/v1 isn't supported.
  bool get canTestSingleConnection => _testApp && Desktop.available;
  bool singleConnection = false;
  // Avoid repeating a failed /rtc/v1 probe on every rejoin to an older server.
  String? _dualOnlyServer;
  // The single transport needs the outgoing offer before either direction
  // can connect. Batch same-turn changes with a shorter negotiation delay.
  static final _singleConnectOptions = _windowsConnectOptions.copyWith(
    singlePeerConnection: true,
    timeouts: _timeouts(debounceMs: 5),
  );

  @visibleForTesting
  Room Function(RoomOptions options) makeRoom = roomWithStereoScreenSound;

  Room _newRoom() {
    final filter = newNoiseFilter(strength: processing.noiseStrength, chain: processing.chain);
    final roomOptions = RoomOptions(
      defaultAudioCaptureOptions: processing.captureOptions(deviceId: _micId, filter: filter),
      defaultAudioOutputOptions: AudioOutputOptions(deviceId: outputId),
      // Give conversation first claim on bandwidth while a screen or camera
      // is live. Keep Opus redundancy, quiet-time savings and the SDK's 48 kbps
      // ceiling. A shared screen's stereo audio has its own options.
      defaultAudioPublishOptions: const AudioPublishOptions(
        encoding: AudioEncoding(maxBitrate: 48000, bitratePriority: Priority.high, networkPriority: Priority.high),
        dtx: true,
        red: true,
      ),
      // Shared screens: each viewer gets them at the size they're shown, and nothing while they aren't on screen
      // (another page open, the app in the background), which keeps the voice service's data use down.
      adaptiveStream: true,
      dynacast: true,
      // The iPhone's shared screen (see setScreenShare), which LiveKit publishes itself: 1080p at 30 fps at most.
      defaultScreenShareCaptureOptions: ScreenShareCaptureOptions(
        useiOSBroadcastExtension: _iPhone,
        maxFrameRate: 30,
        params: _phoneScreen,
      ),
      defaultVideoPublishOptions: _iPhone
          ? _iPhonePublish
          : VideoPublishOptions(screenShareEncoding: _phoneScreen.encoding),
    );
    // A shared screen's sound goes out as stereo music (screen_sound_room.dart).
    final room = makeRoom(roomOptions);
    if (filter != null) _filters[room] = filter..onMicEnded = () => _micEnded(room);
    return room;
  }

  /// The iPhone sound fixes changed: a room got ready ahead may have the old ones.
  void iphoneFixesChanged() => _discardPrepared();

  // Windows can change its default microphone between warm-up and join.
  bool get _canReusePrepared =>
      _prepared != null &&
      identical(_preparedWith, processing) &&
      _prepared!.roomOptions.defaultAudioCaptureOptions.deviceId == _micId;

  void _discardPrepared() {
    final old = _prepared;
    _prepared = null;
    _preparedWith = null;
    if (old != null) unawaited(old.dispose());
  }

  /// True while the call is a DM's or group chat's (then [roomId] and [groupId] are the conversation's id).
  bool dmCall = false;

  /// Joins a server's voice room, or with [loadPass] and [dmCall] a DM's or group chat's call.
  /// Done once the server has taken this device out of a call a closed app left it in (AppState.clearLeftoverVoice,
  /// which the app no longer waits for while it opens). Joining waits for it, so it can't take you out of the new one.
  Future<void> startCleared = Future.value();

  Future<void> join(
    Api api, {
    required String groupId,
    required String roomId,
    required String roomName,
    required bool gameAudio,
    Future<VoicePass> Function()? loadPass,
    bool dmCall = false,
  }) async {
    if (this.roomId == roomId && (connected || connecting)) return;
    wantAudioEngine();
    final timing = VoiceJoin(onJoinTiming);
    timing.mark(VoiceLibrary.loaded ? 'started with library loaded' : 'started with library cold');
    // Switching rooms: the old call is let go of at once (leave takes you out of it before its first wait) and
    // closes while this one gets ready, instead of first. Phones still wait for it: closing a call can reset the
    // phone's audio session, which the steps below set up for the new one.
    final switching = _room != null;
    final leaving = leave(switching: true);
    // This join's number: hanging up or picking another room while it's still connecting takes over from it (see
    // _joins), and it then closes what it opened instead of putting you in two rooms.
    final attempt = ++_joins;
    final session = (api.baseUrl, api.token, api.device);
    final left = leaving.then<Object?>((_) {
      if (switching) timing.mark('previous call closed');
      return null;
    }, onError: (Object e) {
      debugPrint('Leaving the old room: $e');
      return null;
    });
    // A computer connects to the new room meanwhile (closing the old connection takes about half a second, or 5 when
    // the network is gone). Only the microphone waits, whoever asks for it: the old call may still be recording.
    if (!onPhone) {
      _micChange = _micChange.then((_) => left);
      _micWaiting = null; // a change the old call still had waiting is ahead of that wait
    }
    // Room passes can overlap phone disconnect and engine startup. DM calls
    // still wait for setup before requesting their pass.
    final overlap = !dmCall && loadPass == null;
    final takePass = timing.prepare(
      loadPass ?? () => _passes.take(api, roomId, canRetry: () => attempt == _joins),
      overlapStartup: overlap,
    );
    if (isPhone) {
      await leaving;
      if (attempt != _joins) return;
    }
    this.dmCall = dmCall;
    _gameAudioAsked = gameAudio;
    connecting = true;
    if (onPhone) DeviceHeat.call.start();
    if (isPhone) {
      _wasWarm = DeviceHeat.call.warm;
      DeviceHeat.call.addListener(_heatChanged);
    }
    error = null;
    _leftRoom = null;
    this.roomId = roomId;
    this.roomName = roomName;
    this.groupId = groupId;
    notifyListeners();
    Room? made;
    var opened = false; // connecting has started: the voice server may know of you in the room from here on
    try {
      prepareNoiseFilter();
      final cleared = startCleared.then((_) => timing.mark('previous session cleared'));
      if (overlap) cleared.ignore(); // A cancelled join may never reach the second wait.
      await Future.wait([
        VoiceLibrary.load().then((_) => timing.mark('voice library ready')),
        audioEngineReady.then((_) => timing.mark('audio engine ready')),
        if (!overlap) cleared,
      ]);
      if (attempt != _joins) return;
      // On Windows the sound chain is independent of the RTC offer.
      // Keep capture behind both the handshake and processing setup.
      final windows = Desktop.available;
      final permission = isPhone ? _phoneMicrophonePermission(request: micOn && !deafened) : null;
      final mode = applyAudioMode(gameAudio: gameAudio, current: () => attempt == _joins);
      final checkRoute = !windows || processing.echoCancellation != windowsEcho;
      final micReady = Future.wait([
        if (!windows || micLive) setAppMicCleanup(processing.noiseStrength, _noiseEngine),
        setMicChain(processing),
      ]).then((_) => timing.mark('microphone processing ready'));
      if (windows) micReady.ignore();
      final results = await Future.wait<Object?>([
        ?permission,
        mode.then((_) => null),
        if (!windows) micReady.then((_) => null),
        if (inputId == null) _refreshWindowsMic().then((_) => null),
        // A phone may have changed routes while closing its previous call.
        // Reuse a browser scan in progress. Requesting another would queue a
        // second scan, and either can stall while the tab is hidden.
        if (checkRoute)
          (kIsWeb
                ? (_headphonesCheck ?? checkHeadphones()).timeout(const Duration(seconds: 2), onTimeout: () {})
                : isPhone ? checkHeadphones() : _headphonesCheck ?? checkHeadphones())
            .then((_) => null),
        Desktop.dontDuckOtherSounds().then((_) {
          if (windows) timing.mark('Windows audio sessions ready');
          return null;
        }),
        if (onPhone) left,
        if (overlap) cleared.then((_) => null),
        takePass(),
      ]);
      // Left, or another room picked, while getting ready: this room is never connected to.
      if (attempt != _joins) return;
      if (session != (api.baseUrl, api.token, api.device)) return;
      var pass = results.last as VoicePass;
      serverMuted = pass.muted;
      final room = made = _canReusePrepared ? _prepared! : _newRoom();
      if (!identical(room, _prepared)) _discardPrepared();
      _prepared = null;
      _preparedWith = null;
      final pool = canTestSingleConnection;
      final single = pool && singleConnection && _dualOnlyServer != pass.url;
      final cleaned = single ? Completer<void>() : null;
      _events = room.createListener()
        ..on<RoomDisconnectedEvent>((event) {
          if (cleaned != null && !cleaned.isCompleted) cleaned.complete();
          if (_room == room) {
            Sounds.instance.left();
            error = event.reason == DisconnectReason.participantRemoved ? 'You were removed from voice.' : null;
            _cleanUp();
          }
        })
        ..watchVoiceRecovery(
          current: () => _room == room,
          changed: (recovering) {
            if (recovering) {
              // A full reconnect temporarily removes publications. Don't treat
              // this as a stopped screen or a failed hardware decoder.
              _stopWatchingChecks();
              _codecSwitch?.cancel();
              _codecSwitch = null;
              _lossTotals = null;
              _micPackets = null;
              _micStuckChecks = 0;
              _healthBytes.clear();
              _traffic.reset();
              _pressure.reset();
            }
            reconnecting = recovering;
            _syncPhoneLevels();
            _checkAlone();
            notifyListeners();
          },
          restore: () {
            // A full reconnect may have no ParticipantConnectedEvent.
            _forgetStoppedScreens();
            _checkStreams(room);
            _syncScreenSound();
            _applyListening();
            _tellListening(room);
            _checkWatchedPlays();
            _checkScreenCodec();
            _checkUnseen(room);
            final local = room.localParticipant;
            if (local != null) _announce(local, again: true);
            // Someone may have started watching while we heard nothing.
            if (sharingScreen) _screenViewers.somebody();
            unawaited(_applyScreenLimit());
            _limitCamera();
            // Anything you turned off meanwhile.
            unawaited(_freeEndedVideos(room));
            unawaited(_applyMic());
            unawaited(_useChosenOutput());
          },
        )
        // A shared screen arriving shows its Watch offer right away (it waited for the next unrelated redraw, up to
        // ~20 s when an H.265 share's H.264 copy for the browser came in a moment later than usual).
        ..on<TrackSubscribedEvent>((e) {
          if (attempt != _joins) return;
          syncTrackStats(e.track);
          if (e.track is RemoteVideoTrack) _checkUnseen(room);
          if (e.publication.source == TrackSource.microphone) timing.remoteMicrophone();
          final audio = e.publication;
          if (audio is RemoteTrackPublication<RemoteAudioTrack>) {
            // LiveKit can subscribe during connect(), before _applyListening
            // has a room to iterate. Silence an unwatched stream immediately.
            applyAudioPlayback(audio);
            // On the web LiveKit creates the audio element after this event.
            if (kIsWeb) {
              unawaited(Future<void>.delayed(Duration.zero, () {
                if (attempt == _joins && audio.track == e.track) applyAudioPlayback(audio);
              }));
            }
            if (_room == room) _volumeAgain(audio);
          }
          _checkWatchedPlays();
          if (_room == room && e.track is RemoteVideoTrack) _applyNewVideo(e.publication);
          notifyListeners();
        })
        ..on<TrackPublishedEvent>((e) {
          _checkStreams(room);
          _checkWatchedPlays();
          // Not there to hear or see yet: this only tells the voice server whether you want it.
          if (_room == room) {
            final publication = e.publication;
            if (publication is RemoteTrackPublication<RemoteAudioTrack>) {
              applyAudioPlayback(publication);
            } else {
              _applyNewVideo(publication);
            }
          }
          notifyListeners();
          unawaited(_applyScreenLimit());
        })
        // Someone else coming or going plays the same chimes as you joining or leaving.
        ..on<ParticipantConnectedEvent>((e) {
          if (_room == room && !_blocked.contains(e.participant.identity)) Sounds.instance.otherJoined();
          // Someone new: tell them whether you're muted or deafened.
          final local = room.localParticipant;
          if (_room == room && local != null) {
            _announce(local, newcomer: e.participant.identity);
            _comingIn.add(e.participant.identity);
          }
          if (_room == room) _checkAlone();
          notifyListeners();
        })
        ..on<ParticipantStateUpdatedEvent>((e) {
          if (_room != room || e.state != ParticipantState.active) return;
          final local = room.localParticipant;
          if (_comingIn.remove(e.participant.identity) && local != null) {
            _announce(local, newcomer: e.participant.identity);
          }
        })
        ..on<ParticipantDisconnectedEvent>((e) {
          if (_room != room) return;
          _comingIn.remove(e.participant.identity);
          _syncScreenSpeaker();
          _peerStates.remove(e.participant.identity);
          _energy.remove(e.participant.identity);
          _lastLoud.remove(e.participant.identity);
          _checkScreenCodec();
          _checkStreams(room);
          // A full reconnect lets go of everyone first; they didn't leave.
          if (_room == room && !reconnecting && !_blocked.contains(e.participant.identity)) Sounds.instance.otherLeft();
          if (_room == room) _checkAlone();
          notifyListeners();
          unawaited(_applyScreenLimit());
        })
        ..on<ParticipantConnectionQualityUpdatedEvent>((e) {
          if (e.participant is LocalParticipant) notifyListeners();
        })
        ..on<ActiveSpeakersChangedEvent>((_) {
          if (_room != room) return;
          _refreshSpeakers();
          // Echo protection also needs updates while the UI is hidden.
          _syncScreenSpeaker();
        })
        ..on<TrackMutedEvent>((e) {
          if (_room == room && e.participant == room.localParticipant && e.publication.track is LocalVideoTrack) {
            _syncScreenSound();
          }
          trackMuteChanged(e.participant, e.publication);
        })
        ..on<TrackStreamStateUpdatedEvent>((e) {
          if (e.streamState == StreamState.paused) {
            _heldBack.add(e.publication.sid);
          } else {
            _heldBack.remove(e.publication.sid);
            // The server started sending it: not wanted while it isn't on screen.
            keepUnseenOff(e.publication);
          }
        })
        // Screens shared, or no longer.
        ..on<TrackUnsubscribedEvent>((_) {
          _forgetStoppedScreens();
          notifyListeners();
        })
        ..on<TrackUnpublishedEvent>((e) {
          _heldBack.remove(e.publication.sid);
          _checkStreams(room);
          _forgetStoppedScreens();
          // Keep the viewer's choice during a quality switch, but silence
          // any sound left behind until a screen is published again.
          if (_room == room && e.publication.source == TrackSource.screenShareVideo) {
            for (final sound in e.participant.audioTrackPublications.where(_isScreenSound)) {
              applyAudioPlayback(sound);
            }
          }
          notifyListeners();
          unawaited(_applyScreenLimit());
        })
        // Someone muted, unmuted, deafened or undeafened (see _announce).
        ..on<DataReceivedEvent>(heard)
        ..on<LocalTrackPublishedEvent>((e) {
          syncTrackStats(e.publication.track);
          if (_room != room) return;
          if (e.publication.track?.source == TrackSource.microphone) {
            if (!identical(e.publication.track, _mic)) {
              // Closed while LiveKit was sending it again after a lost connection.
              unawaited(e.participant
                  .removePublishedTrack(e.publication.sid)
                  .catchError((Object e) => debugPrint('Microphone off: $e')));
            } else if (_micWaits || _micMisheard(e.publication)) {
              _micWaits = false;
              unawaited(_applyMic());
            }
          }
          if (e.publication.source == TrackSource.camera) {
            // Turned off while LiveKit was sending it again after a lost connection.
            if (!identical(e.publication.track, _camera)) {
              unawaited(e.participant
                  .removePublishedTrack(e.publication.sid)
                  .catchError((Object e) => debugPrint('Camera off: $e')));
            }
            _limitCamera();
          }
          final track = e.publication.track;
          if (track != null && _closedShares[track] == true) {
            // Stopped while LiveKit was sending it, or sending it again after a lost connection.
            unawaited(e.participant
                .removePublishedTrack(e.publication.sid)
                .catchError((Object e) => debugPrint('Screen off: $e')));
          } else if (e.publication.source == TrackSource.screenShareVideo) {
            if (!isAndroid) _ownStreamStopped = false;
            if (_iPhone && track is LocalVideoTrack) {
              _screen = track;
              _screenComing = false;
            }
          }
          _checkStreams(room);
          _syncScreenSound();
          notifyListeners();
          unawaited(_applyScreenLimit());
        })
        ..on<LocalTrackUnpublishedEvent>((e) {
          if (_room != room) return;
          // It couldn't be sent again after a lost connection. LiveKit gives it up without stopping it.
          if (e.publication.track case final track?) _takeOut(e.participant, track);
          if (_camera case final camera? when identical(e.publication.track, camera)) {
            _camera = null;
            unawaited(_closeCamera(camera));
          }
          if (_mic case final mic? when identical(e.publication.track, mic)) {
            _mic = null;
            unawaited(_closeTrack(mic));
          }
          if (_screen case final screen? when identical(e.publication.track, screen)) {
            unawaited(_closeScreen(null));
            if (isAndroid) unawaited(_stopScreenService());
          }
          if (_screenSound case final sound? when identical(e.publication.track, sound)) {
            _screenSound = null;
            unawaited(_closeTrack(sound));
          }
          if (e.publication.kind == TrackType.VIDEO && !reconnecting) unawaited(_freeEndedVideos(room));
          // The picture ended on its own (the browser's "Stop sharing"): its sound goes too.
          final local = room.localParticipant;
          // A fallback lookup by source can also return an unknown microphone.
          if (local != null && !local.videoTrackPublications.any((p) => p.source == TrackSource.screenShareVideo)) {
            for (final sound in local.audioTrackPublications.where(_isScreenSound)) {
              unawaited(local.removePublishedTrack(sound.sid).catchError((Object _) {}));
            }
          }
          // Stopped from iOS itself (the red recording pill or Control Center): the iPhone never switches a stream
          // off and back on, so it ended.
          if (_iPhone &&
              _screen == null &&
              local != null &&
              local.getTrackPublicationBySource(TrackSource.screenShareVideo) == null) {
            _endOwnStreamNow();
          }
          _checkStreams(room);
          _syncScreenSound();
          notifyListeners();
          unawaited(_applyScreenLimit());
        })
        ..on<TrackUnmutedEvent>((e) {
          syncTrackStats(e.publication.track);
          if (_room == room && e.participant == room.localParticipant && e.publication.track is LocalVideoTrack) {
            _syncScreenSound();
          }
          trackMuteChanged(e.participant, e.publication);
        })
        // Muted or unmuted by a moderator while in the room, or since the pass you're joining with: that comes before the
        // room is ours.
        ..on<ParticipantPermissionsUpdatedEvent>((e) {
          if (attempt != _joins && _room != room || e.participant is! LocalParticipant) return;
          serverMuted = !e.permissions.canPublish;
          if (_room != room) return;
          _syncScreenSound();
          notifyListeners();
          unawaited(_applyMic());
          // LiveKit has taken the camera off for the others; stop filming too (see setCamera).
          if (serverMuted) unawaited(_stopCamera(e.participant as LocalParticipant).then((_) => notifyListeners()));
        });
      _screenAsked = _screenViewers.follow(room, (sid) {
        return _room == room && room.localParticipant?.trackPublications[sid]?.source == TrackSource.screenShareVideo;
      });
      // The microphone opens once in (by _applyMic, below), protected by MicStartup.
      unawaited(_readPlays());
      opened = true;
      final options = single ? _singleConnectOptions : (pool ? _windowsConnectOptions : _connectOptions);
      final stopObserving = timing.observeHandshake(room);
      if (single) timing.mark('requesting one peer connection');
      if (pool && singleConnection && !single) timing.mark('server previously required dual connections');
      if (pool) timing.mark('early ICE gathering enabled');
      timing.mark('connecting to voice server');
      try {
        var retry = false;
        await connectWithPass(
          pass,
          current: () => attempt == _joins && session == (api.baseUrl, api.token, api.device),
          single: single,
          renew: loadPass ?? () => api.voicePass(roomId),
          // A failed media setup already owns transports. LiveKit releases
          // them asynchronously before emitting RoomDisconnectedEvent.
          mediaReleased: cleaned == null
              ? null
              : () => cleaned.future.then((_) => true).timeout(const Duration(seconds: 2), onTimeout: () => false),
          connect: (valid) async {
            pass = valid;
            serverMuted = valid.muted;
            if (retry) {
              timing.mark('retrying with standard connection settings');
              return room.connect(valid.url, valid.token, connectOptions: _connectOptions);
            }
            retry = true;
            final connection = room.connect(valid.url, valid.token, connectOptions: options);
            // Windows can refresh device labels while the signalling socket opens.
            if (!checkRoute && _headphonesCheck == null) unawaited(checkHeadphones());
            await connection;
            // A successful dual connection here means the SDK handled a 404.
            // ignore: invalid_use_of_internal_member
            if (single && !room.engine.signalClient.useV1SignalPath) _dualOnlyServer = valid.url;
          },
        );
      } finally {
        stopObserving?.call();
      }
      if (attempt != _joins || session != (api.baseUrl, api.token, api.device)) {
        // Left or switched rooms while this one was connecting.
        await _closeDropped(room, roomId, dmCall: dmCall);
        return;
      }
      timing.mark('room connected');
      if (windows) {
        await micReady;
        if (attempt != _joins) {
          await _closeDropped(room, roomId, dmCall: dmCall);
          return;
        }
        // Closed by the server meanwhile, which goes unheard until the room is ours (below).
        if (room.connectionState == ConnectionState.disconnected) {
          throw ConnectException('Closed while joining', reason: ConnectionErrorReason.InternalError);
        }
      }
      _room = room;
      if (isIOS) BroadcastManager().addListener(_broadcastChanged);
      _syncScreenSound();
      _micPermission = !isPhone || results.first == true;
      final denied = !_micPermission && micOn && !deafened && !serverMuted;
      if (!_micPermission) micOn = false;
      since = DateTime.now();
      _checkAlone();
      _openingSound(MicCue.join);
      _live = _liveNow(room); // streams already on make no sound
      // You're in: show it now, and finish the rest without making you wait.
      connecting = false;
      notifyListeners();
      // Send the initial mute state with membership on supporting servers.
      // LiveKit peers still get the full data message, including codecs.
      final initial = pass.joinState && !dmCall ? (micOff: !micOn || serverMuted, deafened: deafened) : null;
      final participant = room.localParticipant;
      if (participant != null && initial != null && onJoined != null) _initialState[participant] = initial;
      onJoined?.call(roomId, initial);
      if (denied) onMicError?.call('You joined muted. Allow microphone access in your phone’s settings to talk.');
      if (kIsWeb) {
        silenceVideoPlayers();
        // A remote audio element waiting for its first packet mustn't hold up our microphone.
        if (!playCallSound()) unawaited(room.startAudio());
      }
      // Left (or switched rooms) while notifying listeners.
      if (_room != room) return;
      _sight.addListener(_videoSeen);
      _applyListening();
      unawaited(_useChosenOutput());
      // The silentPush fix: iPhone notifications come without a sound while you're in voice (renewed every minute).
      if (iphoneFix('silentPush')) {
        Future<void> quiet() => api.quietPushes(120).catchError((Object e) => debugPrint('Quiet pushes: $e'));
        unawaited(quiet());
        _quietTimer?.cancel();
        _quietTimer = Timer.periodic(const Duration(minutes: 1), (_) => unawaited(quiet()));
        _quietApi = api;
      }
      // The appleVoice fix: Apple's voice processing is set up as the mic starts, so its ducking is set again now.
      if (iphoneGameAudio.value && iphoneFix('appleVoice')) {
        unawaited(Future<void>.delayed(const Duration(seconds: 1), appleDuckingAgain));
      }
      // The packet loss and microphone watchdog runs independently of the rings.
      _levelTimer?.cancel();
      _ownLevelTimer?.cancel();
      _ownLevelLive = false;
      _lossTimer?.cancel();
      _startSpeakerUpdates();
      _lossTimer = Timer.periodic(
        _lossEvery,
        (_) => unawaited(_measureLoss().catchError((Object e) => debugPrint('Voice loss: $e'))),
      );
      // The others hear now whether you're muted, not when the microphone's turn comes.
      if (participant != null) _announce(participant);
      await left;
      if (_room != room || attempt != _joins) return;
      timing.mark('applying microphone settings');
      await _applyMic();
      if (_room != room || attempt != _joins) return;
      timing.mark('microphone setup finished');
      if (isAndroid) {
        await _androidSession.start(name: roomName, gameAudio: gameAudioAtStart, microphone: _micPermission);
      }
      if (_room != room || attempt != _joins) return;
      // Phones: the speaker, earpiece or headset and microphone picked in the app (phone_audio.dart).
      unawaited(PhoneAudio.instance.joined());
      // Check for missed changes to the active output only during a call.
      if ((Desktop.available || (isAndroid && gameAudioAtStart) || (isIOS && gameAudio)) && _room == room) {
        _headphonesPoll?.cancel();
        _headphonesPoll = Timer.periodic(const Duration(seconds: 5), (_) => unawaited(checkHeadphones()));
      }
    } catch (e) {
      if (attempt == _joins && this.roomId == roomId) {
        timing.mark('join failed');
        error = joinProblem(e);
        _room = null;
        _cleanUp();
      }
      // A room that never got connected isn't anyone's: it's closed here.
      if (made != null && !identical(made, _room)) {
        if (opened) {
          await _closeDropped(made, roomId, dmCall: dmCall);
        } else {
          try {
            await made.disconnect();
          } catch (_) {}
          unawaited(made.dispose());
        }
      }
    } finally {
      // Left, or another room was picked, while this one was connecting: the newer join is in charge of these now.
      if (attempt == _joins) {
        connecting = false;
        if (_room == null) _stopCallHeat();
        notifyListeners();
      }
    }
  }

  // Counts joins and hang-ups. A join still connecting when the number moves on has been overtaken: you hung up or
  // picked another room (even the same one again, which the room's id alone couldn't tell).
  int _joins = 0;

  /// Closes a room whose join didn't end with you in it, and says so ([onJoinDropped]) unless you're in, or joining,
  /// that same room again by now.
  Future<void> _closeDropped(Room room, String roomId, {required bool dmCall}) async {
    try {
      await room.disconnect().timeout(const Duration(seconds: 5));
    } catch (e) {
      debugPrint('Closing a room that was never joined: $e');
    }
    unawaited(room.dispose().catchError((Object _) => false));
    if (this.roomId != roomId) onJoinDropped?.call(roomId, dmCall: dmCall);
  }

  bool _fullSpeed = false;

  /// Windows: the app isn't slowed down behind a full-screen game while you're in a call (see [Desktop.fullSpeed]),
  /// and the talk key is heard only then.
  void _syncFullSpeed() {
    final on = connected || connecting;
    if (on == _fullSpeed) return;
    _fullSpeed = on;
    unawaited(Desktop.fullSpeed(on));
    if (!on) {
      // Letting go of the key isn't heard any more.
      _releaseTimer?.cancel();
      _releaseTimer = null;
      _talkHeld = false;
    }
    if (pushToTalk && talkKey != null) unawaited(_hearTalkKey(held: on));
  }

  /// Hangs up. Your name goes from the room at once; the connection closes just after.
  Future<void> leave({bool switching = false}) async {
    _joins++; // a join still connecting is overtaken
    final room = _room;
    // An idle join has no tracks, timers or platform services to tear down.
    if (switching && room == null && !connecting && roomId == null) return;
    final previous = roomId;
    final wasCall = dmCall;
    final record = onJoinTiming;
    final clock = record == null ? null : (Stopwatch()..start());
    _room = null;
    if (roomId != null) {
      _leftRoom = roomId;
      _leftAt = DateTime.now();
    }
    connecting = false;
    _cleanUp(switching: switching);
    if (room != null) {
      Sounds.instance.left();
      // Disconnecting unpublishes and stops your tracks too; the camera goes first, so its light goes off at once.
      final local = room.localParticipant;
      if (local != null) await _stopCamera(local);
      try {
        await room.disconnect().timeout(const Duration(seconds: 5));
      } catch (_) {}
      // LiveKit delivers the final disconnect event asynchronously. Let
      // its own listeners finish before disposing their ChangeNotifier.
      unawaited(Future<void>.delayed(Duration.zero, () async {
        await room.dispose();
      }).catchError((Object e) => debugPrint('Disposing voice room: $e')));
    }
    // A cancelled connection has its own cleanup in _closeDropped. It
    // may never have reached the server. Never evict a same-room rejoin.
    if (room != null && previous != null) {
      record?.call('Voice leave +${clock!.elapsedMilliseconds} ms: room disconnected');
      if (roomId != previous) onLeft?.call(previous, switching: switching, dmCall: wasCall);
    }
  }

  void _cleanUp({bool switching = false}) {
    if (_camera case final camera?) {
      _camera = null;
      unawaited(_closeCamera(camera));
    }
    if (_mic case final mic?) {
      _mic = null;
      unawaited(_closeTrack(mic));
    }
    _micWaits = _micHushed = false;
    // An iPhone goes on recording a screen that LiveKit was still sending for the first time. Not whenever it says it's
    // recording: it can miss the end of one, and this would then stop a stream to Twitch.
    if (_screenComing) unawaited(BroadcastManager().requestStop());
    unawaited(_closeScreen(null));
    _sight.removeListener(_videoSeen);
    _phoneLevels?.dispose();
    _phoneLevels = null;
    windowActive.removeListener(_refreshSpeakers);
    _stopCallHeat();
    _stopAloneTimer();
    forgetTrackVolumes();
    _headphonesPoll?.cancel();
    _headphonesPoll = null;
    _windowsOutput = null;
    _encoderCheck?.cancel();
    _encoderCheck = null;
    PhoneAudio.instance.left();
    if (isIOS) BroadcastManager().removeListener(_broadcastChanged);
    _headsetTimer?.cancel();
    _headsetTimer = null;
    iphoneGameAudio.value = false;
    _quietTimer?.cancel();
    _quietTimer = null;
    unawaited(_quietApi?.quietPushes(0).catchError((Object e) => debugPrint('Quiet pushes: $e')));
    _quietApi = null;
    _levelTimer?.cancel();
    _levelTimer = null;
    _ownLevelTimer?.cancel();
    _ownLevelTimer = null;
    _ownLevelLive = false;
    _lossTimer?.cancel();
    _lossTimer = null;
    _lossTotals = null;
    _lossLevel = null;
    _mediaPing = null;
    _micStartup.leave();
    _restartOnUnmute = false;
    releaseMicCleanup(standby: switching);
    _talking = {};
    _micStopped = false;
    serverMuted = false;
    _watching.clear();
    _comingIn.clear();
    _preferredScreen = null;
    _watchSoon?.cancel();
    _watchSoon = null;
    _stopWatchingChecks();
    _volumeRetry?.cancel();
    _volumeRetry = null;
    _newSoundsRetry?.cancel();
    _newSoundsRetry = null;
    _newSounds.clear();
    _codecSwitch?.cancel();
    _codecSwitch = null;
    _liveCodec = null;
    watchingOwnScreen = false;
    _live = null;
    _ownStreamStopped = false;
    _liveCheck?.cancel();
    _liveCheck = null;
    sharingFrom = null;
    _forgetLiveQuality();
    _forgetScreenLimit();
    _peerStates.clear();
    _heldBack.clear();
    _stopUnseenChecks();
    _lastLoud.clear();
    _energy.clear();
    _events?.dispose();
    _events = null;
    _screenAsked?.dispose();
    _screenAsked = null;
    _room?.dispose();
    _room = null;
    roomId = null;
    roomName = null;
    groupId = null;
    since = null;
    dmCall = false;
    reconnecting = false;
    if (isAndroid) unawaited(_androidSession.stop());
    if (isAndroid) unawaited(_stopScreenService());
    _watchSharedWindow(null);
    if (isPhone) unawaited(_phoneScreenSound.sync(null));
    unawaited(setVoiceGoesOut(false));
    notifyListeners();
  }

  /// Mutes or unmutes. While deafened it undeafens and unmutes (like Discord).
  Future<void> toggleMic() {
    final before = (micOn: micOn, deafened: deafened);
    if (deafened) {
      micOn = true;
      deafened = false;
    } else {
      micOn = !micOn;
    }
    return _toggled(before);
  }

  /// Deafened: you hear no one, and you're muted too. Undeafening leaves your microphone as it was before: muted if
  /// you had muted it, on otherwise. This is how Discord does it, so one shortcut for both apps keeps them in step
  /// (undeafening used to always unmute here, and from then on each press muted one app and unmuted the other).
  Future<void> toggleDeafen() {
    final before = (micOn: micOn, deafened: deafened);
    deafened = !deafened;
    return _toggled(before);
  }

  // Spamming the mute or deafen shortcut crashed the app: each press restarted the microphone, switched everyone's
  // sound off or on, played a chime and told the room and the server, and those piled up in the audio engine. Now the
  // buttons change at once, but that work runs at most once every [_toggleGap], for where the presses ended up: the
  // first press straight away, the rest of a burst once (and nothing, not even a chime, if it ends where it began).
  static const _toggleGap = Duration(milliseconds: 250);
  Timer? _toggleTimer;
  DateTime? _toggleApplied;
  ({bool micOn, bool deafened})? _toggleFrom;
  Completer<void>? _toggleDone;

  Future<void> _toggled(({bool micOn, bool deafened}) before) {
    _toggleFrom ??= before;
    // The restart throttle below mustn't delay a mute.
    if (!sending) _hushMic();
    notifyListeners();
    final done = _toggleDone ??= Completer<void>();
    if (_toggleTimer == null) {
      final since = _toggleApplied == null ? null : DateTime.now().difference(_toggleApplied!);
      _toggleTimer = Timer(since == null || since >= _toggleGap ? Duration.zero : _toggleGap - since, _applyToggles);
    }
    return done.future;
  }

  Future<void> _applyToggles() async {
    _toggleTimer = null;
    _toggleApplied = DateTime.now();
    final from = _toggleFrom;
    final done = _toggleDone;
    _toggleFrom = null;
    _toggleDone = null;
    try {
      if (from != null && from.deafened != deafened) {
        if (deafened) {
          Sounds.instance.deafened();
        } else {
          _openingSound(MicCue.undeafen);
        }
        _applyListening();
      } else if (from != null && from.micOn != micOn) {
        if (micOn) {
          _openingSound(MicCue.unmute);
        } else {
          Sounds.instance.muted();
        }
      }
      await _applyMic();
    } finally {
      done?.complete();
    }
  }

  /// Loudness since the last check, from WebRTC's running total of audio energy: sqrt(energy / seconds).
  bool _loud(String id, num? energy, num? seconds) {
    if (energy == null || seconds == null) return false;
    final before = _energy[id];
    _energy[id] = (energy, seconds);
    if (before == null) return false;
    final dt = seconds - before.$2;
    if (dt <= 0) return false;
    return sqrt((energy - before.$1) / dt) >= _loudEnough;
  }

  void callViewOpened() {
    _callViews++;
    _syncPhoneLevels();
  }

  void callViewClosed() {
    _callViews--;
    _syncPhoneLevels();
  }

  void _syncPhoneLevels() {
    _phoneLevels?.update(
      shown: _callViews > 0 && !reconnecting,
      serverSpeaking: _room?.activeSpeakers.isNotEmpty ?? true,
    );
  }

  void _refreshSpeakers() {
    _syncPhoneLevels();
    if (!onPhone || windowActive.value) speakers.ping();
  }

  /// Every stats report of the call's connections (one read each; with a single connection, one read).
  /// [outgoing] / [incoming] false leave that connection out (who's talking skips a read nobody needs).
  static Future<List<rtc.StatsReport>> _allStats(Room room, {bool outgoing = true, bool incoming = true}) async {
    // LiveKit keeps its connections to itself (the package's version is pinned, so a change shows up on upgrading).
    // ignore: invalid_use_of_internal_member
    final out = outgoing ? room.engine.publisher?.pc : null;
    // ignore: invalid_use_of_internal_member
    final inbound = incoming ? (room.engine.subscriber ?? room.engine.publisher)?.pc : null;
    final pcs = {?out, ?inbound};
    final reports = <rtc.StatsReport>[];
    for (final pc in pcs) {
      try {
        reports.addAll(await pc.getStats());
      } catch (e) {
        debugPrint('Voice stats: $e');
      }
    }
    return reports;
  }

  /// The call's stats reports, for the performance report (performance.dart); none outside a call.
  Future<List<rtc.StatsReport>> callStats() async {
    final room = _room;
    return room == null ? const [] : _allStats(room);
  }

  static rtc.StatsReport? _report(List<rtc.StatsReport> reports, String type, String? trackId) {
    for (final r in reports) {
      if (r.type == type && trackId != null && r.values['kind'] == 'audio' && r.values['trackIdentifier'] == trackId) return r;
    }
    return null;
  }

  Future<void> _measureLevels() async {
    final room = _room;
    if (room == null || reconnecting || _measuring) return;
    final revision = _levelRevision;
    bool stale() => _room != room || reconnecting || revision != _levelRevision;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    final hidden = lifecycle == AppLifecycleState.hidden || lifecycle == AppLifecycleState.paused;
    if (hidden) {
      // Nobody sees the rings (on a computer: the window is minimized): the first read once they're shown again only
      // sets where the totals start.
      _energy.clear();
      _lastLoud.clear();
      if (_talking.isNotEmpty) {
        _talking = {};
        speakers.ping();
      }
      return;
    }
    // A stats report includes the video tracks. Skip alternate reads to
    // avoid competing with screen capture or decoding.
    _levelTick++;
    if (_levelTick.isOdd && (_watching.isNotEmpty || (isPhone && sharingScreen))) return;
    _measuring = true;
    try {
      final now = DateTime.now();
      final local = room.localParticipant;
      final mine = _localMic(local);
      // One stats read per connection (yours out, everyone else's in), not one per person: each read builds the whole
      // report anyway, and in the Windows app every read also waits on the window's own thread, so reading it for each
      // person several times a second made the app (and with it the PC) lag in calls.
      // Only the connections that matter now: yours out while your mic is on, everyone else's while someone has one.
      final mineOn = local != null && mine != null && sending;
      // Windows: your own loudness comes straight from the sound instead (_readOwnLevel).
      final ownNative = mineOn && _ownLevelLive;
      final mineStats = mineOn && !ownNative;
      final othersOn = room.remoteParticipants.values.any((p) => _remoteMic(p) != null);
      if (!mineStats && !othersOn) {
        _energy.clear();
        // Keep only the Windows ring driven directly by the native mic.
        final keep = ownNative ? local.identity : null;
        _lastLoud.removeWhere((key, _) => key != keep);
        if (_talking.any((id) => id != keep)) {
          _talking = {if (keep != null && _talking.contains(keep)) keep};
          speakers.ping();
        }
        return;
      }
      // Your mic off: the next read once it's on again only sets where your totals start.
      if (!mineStats && local != null) _energy.remove(local.identity);
      final reports = await _allStats(room, outgoing: mineStats, incoming: othersOn);
      if (stale()) return;
      if (mineStats) {
        final id = mine.mediaStreamTrack.id;
        final source = _report(reports, 'media-source', id);
        if (source != null) {
          final energy = source.values['totalAudioEnergy'] as num?;
          final level = source.values['audioLevel'] as num?;
          final loud = energy != null
              ? _loud(local.identity, energy, source.values['totalSamplesDuration'] as num?)
              : (level ?? 0) >= _loudEnough * 2;
          if (loud) _lastLoud[local.identity] = now;
        } else if (!onPhone) {
          final stats = (await mine.getSenderStats())?.audioSourceStats;
          if (stale()) return;
          final loud = stats?.totalAudioEnergy != null
              ? _loud(local.identity, stats!.totalAudioEnergy, stats.totalSamplesDuration)
              : (stats?.audioLevel ?? 0) >= _loudEnough * 2;
          if (loud) _lastLoud[local.identity] = now;
        }
      }
      // Index once for group calls. Keep the first match, just like _report.
      final byTrack = room.remoteParticipants.length > 1 ? <String, rtc.StatsReport>{} : null;
      if (byTrack != null) {
        for (final report in reports) {
          if (report.type != 'inbound-rtp' || report.values['kind'] != 'audio') continue;
          final id = report.values['trackIdentifier'];
          if (id is String) byTrack[id] ??= report;
        }
      }
      for (final person in room.remoteParticipants.values) {
        final track = _remoteMic(person);
        if (track == null) continue;
        final id = track.mediaStreamTrack.id;
        final inbound = byTrack == null ? _report(reports, 'inbound-rtp', id) : byTrack[id];
        num? energy, seconds;
        if (inbound != null) {
          energy = inbound.values['totalAudioEnergy'] as num?;
          seconds = inbound.values['totalSamplesDuration'] as num?;
        } else if (!onPhone) {
          // Not found in the shared read (a platform that names tracks differently): this person's own read.
          final stats = await track.getReceiverStats();
          if (stale()) return;
          if (!room.remoteParticipants.containsValue(person)) continue;
          energy = stats?.totalAudioEnergy;
          seconds = stats?.totalSamplesDuration;
        }
        if (_loud(person.identity, energy, seconds)) _lastLoud[person.identity] = now;
      }
      final talking = {
        for (final entry in _lastLoud.entries)
          if (now.difference(entry.value) < _hold) entry.key,
      };
      if (_room == room && !setEquals(talking, _talking)) {
        _talking = talking;
        speakers.ping();
      }
    } catch (e) {
      debugPrint('Voice levels: $e');
    } finally {
      _measuring = false;
    }
  }

  /// Temporary phone limits never overwrite the selected noise engine.
  int get _noiseEngine => isPhone ? DeviceHeat.micEngine(processing.noiseEngine) : processing.noiseEngine;

  void _startSpeakerUpdates() {
    if (onPhone) {
      // Refresh once on return for any changes while in the background.
      windowActive.addListener(_refreshSpeakers);
      _phoneLevels = PhoneSpeakerLevels(DeviceHeat.call, windowActive, () => unawaited(_measureLevels()), () {
        _levelRevision++;
        _energy.clear();
        _lastLoud.clear();
        if (_talking.isNotEmpty) {
          _talking = {};
          // A route can cover the call during a widget build.
          scheduleMicrotask(_refreshSpeakers);
        }
      });
      _syncPhoneLevels();
      return;
    }
    _levelTimer = Timer.periodic(const Duration(milliseconds: 250), (_) => unawaited(_measureLevels()));
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows) {
      _ownLevelTimer?.cancel();
      _ownLevelTimer = Timer.periodic(const Duration(milliseconds: 50), (_) => unawaited(_readOwnLevel()));
    }
  }

  /// Windows: whether you're talking, from the sound you send (see [_ownLevelTimer]).
  Future<void> _readOwnLevel() async {
    final room = _room;
    final local = room?.localParticipant;
    if (room == null || local == null || _readingOwn) return;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle == AppLifecycleState.hidden || lifecycle == AppLifecycleState.paused) return;
    _readingOwn = true;
    try {
      final ago = sending ? await micLoudAgo() : null;
      if (_room != room) return;
      _ownLevelLive = ago != null;
      if (ago == null) return;
      final id = local.identity;
      final on = ago >= 0 && ago < _hold.inMilliseconds;
      if (on) _lastLoud[id] = DateTime.now().subtract(Duration(milliseconds: ago));
      if (on != _talking.contains(id)) {
        _talking = on ? {..._talking, id} : ({..._talking}..remove(id));
        speakers.ping();
      }
    } finally {
      _readingOwn = false;
    }
  }

  bool _wasWarm = false;

  void _stopCallHeat() {
    if (!onPhone) return;
    if (isPhone) DeviceHeat.call.removeListener(_heatChanged);
    DeviceHeat.call.stop();
  }

  /// Change only the filter, never reopen the mic or disturb its startup
  /// guard. Rising from warm to hot needs no second engine change.
  void _heatChanged() {
    final warm = DeviceHeat.call.warm;
    if (warm != _wasWarm) {
      _wasWarm = warm;
      if (processing.noiseStrength > 0 && processing.noiseEngine != 1) {
        unawaited(setAppMicCleanup(processing.noiseStrength, _noiseEngine));
      }
    }
    final room = _room;
    if (room == null) return;
    if (sharingScreen) unawaited(_applyScreenLimit());
    _limitCamera();
    _applyScreenPlayback();
    notifyListeners();
  }

  /// Changes the microphone clean-up; applied straight away if you're in voice.
  Future<void> setProcessing(MicProcessing next) async {
    final before = processing;
    processing = next;
    notifyListeners();
    if (before.noiseStrength != next.noiseStrength || before.noiseEngine != next.noiseEngine) {
      if ((connected || connecting) && (micLive || !Desktop.available)) {
        unawaited(setAppMicCleanup(next.noiseStrength, _noiseEngine));
      } else if (isAndroid && next.noiseStrength > 0) {
        // Joining sends it. Its model is fetched now already, so the next call doesn't start without it.
        unawaited(fetchNoiseModel(_noiseEngine));
      }
    }
    // The sound chain changes live (in the apps; the browser's is part of its filter, below).
    unawaited(setMicChain(next));
    // The browser's clean-up and sound chain change live; only the other settings need the microphone reopened.
    final filter = _filter;
    if (filter != null) {
      filter.set(strength: next.noiseStrength, chain: next.chain);
      if (before.echoCancellation == next.echoCancellation) return;
    }
    if (_localMic(_room?.localParticipant) == null) return;
    // In the apps, only the voice engine's own clean-up needs it.
    if (before.noiseSuppression == next.noiseSuppression && before.echoCancellation == next.echoCancellation) return;
    await _applyEngineProcessing();
  }

  bool _hadBluetoothMic = false;

  /// Keep the voice engine in step with the iPhone's Bluetooth microphone route.
  void _bluetoothMicChanged() {
    if (iphoneBluetoothMic == _hadBluetoothMic) return;
    _hadBluetoothMic = iphoneBluetoothMic;
    unawaited(_applyEngineProcessing());
  }

  /// Serialize device, settings and mute changes. Read the latest requested
  /// options when this change reaches the front of the queue.
  Future<void> _applyEngineProcessing() {
    final room = _room;
    if (room == null) return Future.value();
    return _micChange = _micChange.then((_) async {
      if (_room != room || serverMuted) return;
      final local = room.localParticipant;
      final track = _localMic(local);
      if (local == null || track == null) return;
      bool current() => _room == room && !serverMuted && track == _localMic(room.localParticipant);
      try {
        final deferred = await _micStartup.reconfigure(
          track,
          options: () => _captureOptions(room),
          current: current,
          live: () => sending || _screenSoundOn,
          republish: () async {
            final mic = local.getTrackPublicationBySource(TrackSource.microphone);
            if (mic == null || mic.track != track) return;
            await local.removePublishedTrack(mic.sid);
            if (_room == room && !serverMuted) await _publishMic(room, local);
          },
        );
        if (deferred && current()) _restartOnUnmute = true;
        if (current()) syncTrackStats(track);
      } catch (e) {
        debugPrint('Mic settings: $e');
      } finally {
        if (_room != room) await track.stop();
      }
    }).catchError((Object error) => debugPrint('Mic change: $error'));
  }

  // Older servers can omit the source. Our desktop and web shares also
  // have an explicit audio name. Never infer a share from audio alone.
  static bool _isScreenSound(TrackPublication publication) =>
      publication.source == TrackSource.screenShareAudio ||
      (publication.source == TrackSource.unknown && publication.name == _screenSoundOptions.name);

  /// Someone's microphone (not their shared screen's sound).
  static RemoteAudioTrack? _remoteMic(RemoteParticipant person) =>
      person.audioTrackPublications.where((p) => !_isScreenSound(p) && !p.muted && p.enabled).firstOrNull?.track;

  Timer? _volumeRetry;

  /// Your microphone (not your shared screen's sound).
  static LocalAudioTrack? _localMic(LocalParticipant? local) =>
      local?.audioTrackPublications.where((p) => !_isScreenSound(p)).firstOrNull?.track;

  /// Turns each person's audio on or off: off for everyone while deafened, and always off for people you blocked or
  /// muted for yourself.
  /// A shared screen's sound only plays while you watch that screen (the voice service sends none otherwise).
  void _applyListening() {
    final room = _room;
    if (room == null) return;
    for (final person in room.remoteParticipants.values) {
      for (final publication in person.audioTrackPublications) {
        applyAudioPlayback(publication);
      }
    }
    _applyScreenPlayback();
    // A new person's sound starts playing a moment after they're subscribed to; set their volume then too.
    // A burst of subscriptions needs one delayed pass over the room.
    _volumeRetry?.cancel();
    _volumeRetry = Timer(const Duration(milliseconds: 600), _applyVolumes);
  }

  /// Tells the voice server once more what you want to hear and see of the others. What you change just as the
  /// connection is lost never gets there, and after a short loss LiveKit doesn't say it again: undeafened at that moment,
  /// you'd hear nobody. It does nothing with what it already knew.
  void _tellListening(Room room) {
    for (final person in room.remoteParticipants.values) {
      for (final publication in person.trackPublications.values) {
        // Not a picture that has yet to arrive: LiveKit takes it for one on screen until then, and asks for it itself.
        if (publication.kind == TrackType.VIDEO && !publication.subscribed) continue;
        // ignore: invalid_use_of_internal_member
        publication.sendUpdateTrackSettings();
      }
    }
  }

  /// Sounds that arrived a moment ago, waiting for their volume to be set once more ([_volumeAgain]).
  final _newSounds = <RemoteTrackPublication<RemoteAudioTrack>>{};
  Timer? _newSoundsRetry;

  /// Sets a new sound's volume again in a moment, as [_applyListening] does for everyone's. Only the new ones: coming
  /// into a crowded room brings a sound for every person, and going through the whole room for each took over a
  /// thousand calls to the voice engine.
  void _volumeAgain(RemoteTrackPublication<RemoteAudioTrack> publication) {
    _newSounds.add(publication);
    _newSoundsRetry?.cancel();
    _newSoundsRetry = Timer(const Duration(milliseconds: 600), () {
      final sounds = _newSounds.toList();
      _newSounds.clear();
      for (final sound in sounds) {
        // Not one that's gone again by now.
        if (identical(sound.participant.trackPublications[sound.sid], sound)) applyAudioPlayback(sound, volumeOnly: true);
      }
    });
  }

  /// Someone's camera or shared screen arrived. A stream's sound only plays with its picture there, so it's looked at
  /// again when that comes last.
  void _applyNewVideo(RemoteTrackPublication publication) {
    _applyScreenPlayback();
    if (publication.source != TrackSource.screenShareVideo) return;
    for (final sound in publication.participant.audioTrackPublications.where(_isScreenSound)) {
      applyAudioPlayback(sound);
      _volumeAgain(sound);
    }
  }

  final _unseenChecks = <Timer>[];

  /// Usually the server says when it starts sending a picture (see TrackStreamStateUpdatedEvent), which is when an
  /// unseen one is refused again. These look once more, in case that message came before the picture was set up.
  void _checkUnseen(Room room) {
    _stopUnseenChecks();
    for (final wait in const [Duration(seconds: 1), Duration(seconds: 4)]) {
      _unseenChecks.add(Timer(wait, () {
        if (_room != room || reconnecting) return;
        for (final person in room.remoteParticipants.values) {
          person.videoTrackPublications.forEach(keepUnseenOff);
        }
      }));
    }
  }

  void _stopUnseenChecks() {
    for (final t in _unseenChecks) {
      t.cancel();
    }
    _unseenChecks.clear();
  }

  /// With the app out of sight for a while (a locked phone, a minimised window) nobody's camera is sent to this device:
  /// no frames are made then, so LiveKit goes by the views of the last one and keeps asking for them all. The website's
  /// tab on a computer has no other look after the stream it watches, so that stops here too; its sound goes on.
  void _videoSeen() {
    // Not on a quick look at another app. [windowShown] too: an iPhone doesn't always say that it's back, and then the
    // first touch counts.
    final away = MemoryTrim.hidden.value && !windowShown.value;
    final siteAway = MemoryTrim.siteAway.value && !windowShown.value && !onPhone && !videoPoppedOut();
    for (final person in _room?.remoteParticipants.values ?? const <RemoteParticipant>[]) {
      for (final publication in person.videoTrackPublications) {
        final track = publication.track;
        if (track == null) continue;
        viewsSeen(track, !siteAway && !(away && publication.source == TrackSource.camera));
      }
    }
  }

  late final _sight = Listenable.merge([MemoryTrim.hidden, MemoryTrim.siteAway, windowShown]);

  void _applyScreenPlayback() {
    final room = _room;
    if (room == null || reconnecting) return;
    final heat = isPhone ? DeviceHeat.call.value : 0;
    for (final person in room.remoteParticipants.values) {
      final id = person.identity;
      final view = streamViewOf(id);
      for (final publication in person.videoTrackPublications) {
        if (isPhone && publication.source == TrackSource.camera) {
          final quality = phoneCameraQuality(heat);
          if (publication.videoQuality != quality) unawaited(publication.setVideoQuality(quality));
        }
        if (publication.source != TrackSource.screenShareVideo) continue;
        if (onPhone) {
          phoneScreens.apply(
            publication,
            watching: isWatching(id) && !_blocked.contains(id),
            preference: view.fixed ? view.quality : null,
            heat: heat,
          );
        } else {
          unawaited(publication.setVideoQuality(view.quality));
        }
      }
    }
  }

  /// People you muted for yourself only (they still talk to everyone else), by user id. Kept on this device by
  /// [onMutedForMeChanged]. Separate from [volumes], so unmuting brings back the volume you had.
  Set<String> mutedForMe = {};
  void Function(Set<String> ids)? onMutedForMeChanged;

  bool isMutedForMe(String userId) => mutedForMe.contains(userId);

  void setMutedForMe(String userId, bool muted) {
    if (muted ? !mutedForMe.add(userId) : !mutedForMe.remove(userId)) return;
    _applyListening();
    notifyListeners();
    onMutedForMeChanged?.call(mutedForMe);
  }

  /// Whether someone is in the call you're in (not you).
  bool inCallWithMe(String userId) =>
      connected && (_room?.remoteParticipants.values.any((p) => p.identity == userId) ?? false);

  /// How loud each person plays for you, by user id (1 as they come). Kept on this device by [onVolumesChanged].
  Map<String, double> volumes = {};
  void Function(Map<String, double> volumes)? onVolumesChanged;

  double volumeOf(String userId) => (volumes[userId] ?? 1).clamp(0.0, maxPersonVolume);

  void setVolume(String userId, double volume) {
    if ((volume - 1).abs() < .01) {
      volumes.remove(userId);
    } else {
      volumes[userId] = volume;
    }
    _applyVolumes();
    notifyListeners();
    onVolumesChanged?.call(volumes);
  }

  /// How loud each person's shared screen (stream) plays for you, by user id, apart from their voice (1 as it comes).
  /// Kept on this device by [onStreamVolumesChanged].
  Map<String, double> streamVolumes = {};
  void Function(Map<String, double> volumes)? onStreamVolumesChanged;

  double streamVolumeOf(String userId) => (streamVolumes[userId] ?? 1).clamp(0.0, maxStreamVolume);

  void setStreamVolume(String userId, double volume) {
    if ((volume - 1).abs() < .01) {
      streamVolumes.remove(userId);
    } else {
      streamVolumes[userId] = volume;
    }
    // Turning a muted stream up unmutes it.
    if (volume > 0) _mutedStreams.remove(userId);
    _applyListening();
    notifyListeners();
    onStreamVolumesChanged?.call(streamVolumes);
  }

  /// Whose streams you muted (their voice still plays). Only while the app is open.
  final _mutedStreams = <String>{};

  bool streamMuted(String userId) => _mutedStreams.contains(userId) || streamVolumeOf(userId) == 0;

  void setStreamMuted(String userId, bool muted) {
    if (muted) {
      _mutedStreams.add(userId);
    } else {
      _mutedStreams.remove(userId);
      if (streamVolumeOf(userId) == 0) {
        setStreamVolume(userId, 1);
        return;
      }
    }
    _applyListening();
    notifyListeners();
  }

  /// The quality you watch each person's stream in (by user id), lower to use less of the processor. Only while the
  /// app is open; missing means [StreamView.auto].
  final _streamViews = <String, StreamView>{};

  StreamView streamViewOf(String userId) => _streamViews[userId] ?? StreamView.auto;

  /// The size someone's shared screen is sent at (its full copy), as the streamer's app tells the voice service; null
  /// before that's known.
  VideoDimensions? streamSize(String userId) {
    final person = _room?.remoteParticipants.values.where((p) => p.identity == userId).firstOrNull;
    final size = person?.videoTrackPublications.where((p) => p.source == TrackSource.screenShareVideo).firstOrNull?.dimensions;
    return size == null || size.width <= 0 || size.height <= 0 ? null : size;
  }

  /// Why someone's stream has only its full copy for you, so "Watch in" 720p and 360p can't lower it; null when it
  /// has smaller copies (or that isn't known yet). H.265 goes out as one copy (viewers who can't play it get H.264,
  /// which has them), and so does a phone's screen.
  Future<String?> streamOneCopy(String userId) async {
    final person = _room?.remoteParticipants.values.where((p) => p.identity == userId).firstOrNull;
    final pub = person?.videoTrackPublications.where((p) => p.source == TrackSource.screenShareVideo).firstOrNull;
    if (pub == null) return null;
    if (pub.simulcasted) return null;
    final track = pub.track;
    if (track != null) {
      final arrival = await streamArrival(track);
      final h265 = arrival?.codec == 'H265' && (arrival?.plays?.any((c) => c.toUpperCase() == 'H265') ?? false);
      if (h265) return 'Shared in H.265, which comes as one copy: 720p and 360p look the same as Full';
    }
    return 'Shared as one copy only: 720p and 360p look the same as Full';
  }

  void setStreamView(String userId, StreamView view) {
    if (view == StreamView.auto) {
      if (_streamViews.remove(userId) == null) return;
    } else {
      if (_streamViews[userId] == view) return;
      _streamViews[userId] = view;
    }
    _applyScreenPlayback();
    notifyListeners();
  }

  /// How loud everyone in voice plays, on top of each person's own volume (the apps only). On phones the call shares
  /// the media volume with the game, whose mixed sound is much louder than speech, so voices start turned up there.
  double voiceVolume = defaultVoiceVolume;
  static double get defaultVoiceVolume => isPhone ? 1.6 : 1;
  static const maxVoiceVolume = 3.0;
  void Function(double volume)? onVoiceVolumeChanged;

  void setVoiceVolume(double volume) {
    voiceVolume = volume.clamp(0.0, maxVoiceVolume);
    _applyVolumes();
    notifyListeners();
    onVoiceVolumeChanged?.call(voiceVolume);
  }

  /// Use the same rule for the server and local playback. The server
  /// takes time to stop packets, including on join and reconnect.
  @visibleForTesting
  void applyAudioPlayback(RemoteTrackPublication<RemoteAudioTrack> publication, {bool volumeOnly = false}) {
    final person = publication.participant;
    final id = person.identity;
    final stream = _isScreenSound(publication);
    final hearPerson = !deafened && !_blocked.contains(id) && !mutedForMe.contains(id);
    // Use the publication here. Putting the video in the background can
    // pause its frames while the viewer still wants to hear its sound.
    final listen = hearPerson &&
        (!stream ||
            (isWatching(id) &&
                !streamMuted(id) &&
                person.videoTrackPublications.any((p) => p.source == TrackSource.screenShareVideo)));
    final track = publication.track;
    if (!volumeOnly) {
      // On iPhone disabling the media track left it silent even after
      // pressing Watch. Keep it enabled there and use zero volume.
      if (stream) track?.mediaStreamTrack.enabled = _iPhone || listen;
      if (listen) {
        publication.enable();
      } else {
        publication.disable();
      }
    }
    if (track == null) return;
    final all = kIsWeb ? 1.0 : voiceVolume;
    // Game audio is already at full level. Boosting it with voice volume
    // clips the loud parts, so only its own slider can turn it up.
    final level = stream ? streamVolumeOf(id) * min(all, 1.0) : volumeOf(id) * all;
    unawaited(setTrackVolume(track, listen ? level : 0).catchError((Object e) => debugPrint('Volume: $e')));
  }

  void _applyVolumes() {
    for (final person in _room?.remoteParticipants.values ?? const <RemoteParticipant>[]) {
      for (final publication in person.audioTrackPublications) {
        applyAudioPlayback(publication, volumeOnly: true);
      }
    }
  }

  /// Joining muted only needs permission when the user decides to unmute.
  static Future<bool> _phoneMicrophonePermission({required bool request}) async {
    try {
      final status = await (request ? Permission.microphone.request() : Permission.microphone.status);
      return status.isGranted;
    } catch (e) {
      debugPrint('Microphone permission: $e');
      return false;
    }
  }

  late final _androidSession = AndroidVoiceSession(onEnd: () => leave());

  void resumeBackgroundVoice() {
    if (isAndroid && connected) unawaited(_androidSession.resume());
  }

  /// Whether Android is treating the room as a phone call (with game audio off).
  bool get phoneCall => isAndroid && _androidSession.phoneCall;
}


/// Both signal-only resumes and full reconnects end with RoomReconnectedEvent.
/// Ignore an old room even when a listener switches calls during the notification.
extension VoiceRecovery on EventsListener<RoomEvent> {
  void watchVoiceRecovery({
    required bool Function() current,
    required void Function(bool) changed,
    required VoidCallback restore,
  }) {
    on<ReconnectingEvent>((_) {
      if (current()) changed(true);
    });
    on<RoomReconnectedEvent>((_) {
      if (!current()) return;
      changed(false);
      if (current()) restore();
    });
  }
}
