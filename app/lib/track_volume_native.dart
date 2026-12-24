import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:livekit_client/livekit_client.dart';

/// The most a person can be turned up to (5 is five times as loud).
const maxPersonVolume = 5.0;

/// The most a shared screen's sound can be turned up to.
const maxStreamVolume = 2.0;

/// Plays [track] at [volume] (1 as it comes). The voice engine takes 0 to 10: a person at 500% with everyone's volume
/// turned up as well stops there.
Future<void> setTrackVolume(RemoteAudioTrack track, double volume) =>
    rtc.Helper.setVolume(volume.clamp(0.0, 10.0), track.mediaStreamTrack);

/// The call ended. Only the website keeps anything for the volumes (see track_volume_web.dart).
void forgetTrackVolumes() {}

/// Only a browser has a small window of its own for a page's video (see track_volume_web.dart).
bool videoPoppedOut() => false;

/// The website's video players play no sound of their own (see track_volume_web.dart); nothing to do in the apps.
void silenceVideoPlayers() {}

/// Only a browser has to be asked to play a call's sound (see track_volume_web.dart).
bool playCallSound() => false;
