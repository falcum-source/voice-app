// Sharing your screen in a call, and watching the screens others share: the button, the shared screens, and a
// full-screen view (zoom with the mouse wheel or by pinching).
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show DesktopCapturerSource;
import 'package:livekit_client/livekit_client.dart'
    show ScreenSelectDialog, VideoTrack, VideoTrackRenderer, VideoViewFit, VideoViewMirrorMode;
import 'package:material_ui/material_ui.dart';

import '../api.dart' show shownName;
import '../voice.dart';
import 'theme.dart';

/// Starts sharing (on Windows, after choosing a screen or window; on the website the browser asks), or stops.
Future<void> toggleScreenShare(BuildContext context, VoiceController voice) async {
  if (voice.sharingScreen) return voice.setScreenShare(false);
  String? sourceId;
  if (!kIsWeb) {
    final source = await showDialog<DesktopCapturerSource>(
      context: context,
      builder: (context) => Theme(
        // The picker's own colours are for a light background.
        data: ThemeData.light(useMaterial3: true),
        child: ScreenSelectDialog(titleText: 'Choose what to share', screenTabText: 'Screen', windowTabText: 'Window'),
      ),
    );
    if (source == null) return;
    sourceId = source.id;
  }
  await voice.setScreenShare(true, sourceId: sourceId);
}

/// Whether the call shows screens in place of its people: you're sharing, or watching someone's.
bool showsScreens(VoiceController voice) => voice.screens.any((s) => s.isYou || voice.isWatching(s.id));

/// Someone sharing whose screen you aren't watching: their name, with Watch. Nothing when there's no one.
class ScreenOffers extends StatelessWidget {
  const ScreenOffers(this.voice, {super.key});
  final VoiceController voice;

  @override
  Widget build(BuildContext context) {
    final offers = voice.screens.where((s) => !s.isYou && !voice.isWatching(s.id)).toList();
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final s in offers)
          Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.fromLTRB(14, 6, 8, 6),
            decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(10)),
            child: Row(
              children: [
                const LiveBadge(),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '${s.name} is sharing their screen',
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
                FilledButton.icon(
                  icon: const Icon(Icons.visibility_rounded, size: 18),
                  label: const Text('Watch'),
                  onPressed: () => voice.watch(s.id),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// The small red LIVE label for someone sharing their screen.
class LiveBadge extends StatelessWidget {
  const LiveBadge({super.key, this.small = false});
  final bool small;

  @override
  Widget build(BuildContext context) => Container(
    padding: EdgeInsets.symmetric(horizontal: small ? 4 : 6, vertical: small ? 1 : 2),
    decoration: BoxDecoration(color: danger, borderRadius: BorderRadius.circular(4)),
    child: Text(
      'LIVE',
      style: TextStyle(fontSize: small ? 9 : 10, fontWeight: FontWeight.w800, color: Colors.white, letterSpacing: .5),
    ),
  );
}

/// The screens you watch, side by side (one fills the space), under who else is sharing (to watch too). Yours shows
/// as a note with a Stop button rather than a picture of your own screen.
class SharedScreens extends StatelessWidget {
  const SharedScreens(this.voice, {super.key});
  final VoiceController voice;

  @override
  Widget build(BuildContext context) {
    final screens = voice.screens;
    final others = screens.where((s) => !s.isYou && voice.isWatching(s.id)).toList();
    final mine = screens.any((s) => s.isYou);
    return Column(
      children: [
        ScreenOffers(voice),
        if (mine)
          Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(10)),
            child: Row(
              children: [
                Icon(Icons.screen_share_rounded, color: accent, size: 20),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text('You’re sharing your screen', style: TextStyle(fontWeight: FontWeight.w600)),
                ),
                TextButton(onPressed: () => voice.setScreenShare(false), child: const Text('Stop sharing')),
              ],
            ),
          ),
        if (others.isNotEmpty)
          Expanded(
            child: Row(
              children: [
                for (final (i, s) in others.indexed) ...[
                  if (i > 0) const SizedBox(width: 10),
                  Expanded(child: _ScreenTile(voice, s)),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

class _ScreenTile extends StatelessWidget {
  const _ScreenTile(this.voice, this.screen);
  final VoiceController voice;
  final SharedScreen screen;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(12),
    child: ColoredBox(
      color: Colors.black,
      child: Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              onDoubleTap: () => openScreen(context, voice, screen),
              child: VideoTrackRenderer(screen.track, fit: VideoViewFit.contain),
            ),
          ),
          Positioned(
            left: 10,
            bottom: 10,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(6)),
              child: Text('${shownName(screen.name)}’s screen', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
            ),
          ),
          // Stop watching: the screen goes back to a Watch bar.
          Positioned(
            right: 6,
            top: 6,
            child: IconButton(
              tooltip: 'Stop watching',
              style: IconButton.styleFrom(backgroundColor: Colors.black54),
              icon: const Icon(Icons.close_rounded, color: Colors.white),
              onPressed: () => voice.stopWatching(screen.id),
            ),
          ),
          Positioned(
            right: 6,
            bottom: 6,
            child: IconButton(
              tooltip: 'Full screen',
              style: IconButton.styleFrom(backgroundColor: Colors.black54),
              icon: const Icon(Icons.fullscreen_rounded, color: Colors.white),
              onPressed: () => openScreen(context, voice, screen),
            ),
          ),
        ],
      ),
    ),
  );
}

/// Someone's screen filling the window; closes with the button, Escape, or when they stop sharing.
void openScreen(BuildContext context, VoiceController voice, SharedScreen screen) => openVideo(
  context,
  voice,
  screen.track,
  '${shownName(screen.name)}’s screen',
  stillShown: () => voice.screens.any((s) => identical(s.track, screen.track)),
);

/// A video from the call (a shared screen, or someone's camera) filling the window; closes with the button, Escape,
/// or once [stillShown] says it has ended. [mirror] for your own camera, shown as in a mirror.
void openVideo(
  BuildContext context,
  VoiceController voice,
  VideoTrack track,
  String title, {
  required bool Function() stillShown,
  bool mirror = false,
}) => unawaited(
  Navigator.push(
    context,
    MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => _FullScreen(voice, track, title, stillShown: stillShown, mirror: mirror),
    ),
  ),
);

class _FullScreen extends StatelessWidget {
  const _FullScreen(this.voice, this.track, this.title, {required this.stillShown, this.mirror = false});
  final VoiceController voice;
  final VideoTrack track;
  final String title;
  final bool Function() stillShown;
  final bool mirror;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: voice,
    builder: (context, child) {
      if (!stillShown()) {
        // Only while this page is still on top: the voice notifies several times a frame, and a second pop would
        // close the page under it (the voice page on phones).
        final route = ModalRoute.of(context);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (context.mounted && route != null && route.isCurrent) Navigator.maybePop(context);
        });
      }
      return child!;
    },
    child: _view(context),
  );

  Widget _view(BuildContext context) => CallbackShortcuts(
    bindings: {const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.maybePop(context)},
    child: Focus(
      autofocus: true,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          children: [
            Positioned.fill(
              child: InteractiveViewer(
                maxScale: 5,
                child: VideoTrackRenderer(
                  track,
                  fit: VideoViewFit.contain,
                  mirrorMode: mirror ? VideoViewMirrorMode.mirror : VideoViewMirrorMode.off,
                ),
              ),
            ),
            Positioned(
              left: 12,
              top: 12,
              child: SafeArea(
                child: Row(
                  children: [
                    IconButton(
                      tooltip: 'Close',
                      style: IconButton.styleFrom(backgroundColor: Colors.black54),
                      icon: const Icon(Icons.close_rounded, color: Colors.white),
                      onPressed: () => Navigator.pop(context),
                    ),
                    const SizedBox(width: 10),
                    Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
