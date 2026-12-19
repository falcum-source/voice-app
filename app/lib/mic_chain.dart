// The apps' microphone sound chain (boost, equaliser, automatic volume, compressor, limiter): native/mic_chain.h in the
// Windows and iPhone apps, MicChain.java in the Android app. The website's copy runs in its noise filter instead
// (web/noise/voice-worklet.js, set through noise_filter_web.dart).
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:livekit_client/livekit_client.dart'
    show AudioCaptureOptions, LocalAudioTrack, LocalParticipant, LocalVideoTrack, TrackSource;
// LiveKit doesn't export iOS broadcast state from its public library.
// ignore: implementation_imports
import 'package:livekit_client/src/managers/broadcast_manager.dart' show BroadcastManager;

import 'audio_mode.dart' show appMicrophone, isIOS;
import 'mic_level_stub.dart' if (dart.library.ffi) 'mic_level_io.dart';
import 'voice.dart' show MicProcessing;

const _mic = MethodChannel('destinova/mic');

// The Windows processor is retained for the app's lifetime. Its attachment
// is refreshed separately by setAppMicCleanup and MicStartup.settle on each join.
MicProcessing? _appliedChain;
int _chainRevision = 0;

/// Sends [processing]'s sound chain settings to the app's voice engine; they apply straight away, also mid-call.
Future<void> setMicChain(MicProcessing processing) async {
  if (!appMicrophone) return;
  try {
    final windows = defaultTargetPlatform == TargetPlatform.windows;
    if (windows && identical(processing, _appliedChain)) return;
    final revision = ++_chainRevision;
    if (windows) _appliedChain = null;
    final attached = await _mic.invokeMethod<bool>('chain', processing.chain);
    if (windows && attached == true && revision == _chainRevision) _appliedChain = processing;
  } catch (error) {
    debugPrint('Mic sound chain: $error');
  }
}

/// Let the echo canceller and noise suppression learn from a live mic while
/// the native gate checks for speech. Only speakers need to wait for playback.
class MicStartup {
  static const settling = Duration(seconds: 2);
  Timer? _chime;
  Timer? _fallback;
  LocalAudioTrack? _warming;

  /// Push-to-talk can be pressed before an unprotected capture has warmed
  /// up. Count the time spent on standby too. Never queue a press for later.
  bool warming(Object? track) => track != null && identical(track, _warming);

  void waitForCleanup(LocalAudioTrack track, VoidCallback ready) {
    cancelWait();
    _warming = track;
    _fallback = Timer(settling, () {
      cancelWait();
      ready();
    });
  }

  void cancelWait() {
    _fallback?.cancel();
    _fallback = null;
    _warming = null;
  }

  bool get waitingForSound => _chime != null;
  int _revision = 0;
  bool _attached = false;
  bool get attached => _attached;

  void opening(Future<bool> playback, {required bool headphones}) {
    _stopCue();
    if (!appMicrophone || headphones) return;
    // A missing completion mustn't hold back later microphone switches.
    // The audio thread independently caps the wait, even if Dart is suspended.
    final guard = _chime = Timer(settling, _stopCue);
    unawaited(
      playback.then((played) async {
        if (!played || _chime != guard) return;
        _stopCue();
        try {
          await _mic.invokeMethod<void>('chimeDone');
        } catch (error) {
          debugPrint('Mic chime: $error');
        }
      }),
    );
  }

  /// If the native guard isn't available, the caller silences the track.
  Future<bool> settle() async {
    if (!appMicrophone) return false;
    final revision = ++_revision;
    var ready = false;
    try {
      ready = await _mic.invokeMethod<bool>('settle', _chime != null) ?? false;
    } catch (error) {
      debugPrint('Mic settle: $error');
    }
    if (revision != _revision) return false;
    _attached = ready;
    return ready;
  }

  /// Arm before capture, then check the processor that actually started.
  /// Some drivers only expose it once the microphone is recording.
  Future<bool> startCapture(Future<void> Function() start, {required bool Function() current}) async {
    if (!current()) return false;
    await settle();
    if (!current()) return false;
    await start();
    return current() && await settle() && current();
  }

  /// A stopped mic may acquire a different processor on restart. LiveKit’s normal
  /// unmute restarts and enables in one step. Keep the publication muted
  /// until we've checked the recording device, as we do on first join.
  Future<bool> prepareUnmute(
    LocalAudioTrack track, {
    required AudioCaptureOptions Function() options,
    required bool Function() current,
    required Listenable changes,
  }) async {
    if (!current() || !track.muted) return false;
    var ready = false;
    try {
      await track.restartTrack(options());
      await track.disable();
      if (!current()) return false;
      if (await settle()) {
        if (current()) await updateLive(track, options());
      } else if (current()) {
        // Only a missing processor needs the full guard. A mute or hangup
        // cancels the wait and stops capture immediately.
        final cancelled = Completer<void>();
        void check() {
          if (!current() && !cancelled.isCompleted) cancelled.complete();
        }

        changes.addListener(check);
        try {
          await cancelled.future.timeout(settling, onTimeout: () {});
          if (cancelled.isCompleted) return false;
        } finally {
          changes.removeListener(check);
        }
      }
      ready = current() && track.isActive && track.muted;
      return ready;
    } finally {
      if (!ready && track.isActive && track.muted) await track.stop();
    }
  }

  /// Update just the engine flags. A driver that attaches during capture
  /// can retire WebRTC's fallback suppression without reopening the mic.
  static Future<bool> updateLive(LocalAudioTrack track, AudioCaptureOptions options) async {
    if (mapEquals(track.currentOptions.toMap(), options.toMap())) return true;
    if (kIsWeb || !track.isActive) return false;
    try {
      // ignore: experimental_member_use
      await track.setAudioProcessingOptions(options);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Older drivers can reject a live change to echo control or suppression.
  /// Arm the same guard as on join before replacing any active native capture.
  /// If the driver has no guard, publish a disabled track with fallback
  /// processing. Return true to defer a change until the next unmute.
  Future<bool> reconfigure(
    LocalAudioTrack track, {
    required AudioCaptureOptions Function() options,
    required bool Function() current,
    required bool Function() live,
    required Future<void> Function() republish,
  }) async {
    if (!current() || await updateLive(track, options()) || !current()) return false;
    if (track.muted || !track.isActive || !appMicrophone) return restart(track, options());
    if (!live()) return true;
    final armed = await settle();
    if (!current()) return false;
    if (!live() || track.muted) return true;
    cancelWait();
    if (armed) {
      if (await restart(track, options())) return true;
      if (!current() || await settle() || !current()) return false;
    }
    // restartTrack replaces the sender with an enabled microphone. A
    // processor can disappear with the old capture device.
    await track.disable();
    if (current()) await republish();
    return false;
  }

  /// LiveKit's restartTrack always opens and replaces the sender's input.
  /// While muted, save the choice for unmute instead. Return true when that
  /// next unmute must reopen the device, including between push-to-talk presses.
  static Future<bool> restart(LocalAudioTrack track, AudioCaptureOptions options) async {
    if (track.muted) {
      track.currentOptions = options;
      return true;
    }
    if (!track.isActive) return false;
    await track.restartTrack(options);
    if (track.muted) await track.disable();
    return false;
  }

  void leave() {
    _revision++;
    _attached = false;
    cancelWait();
    _stopCue();
  }

  void _stopCue() {
    _chime?.cancel();
    _chime = null;
  }
}

/// Windows: how long ago (ms) the sound you send was last loud enough to count as talking, -1 if not yet; read
/// straight from the sound (native mic_chain_windows.cpp), so your own green ring needn't wait for WebRTC's stats.
/// Null elsewhere, or when the app's sound chain isn't getting the microphone's sound (then the stats are used).
Future<int?> micLoudAgo() async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.windows) return null;
  try {
    // -2 means no fresh audio. A missing symbol alone needs the legacy channel.
    final direct = readMicLevel?.call();
    if (direct != null) return direct == -2 ? null : direct;
    final map = await _mic.invokeMapMethod<String, Object?>('loudness');
    final heard = (map?['heardAgo'] as num?)?.toInt();
    final loud = (map?['loudAgo'] as num?)?.toInt();
    if (heard == null || loud == null || heard < 0 || heard > 300) return null;
    return loud;
  } catch (error) {
    return null;
  }
}

/// The phone's mixer belongs to the audio engine, which outlives a call.
/// Only an active screen video can own it. LiveKit's lookup by source also
/// matches unknown video tracks, including cameras on older servers.
class PhoneScreenSound {
  PhoneScreenSound(this.changed);

  final VoidCallback changed;
  LocalVideoTrack? _screen;
  int _revision = 0;
  bool _active = false;
  bool get active => _active;

  static LocalVideoTrack? _playing(LocalParticipant? local) {
    if (local == null) return null;
    // Control Center can stop ReplayKit before the video is unpublished.
    if (isIOS && !BroadcastManager().isBroadcasting) return null;
    for (final publication in local.videoTrackPublications) {
      final track = publication.track;
      if (track == null || !track.isActive || publication.muted) continue;
      final source = publication.source == TrackSource.unknown ? track.source : publication.source;
      if (source == TrackSource.screenShareVideo) return track;
    }
    return null;
  }

  /// Pass null on Stop, hangup or when Share sound is switched off.
  Future<void> sync(LocalParticipant? local) async {
    final next = _playing(local);
    if (identical(next, _screen)) return;
    final revision = ++_revision;
    final previous = _screen;
    _screen = next;
    if (previous != null) {
      // Flutter delivers calls on this channel in order. Send Stop even
      // when Start hasn't replied, without waiting for mic negotiation.
      final stopping = _mix(false);
      if (_active) {
        _active = false;
        changed();
      }
      await stopping;
      if (revision != _revision) return;
    }
    if (next == null) return;
    if (previous != null && !identical(next, _playing(local))) {
      _screen = null;
      return;
    }
    final started = await _mix(true);
    if (revision != _revision) return;
    if (!started || !identical(next, _playing(local))) {
      _screen = null;
      await _mix(false);
      return;
    }
    _active = true;
    changed();
  }

  static Future<bool> _mix(bool on) async {
    try {
      return await _mic.invokeMethod<bool>('screenSound', on) ?? false;
    } catch (error) {
      debugPrint('Screen sound: $error');
      return false;
    }
  }
}

/// Protect the screen mix if WebRTC stops delivering the playback reference.
Future<void> setScreenSpeaker(bool active) async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return;
  try {
    await _mic.invokeMethod<void>('screenSpeaker', active);
  } catch (error) {
    debugPrint('Screen speaker: $error');
  }
}

/// iPhone, for the performance report: how taking the call's own voices out of your shared screen's sound went since
/// the last call (native/screen_echo.h). Null while the screen's sound isn't shared, and elsewhere.
Future<String?> iphoneScreenEchoStatus() async {
  if (!isIOS) return null;
  try {
    return await _mic.invokeMethod<String>('screenEcho');
  } catch (error) {
    return null;
  }
}

/// Silence the native microphone immediately, even during a device change.
/// On phones this happens before the broadcast writer and screen mixer.
Future<void> setVoiceGoesOut(bool on) async {
  if (!appMicrophone) return;
  try {
    await _mic.invokeMethod<void>('voice', on);
  } catch (error) {
    debugPrint('Voice: $error');
  }
}
