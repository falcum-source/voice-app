import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:livekit_client/livekit_client.dart';

/// The most a person can be turned up to: a browser can only play them quieter than they come.
const maxPersonVolume = 1.0;

/// Plays [track] at [volume] (1 as it comes), through the audio element LiveKit plays it with.
Future<void> setTrackVolume(RemoteAudioTrack track, double volume) async {
  final document = globalContext['document'] as JSObject;
  final element = document.callMethod<JSObject?>('getElementById'.toJS, 'livekit_audio_${track.getCid()}'.toJS);
  element?['volume'] = volume.clamp(0.0, 1.0).toJS;
}
