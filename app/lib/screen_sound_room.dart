// LiveKit internals, used only to mark a shared screen's sound as stereo (see below).
// ignore_for_file: implementation_imports, invalid_use_of_internal_member

import 'package:livekit_client/livekit_client.dart';
import 'package:livekit_client/src/core/engine.dart' show Engine;
import 'package:livekit_client/src/core/signal_client.dart' show SignalClient;
import 'package:livekit_client/src/proto/livekit_models.pb.dart' as lk_models;
import 'package:livekit_client/src/proto/livekit_rtc.pb.dart' as lk_rtc;
import 'package:livekit_client/src/support/websocket.dart' show LiveKitWebSocket;

/// A room as `Room(roomOptions: options)` makes it, except that a shared screen's sound is published as stereo.
///
/// LiveKit's Dart SDK never asks for stereo, so the voice server answered with plain Opus: WebRTC then encodes one
/// channel in its speech mode at about 32 kbps (the 128 kbps music preset is only a ceiling), and quiet game or video
/// sound came out muffled and grainy. Marked stereo, the server answers `stereo=1;maxaveragebitrate=510000`, and
/// WebRTC sends two channels in its music mode at up to the preset's 128 kbps. The microphone is unchanged.
Room roomWithStereoScreenSound(RoomOptions options) => Room(
  roomOptions: options,
  engine: Engine(
    connectOptions: const ConnectOptions(),
    roomOptions: options,
    signalClient: _StereoScreenSoundSignal(),
  ),
);

class _StereoScreenSoundSignal extends SignalClient {
  _StereoScreenSoundSignal() : super(LiveKitWebSocket.connect);

  @override
  void sendAddTrack(lk_rtc.AddTrackRequest req) {
    if (req.source == lk_models.TrackSource.SCREEN_SHARE_AUDIO) {
      // Older voice servers read the flag, newer ones the feature.
      // ignore: deprecated_member_use
      req.stereo = true;
      if (!req.audioFeatures.contains(lk_models.AudioTrackFeature.TF_STEREO)) {
        req.audioFeatures.add(lk_models.AudioTrackFeature.TF_STEREO);
      }
    }
    super.sendAddTrack(req);
  }
}
