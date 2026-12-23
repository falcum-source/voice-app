import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:dart_webrtc/dart_webrtc.dart' show MediaStreamTrack, MediaStreamTrackWeb, navigator;
import 'package:flutter/foundation.dart';
import 'package:livekit_client/livekit_client.dart';

/// Fetches the noise model while the call connects. No media capture or audio context yet.
void prepareNoiseFilter() {
  final noise = _noise;
  if (noise != null && noise.has('prepare')) noise.callMethod('prepare'.toJS);
}

/// A new clean-up for the microphone, at [strength] (0 off, 1 light, 2 normal, 3 strong), followed by the sound [chain]
/// (MicProcessing.chain); null if the page couldn't load it.
NoiseFilter? newNoiseFilter({required int strength, required Map<String, Object> chain}) =>
    _noise == null ? null : _WebNoiseFilter(strength, chain);

abstract class NoiseFilter implements TrackProcessor<AudioProcessorOptions> {
  /// Don't let the join sound open the gate, even if the microphone is restarted.
  void joining(Future<bool> chime);

  /// True only for a running filter with its own startup protection.
  bool get guardsStart;

  /// The browser closed the microphone being cleaned up (unplugged, or its permission taken back).
  abstract void Function()? onMicEnded;

  /// Changes the strength and the sound chain straight away, while the microphone keeps going.
  void set({required int strength, required Map<String, Object> chain});
}

JSObject? get _noise => globalContext['destinovaNoise'] as JSObject?;

class _WebNoiseFilter implements NoiseFilter {
  _WebNoiseFilter(this._strength, this._chain);
  int _strength;
  Map<String, Object> _chain;
  JSObject get _settings => {'strength': _strength, 'chain': _chain}.jsify()! as JSObject;
  MediaStreamTrackWeb? _sent;
  int _generation = 0;
  int _settingsVersion = 0;
  bool _browser = false;
  Future<bool>? _chime;

  @override
  void Function()? onMicEnded;

  @override
  void joining(Future<bool> chime) => _chime = chime;

  @override
  bool get guardsStart => _sent != null && !_browser && _strength > 0 && (_noise?.has('chimeDone') ?? false);

  @override
  String get name => 'noise-filter';

  @override
  MediaStreamTrack? get processedTrack => _sent;

  @override
  Future<void> init(AudioProcessorOptions options) => _start(options, joining: true);

  Future<void> _start(AudioProcessorOptions options, {required bool joining}) async {
    final generation = ++_generation;
    final version = _settingsVersion;
    await _stop();
    if (_generation != generation) return;
    final mic = options.track;
    if (mic is! MediaStreamTrackWeb) return;
    // LiveKit only listens to the first microphone it opens, not to one reopened after a mute or a device change, and
    // the clean-up goes on without a microphone, sending silence.
    mic.onEnded = () {
      if (_generation == generation) onMicEnded?.call();
    };
    try {
      final noise = _noise!;
      final chime = _chime;
      final settings = _settings..['joining'] = (joining || chime != null).toJS;
      final sent = await noise.callMethod<JSPromise<JSObject>>('start'.toJS, mic.jsTrack, settings).toDart;
      // Loading the worklets may outlast a device switch or leaving the call.
      if (generation != _generation) {
        noise.callMethod('stop'.toJS, sent);
        return;
      }
      // An extension type over the browser's track: the same object, seen as the type the voice engine wants.
      // Own it before applying pending changes so a failed update also tears down the graph.
      _sent = MediaStreamTrackWeb(sent as dynamic);
      if (version != _settingsVersion) noise.callMethod('set'.toJS, sent, _settings);
      if (chime != null && noise.has('chimeDone')) {
        unawaited(
          chime.then((done) {
            if (done && _sent?.jsTrack == sent) noise.callMethod('chimeDone'.toJS, sent);
            if (_chime == chime) _chime = null;
          }),
        );
      }
    } catch (e) {
      debugPrint('Noise filter: $e');
      if (generation != _generation) return;
      await _stop();
      if (generation != _generation) return;
      if (_strength == 0) return;
      // Capture started with browser suppression off because we expected RNNoise.
      // Chromium accepts applyConstraints but keeps the old audio processing
      // until the device is closed. Check the actual setting before reopening.
      final constraints = {...mic.getConstraints(), 'noiseSuppression': true};
      try {
        await mic.applyConstraints(constraints);
      } catch (_) {}
      if (generation != _generation || _strength == 0) return;
      if (mic.getSettings()['noiseSuppression'] == false) {
        await mic.stop();
        if (generation != _generation) return;
        final stream = await navigator.mediaDevices.getUserMedia({'audio': constraints, 'video': false});
        if (generation != _generation) {
          for (final track in stream.getTracks()) {
            await track.stop();
          }
          return;
        }
        _sent = stream.getAudioTracks().first as MediaStreamTrackWeb;
        _browser = true;
      }
    }
  }

  @override
  Future<void> restart(AudioProcessorOptions options) => _start(options, joining: false);

  @override
  Future<void> destroy() {
    _generation++;
    return _stop();
  }

  Future<void> _stop() async {
    final sent = _sent;
    _sent = null;
    if (sent == null) return;
    if (_browser) {
      _browser = false;
      await sent.stop();
    } else {
      _noise?.callMethod('stop'.toJS, sent.jsTrack);
    }
  }

  @override
  void set({required int strength, required Map<String, Object> chain}) {
    _settingsVersion++;
    _strength = strength;
    _chain = chain;
    final sent = _sent;
    if (sent != null && !_browser) _noise?.callMethod('set'.toJS, sent.jsTrack, _settings);
  }

  @override
  Future<void> onPublish(Room room) async {}

  @override
  Future<void> onUnpublish() async {}
}
