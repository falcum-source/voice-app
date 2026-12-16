// LiveKit internals, used only to mark a shared screen's sound as stereo (see below).
// ignore_for_file: implementation_imports, invalid_use_of_internal_member

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc show RTCRtpReceiver;
import 'package:livekit_client/livekit_client.dart';
import 'package:livekit_client/src/core/engine.dart' show Engine;
import 'package:livekit_client/src/proto/livekit_models.pb.dart' as lk_models;
import 'package:livekit_client/src/proto/livekit_rtc.pb.dart' as lk_rtc;

/// A room as `Room(roomOptions: options)` makes it, except that a shared screen's sound is published as stereo, and
/// each track is given the stream it's kept in step with.
///
/// LiveKit's Dart SDK never asks for stereo, so the voice server answered with plain Opus: WebRTC then encodes one
/// channel in its speech mode at about 32 kbps (the 128 kbps music preset is only a ceiling), and quiet game or video
/// sound came out muffled and grainy. Marked stereo, the server answers `stereo=1;maxaveragebitrate=510000`, and
/// WebRTC sends two channels in its music mode at up to the preset's 128 kbps. The microphone is unchanged.
///
/// Streams: with `sync_streams` on the voice server (vps/setup.sh), a viewer's WebRTC plays the tracks of one stream
/// in step (lip sync). A shared screen's picture and sound are both "screen", so the sound no longer runs ahead of
/// the picture. The microphone is "voice" on its own: grouped with the camera (the server's default) it would wait
/// for the camera's picture, and voice should never be held back.
Room roomWithStereoScreenSound(RoomOptions options) => Room(
  roomOptions: options,
  engine: _StereoScreenSoundEngine(options),
);

// The track request (with each track's stream) goes out through Engine.addTrack (SignalClient.sendAddTrack is an
// extension, so it can't be overridden).
class _StereoScreenSoundEngine extends Engine {
  _StereoScreenSoundEngine(RoomOptions options)
    : super(connectOptions: const ConnectOptions(), roomOptions: options) {
    setLoggingLevel(LoggerLevel.kFINE);
    logger.onRecord.listen((r) {
      if (r.message.contains('Track') || r.message.contains('track') || r.level.value >= 900) {
        debugPrint('AudioTrace ${r.message}');
      }
    });
  }

  @override
  Future<String?> getTrackIdForReceiver(rtc.RTCRtpReceiver? receiver) async {
    final mapped = await super.getTrackIdForReceiver(receiver);
    debugPrint('AudioTrace mapped $mapped');
    final pc = publisher?.pc;
    if (mapped != null || pc == null || subscriber != null || receiver == null) return mapped;
    try {
      final transceivers = await pc.getTransceivers();
      final mid = transceivers.where((t) => t.receiver.receiverId == receiver.receiverId).firstOrNull?.mid;
      final sdp = (await pc.getRemoteDescription())?.sdp;
      debugPrint('AudioTrace MID $mid remote ${sdp?.length}');
      if (mid != null && sdp != null) {
        for (final section in sdp.split(RegExp(r'\r?\n(?=m=)'))) {
          if (RegExp(r'^a=mid:(\S+)', multiLine: true).firstMatch(section)?.group(1) != mid) continue;
          final sid = RegExp(r'^a=msid:\S+ (TR_\S+)', multiLine: true).firstMatch(section)?.group(1);
          debugPrint('AudioTrace SDP mapped $sid');
          return sid;
        }
      }
    } catch (e) {
      debugPrint('AudioTrace error $e');
    }
    return null;
  }

  @override
  Future<lk_models.TrackInfo> addTrack(lk_rtc.AddTrackRequest req) {
    final source = req.source;
    if (source == lk_models.TrackSource.SCREEN_SHARE || source == lk_models.TrackSource.SCREEN_SHARE_AUDIO) {
      req.stream = 'screen';
    } else if (source == lk_models.TrackSource.MICROPHONE) {
      req.stream = 'voice';
    }
    if (req.source == lk_models.TrackSource.SCREEN_SHARE_AUDIO) {
      // Older voice servers read the flag, newer ones the feature.
      // ignore: deprecated_member_use
      req.stereo = true;
      if (!req.audioFeatures.contains(lk_models.AudioTrackFeature.TF_STEREO)) {
        req.audioFeatures.add(lk_models.AudioTrackFeature.TF_STEREO);
      }
    }
    return super.addTrack(req);
  }
}
