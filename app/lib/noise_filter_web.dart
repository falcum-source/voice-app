import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:dart_webrtc/dart_webrtc.dart' show MediaStreamTrack, MediaStreamTrackWeb;
import 'package:flutter/foundation.dart';
import 'package:livekit_client/livekit_client.dart';

/// A new clean-up for the microphone, starting [on] or off; null if the page couldn't load it.
NoiseFilter? newNoiseFilter({required bool on}) => _noise == null ? null : _WebNoiseFilter(on);

abstract class NoiseFilter implements TrackProcessor<AudioProcessorOptions> {
  /// Turns it on or off straight away, while the microphone keeps going.
  void setOn(bool on);
}

JSObject? get _noise => globalContext['destinovaNoise'] as JSObject?;

class _WebNoiseFilter implements NoiseFilter {
  _WebNoiseFilter(this._on);
  bool _on;
  MediaStreamTrackWeb? _sent;

  @override
  String get name => 'noise-filter';

  @override
  MediaStreamTrack? get processedTrack => _sent;

  @override
  Future<void> init(AudioProcessorOptions options) async {
    final mic = options.track;
    if (mic is! MediaStreamTrackWeb) return;
    try {
      final sent = await _noise!.callMethod<JSPromise<JSObject>>('start'.toJS, mic.jsTrack, _on.toJS).toDart;
      // An extension type over the browser's track: the same object, seen as the type the voice engine wants.
      _sent = MediaStreamTrackWeb(sent as dynamic);
    } catch (e) {
      // Without it the microphone is sent as it is (with the browser's own clean-up off, so a bit noisier).
      debugPrint('Noise filter: $e');
      _sent = null;
    }
  }

  @override
  Future<void> restart(AudioProcessorOptions options) async {
    await destroy();
    await init(options);
  }

  @override
  Future<void> destroy() async {
    final sent = _sent;
    _sent = null;
    if (sent != null) _noise?.callMethod('stop'.toJS, sent.jsTrack);
  }

  @override
  void setOn(bool on) {
    _on = on;
    final sent = _sent;
    if (sent != null) _noise?.callMethod('setOn'.toJS, sent.jsTrack, on.toJS);
  }

  @override
  Future<void> onPublish(Room room) async {}

  @override
  Future<void> onUnpublish() async {}
}
