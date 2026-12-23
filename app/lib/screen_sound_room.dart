// Pinned LiveKit internals for track monitoring and stereo screen sound.
// ignore_for_file: implementation_imports, invalid_use_of_internal_member

import 'dart:async';

import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc show RTCRtpReceiver;
import 'package:livekit_client/livekit_client.dart';
import 'package:livekit_client/src/core/engine.dart' show Engine;
import 'package:livekit_client/src/proto/livekit_models.pb.dart' as lk_models;
import 'package:livekit_client/src/proto/livekit_rtc.pb.dart' as lk_rtc;
import 'package:livekit_client/src/track/video_track_view_registration.dart' show VideoTrackViewRegistration;

// On a phone a visible shared screen uses VideoReceiverStatsEvent to detect
// decoder pressure. Remember this across unmute and subscription callbacks.
final _screenStats = Expando<bool>();

/// LiveKit 2.15 starts an optional bitrate monitor on every track, a stats
/// read every two seconds for each. Keep only the ones with a consumer: a
/// visible shared screen on a phone, none on Windows and the website. The
/// microphone watchdog, sender checks and performance recorder read stats
/// independently.
void syncTrackStats(Track? track, {bool? watchScreen}) {
  if (track == null) return;
  if (watchScreen != null) _screenStats[track] = watchScreen ? true : null;
  void sync() {
    if (_screenStats[track] == true && track.isActive) {
      track.startMonitor();
    } else {
      track.stopMonitor();
    }
  }

  if (track.isActive) {
    sync();
  } else {
    // TrackSubscribedEvent can arrive just before RemoteTrack.start().
    // Resolve visibility after that turn's microtasks.
    Timer.run(sync);
  }
}

/// Asks the voice server again not to send a picture that isn't on screen (a stream you don't watch, a camera on
/// another page).
///
/// LiveKit's app side says so once, as the picture's track arrives. The server finishes setting that track up a
/// moment later and then switches it back on ("enabling subscriber track settings on bind"), and the app never
/// repeats itself: everyone in the call downloaded and decoded every stream in full, watching or not.
void keepUnseenOff(RemoteTrackPublication publication) {
  if (publication.kind != TrackType.VIDEO || !publication.subscribed || publication.enabled) return;
  publication.sendUpdateTrackSettings();
}

// The views of a track that LiveKit doesn't count now.
final _unseenViews = Expando<List<VideoTrackViewRegistration>>();

/// Whether the views of [track] can be [seen]. LiveKit only looks at whether they're there. While they aren't seen it
/// finds none, and has the voice server stop sending the picture; after that it's asked for again at once, in the size
/// it's shown. (Not with disable() and enable(): there's no way back from those to LiveKit's own look at the layout,
/// and an enabled picture comes in full size until its next view is measured.)
void viewsSeen(RemoteVideoTrack track, bool seen) {
  if (seen) {
    final views = _unseenViews[track];
    if (views == null) return;
    _unseenViews[track] = null;
    // Not those that went meanwhile.
    track.viewRegistrations.addAll(views.where((view) => view.key.currentContext != null));
    track.onVideoViewBuild?.call();
  } else {
    // One that has yet to be built stays: LiveKit doesn't count it before that.
    final built = [for (final view in track.viewRegistrations) if (view.key.currentContext != null) view];
    if (built.isEmpty) return;
    (_unseenViews[track] ??= []).addAll(built);
    track.viewRegistrations.removeWhere(built.contains);
  }
}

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
    : super(connectOptions: const ConnectOptions(), roomOptions: options);

  @override
  Future<String?> getTrackIdForReceiver(rtc.RTCRtpReceiver? receiver) async {
    final mapped = await super.getTrackIdForReceiver(receiver);
    final pc = publisher?.pc;
    if (mapped != null || pc == null || subscriber != null || receiver == null) return mapped;
    try {
      final transceivers = await pc.getTransceivers();
      final mid = transceivers.where((t) => t.receiver.receiverId == receiver.receiverId).firstOrNull?.mid;
      final sdp = (await pc.getRemoteDescription())?.sdp;
      if (mid != null && sdp != null) {
        for (final section in sdp.split(RegExp(r'\r?\n(?=m=)'))) {
          if (RegExp(r'^a=mid:(\S+)', multiLine: true).firstMatch(section)?.group(1) != mid) continue;
          final sid = RegExp(r'^a=msid:\S+ (TR_\S+)', multiLine: true).firstMatch(section)?.group(1);
          return sid;
        }
      }
    } catch (e) {
      logger.warning('Could not map receiver to a track: $e');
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
