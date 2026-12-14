import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:dart_webrtc/dart_webrtc.dart' show MediaStreamTrack, MediaStreamTrackWeb;
import 'package:flutter/foundation.dart';
import 'package:livekit_client/livekit_client.dart';

/// A new clean-up for the microphone, at [strength] (0 off, 1 light, 2 normal, 3 strong), followed by the sound [chain]
/// (MicProcessing.chain); null if the page couldn't load it.
NoiseFilter? newNoiseFilter({required int strength, required Map<String, Object> chain}) =>
    _noise == null ? null : _WebNoiseFilter(strength, chain);

abstract class NoiseFilter implements TrackProcessor<AudioProcessorOptions> {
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

  @override
  String get name => 'noise-filter';

  @override
  MediaStreamTrack? get processedTrack => _sent;

  @override
  Future<void> init(AudioProcessorOptions options) async {
    _stop();
    final generation = _generation;
    final version = _settingsVersion;
    final mic = options.track;
    if (mic is! MediaStreamTrackWeb) return;
    try {
      final sent = await _noise!.callMethod<JSPromise<JSObject>>('start'.toJS, mic.jsTrack, _settings).toDart;
      // Loading the worklets may outlast a device switch or leaving the call.
      if (generation != _generation) {
        _noise?.callMethod('stop'.toJS, sent);
        return;
      }
      // An extension type over the browser's track: the same object, seen as the type the voice engine wants.
      _sent = MediaStreamTrackWeb(sent as dynamic);
      if (version != _settingsVersion) _noise?.callMethod('set'.toJS, sent, _settings);
    } catch (e) {
      // Without it the microphone is sent as it is (with the browser's own clean-up off, so a bit noisier).
      debugPrint('Noise filter: $e');
      if (generation == _generation) _stop();
    }
  }

  @override
  Future<void> restart(AudioProcessorOptions options) => init(options);

  @override
  Future<void> destroy() async => _stop();

  void _stop() {
    _generation++;
    final sent = _sent;
    _sent = null;
    if (sent != null) _noise?.callMethod('stop'.toJS, sent.jsTrack);
  }

  @override
  void set({required int strength, required Map<String, Object> chain}) {
    _settingsVersion++;
    _strength = strength;
    _chain = chain;
    final sent = _sent;
    if (sent != null) _noise?.callMethod('set'.toJS, sent.jsTrack, _settings);
  }

  @override
  Future<void> onPublish(Room room) async {}

  @override
  Future<void> onUnpublish() async {}
}
