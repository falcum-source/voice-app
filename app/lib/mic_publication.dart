import 'package:livekit_client/livekit_client.dart';

/// Push-to-talk can keep an open, silent track between presses. Muting or
/// deafening closes capture unless the phone is sending screen sound on it.
enum MicTarget { closed, standby, live }

/// Negotiation can take long enough to mute, release the talk key or leave
/// the room. Keep audio off on the wire until the current choice is known.
Future<void> publishMicrophone({
  required LocalParticipant local,
  required LocalAudioTrack track,
  required MicTarget Function() target,
  required bool guarded,
  required void Function() unsilence,
  Future<LocalTrackPublication<LocalAudioTrack>> Function()? publish,
}) async {
  await track.disable();
  if (target() == MicTarget.closed) {
    await track.stop();
    await track.dispose();
    return;
  }
  final publication = await (publish?.call() ?? local.publishAudioTrack(track));
  switch (target()) {
    case MicTarget.closed:
      // Unpublishing stops the track, including its capture and processor.
      await local.removePublishedTrack(publication.sid);
    case MicTarget.standby:
      await publication.mute(stopOnMute: false);
      if (!guarded) unsilence();
    case MicTarget.live:
      if (guarded) {
        await track.enable();
      } else {
        unsilence();
      }
  }
}

/// LiveKit's mute() is a no-op on an already muted track. A push-to-talk
/// track on standby therefore needs to be removed to actually close it.
Future<void> closeMicrophone(
  LocalParticipant local, {
  required bool stopped,
}) async {
  final publication = local.getTrackPublicationBySource(TrackSource.microphone);
  if (publication == null) return;
  if (!publication.muted) {
    // Not through setMicrophoneEnabled: that waits for a camera or a shared screen LiveKit is still sending.
    await publication.mute();
  } else if (!stopped) {
    await local.removePublishedTrack(publication.sid);
  }
}
