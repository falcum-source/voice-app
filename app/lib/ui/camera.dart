// Cameras in voice rooms and calls: the button that turns yours on or off, someone's camera filling their tile, and
// a bigger view (the same one shared screens use). Cameras start off; see VoiceController.setCamera.
import 'dart:async';

import 'package:livekit_client/livekit_client.dart'
    show AdaptiveStreamPixelDensity, VideoTrack, VideoTrackRenderer, VideoViewFit, VideoViewMirrorMode;
import 'package:material_ui/material_ui.dart';

import '../audio_mode.dart' show isPhone, onPhone;
import '../api.dart' show shownName;
import '../voice.dart';
import 'screen_share.dart' show ScreensOnView, openVideo, watchedVideo;
import 'theme.dart';

/// Turns your camera on or off, saying why when it can't be turned on.
Future<void> toggleCamera(BuildContext context, VoiceController voice) async {
  final problem = await voice.setCamera(!voice.cameraOn);
  if (problem != null && context.mounted) showError(context, problem);
}

/// [member]'s camera as big as it fits, closing when it goes off.
void openCamera(BuildContext context, VoiceController voice, VoiceMember member) {
  final track = member.camera;
  if (track == null) return;
  openVideo(
    context,
    voice,
    track,
    member.isYou ? 'Your camera' : shownName(member.name),
    mirror: member.isYou && member.mirrorCamera,
    stillShown: () => voice.members.any((m) => identical(m.camera, track)),
  );
}

/// A view of a camera, only there while it can be seen: not once a page has covered it for a while on a phone (at once
/// on Windows, see ScreensOnView.hidden), or a Windows window has been covered for a while. LiveKit has the voice server
/// send a camera for as long as a view of it is there.
class SeenCamera extends StatefulWidget {
  const SeenCamera(this.picture, {super.key});
  final Widget picture;

  @override
  State<SeenCamera> createState() => _SeenCameraState();
}

class _SeenCameraState extends State<SeenCamera> {
  // Phones: not on a quick look at another page, as with another app. A camera let go of comes back through the voice
  // server and from the sender, so its tile was black while the page over it slid away.
  Timer? _covered;
  bool _gone = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!onPhone || TickerMode.valuesOf(context).enabled) {
      _covered?.cancel();
      _covered = null;
      _gone = false;
    } else {
      _covered ??= Timer(const Duration(seconds: 20), () => setState(() => _gone = true));
    }
  }

  @override
  void dispose() {
    _covered?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _gone || ScreensOnView.hidden(context) ? const SizedBox.expand() : watchedVideo(widget.picture);
}

/// A camera's picture filling its space (cropped to fit). Your own has a switch-camera button on phones.
class CameraPicture extends StatelessWidget {
  const CameraPicture(this.track, {super.key, this.mirror = false, this.onSwitch});
  final VideoTrack track;
  final bool mirror;
  final VoidCallback? onSwitch;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Colors.black,
    child: Stack(
      children: [
        Positioned.fill(
          child: SeenCamera(
            VideoTrackRenderer(
              track,
              fit: VideoViewFit.cover,
              adaptiveStreamPixelDensity: isPhone
                  ? AdaptiveStreamPixelDensity.fixed(MediaQuery.devicePixelRatioOf(context).clamp(1.0, 2.0))
                  : AdaptiveStreamPixelDensity.auto,
              mirrorMode: mirror ? VideoViewMirrorMode.mirror : VideoViewMirrorMode.off,
            ),
          ),
        ),
        if (onSwitch != null)
          Positioned(
            right: 4,
            top: 4,
            child: IconButton(
              tooltip: 'Switch camera',
              visualDensity: VisualDensity.compact,
              style: IconButton.styleFrom(backgroundColor: Colors.black54),
              icon: const Icon(Icons.cameraswitch_rounded, color: Colors.white, size: 20),
              onPressed: onSwitch,
            ),
          ),
      ],
    ),
  );
}

/// A small camera picture in place of someone's round picture (in a call's row of people), ringed green while they
/// talk like the picture is.
class CameraBubble extends StatelessWidget {
  const CameraBubble(this.member, {super.key, required this.size, required this.speaking});
  final bool speaking;
  final VoiceMember member;
  final double size;

  @override
  Widget build(BuildContext context) => SpeakingFade(
    speaking: speaking,
    builder: (context, t, child) => Container(
      width: size,
      height: size,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: speakingGreen.withValues(alpha: t), width: 2),
      ),
      child: child,
    ),
    child: ClipOval(child: CameraPicture(member.camera!, mirror: member.isYou && member.mirrorCamera)),
  );
}

/// The label over a camera picture: whose it is.
class CameraName extends StatelessWidget {
  const CameraName(this.name, {super.key});
  final String name;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(6)),
    child: Text(
      shownName(name),
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.white),
    ),
  );
}
