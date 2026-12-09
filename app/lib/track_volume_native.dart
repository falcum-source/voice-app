import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:livekit_client/livekit_client.dart';

/// The most a person can be turned up to (2 is twice as loud).
const maxPersonVolume = 2.0;

/// Plays [track] at [volume] (1 as it comes).
Future<void> setTrackVolume(RemoteAudioTrack track, double volume) => rtc.Helper.setVolume(volume, track.mediaStreamTrack);

/// The website's video players play no sound of their own (see track_volume_web.dart); nothing to do in the apps.
void silenceVideoPlayers() {}
