// Sharing your screen in a call, and watching the screens others share: the button, the shared screens, and a
// full-screen view (zoom with the mouse wheel or by pinching).
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show DesktopCapturerSource, SourceType, desktopCapturer;
import 'package:livekit_client/livekit_client.dart'
    show MediaDevice, VideoTrack, VideoTrackRenderer, VideoViewFit, VideoViewMirrorMode;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api.dart' show DmChat, shownName;
import '../desktop.dart';
import '../hevc_extension.dart';
import '../main.dart' show AppScope;
import '../state.dart' show AppState;
import '../page_title.dart' show setPageFullScreen;
import '../track_volume.dart' show maxPersonVolume;
import '../voice.dart';
import 'chat_view.dart' show ChatView;
import 'custom_emoji.dart' show ServerAvatar;
import 'dms_view.dart' show DmAvatar, DmList, newMessage;
import 'home_screen.dart' show channelIcon;
import 'snowfall.dart' show SnowShield;
import 'stream_stats.dart';
import 'theme.dart';
import 'voice_view.dart' show CallControls, StreamHealthRow;

/// Starts sharing, after choosing what and how in [GoLiveDialog], or stops.
Future<void> toggleScreenShare(BuildContext context, VoiceController voice) async {
  if (voice.sharingScreen) return voice.setScreenShare(false);
  // The iPhone: the system's "Start Broadcast" sheet.
  if (!VoiceController.choosesWhatToShare) return voice.setScreenShare(true);
  await chooseAndShare(context, voice);
}

/// Opens [GoLiveDialog] and goes live with what's chosen (switching over if you're already live).
Future<void> chooseAndShare(BuildContext context, VoiceController voice) async {
  final choice = await showAppDialog<ShareChoice>(context: context, builder: (_) => GoLiveDialog(voice));
  if (choice == null) return;
  await voice.setScreenShare(
    true,
    sourceId: choice.sourceId,
    window: choice.window,
    cameraId: choice.cameraId,
    label: choice.label,
    quality: choice.quality,
    withSound: choice.sound,
    codec: choice.codec,
  );
}

/// What to share and how, from [GoLiveDialog].
class ShareChoice {
  const ShareChoice({
    this.sourceId,
    this.window = false,
    this.cameraId,
    required this.label,
    required this.quality,
    this.sound,
    this.codec,
  });
  final String? sourceId;
  /// Whether [sourceId] is an app's window (closing the app ends the stream).
  final bool window;
  /// The codec it goes out in (null where that can't be chosen).
  final ScreenCodec? codec;
  /// Whether the screen's sound goes too (null for a camera, which has none).
  final bool? sound;
  final String? cameraId;
  final String label;
  final ScreenQuality quality;
}

/// Choosing what to share, right in the call: a screen or a window (with live previews; on the website the browser
/// shows its own list), or a camera or capture card, and the quality (saved as your default).
class GoLiveDialog extends StatefulWidget {
  const GoLiveDialog(this.voice, {super.key});
  final VoiceController voice;

  @override
  State<GoLiveDialog> createState() => _GoLiveDialogState();
}

enum _ShareKind { screen, window, camera }

class _GoLiveDialogState extends State<GoLiveDialog> {
  late ScreenQuality _picked = widget.voice.screenQuality;

  /// The chosen window's size, checked when it's picked (see [_checkWindow]).
  ({String id, double short})? _window;

  /// In the Windows app, nothing bigger than what you share is offered: for a screen your biggest screen's size, for
  /// a window that window's (a 1080p screen or window can't go out at 1440p). A camera goes out at most at its own
  /// size once live (see VoiceController._sentAt).
  double? get _screenHeight => switch (_kind) {
    _ShareKind.screen => VoiceController.biggestScreen,
    _ShareKind.window => _window?.id == _selected ? _window?.short : null,
    _ShareKind.camera => null,
  };

  /// Says when what you share is smaller than the quality, so it goes out at its own size.
  String _sizeNote() {
    final h = _screenHeight;
    if (h == null || h + 8 >= _quality.height) return '';
    return ' Goes out at ${h.round()}p, the size of ${_kind == _ShareKind.window ? 'this window' : 'your screen'}.';
  }

  /// Reads the chosen window's size, so the quality locks to fit it.
  Future<void> _checkWindow() async {
    final id = _selected;
    if (kIsWeb || _kind != _ShareKind.window || id == null) return;
    final size = await Desktop.windowSize(id);
    if (!mounted || size == null || id != _selected) return;
    setState(() => _window = (id: id, short: math.min(size.width, size.height).toDouble()));
  }

  ScreenQuality get _quality => VoiceController.fitting(_picked, _screenHeight);
  late bool _sound = widget.voice.shareScreenSound;
  late ScreenCodec _codec = widget.voice.screenCodec;
  bool _canBetter = false;
  bool _canAv1 = false;
  bool _canH265 = false;
  _ShareKind _kind = _ShareKind.screen;
  final _sources = <String, DesktopCapturerSource>{};
  List<MediaDevice>? _cameras;
  String? _selected; // a source id or a camera id, depending on [_kind]
  final _subscriptions = <StreamSubscription<DesktopCapturerSource>>[];
  Timer? _refresh;

  @override
  void initState() {
    super.initState();
    if (!kIsWeb) {
      void changed(DesktopCapturerSource source) {
        if (mounted) setState(() {});
      }

      _subscriptions
        ..add(desktopCapturer.onAdded.stream.listen((s) => changed(_sources[s.id] = s)))
        ..add(desktopCapturer.onRemoved.stream.listen((s) => changed(_sources.remove(s.id) ?? s)))
        ..add(desktopCapturer.onThumbnailChanged.stream.listen(changed))
        ..add(desktopCapturer.onNameChanged.stream.listen(changed));
      unawaited(_loadSources());
    }
    unawaited(() async {
      final h265 = await VoiceController.canShareIn('h265'), av1 = await VoiceController.canShareIn('av1');
      if (mounted && (h265 || av1)) {
        setState(() {
          _canBetter = true;
          _canH265 = h265;
          _canAv1 = av1;
        });
      }
    }());
  }

  @override
  void dispose() {
    _refresh?.cancel();
    for (final s in _subscriptions) {
      unawaited(s.cancel());
    }
    super.dispose();
  }

  SourceType get _sourceType => _kind == _ShareKind.window ? SourceType.Window : SourceType.Screen;

  // The previews update every few seconds while the list is open.
  Future<void> _loadSources() async {
    _refresh?.cancel();
    try {
      final list = await desktopCapturer.getSources(types: [_sourceType]);
      if (!mounted) return;
      setState(() {
        _sources
          ..clear()
          ..addEntries(list.map((s) => MapEntry(s.id, s)));
        // One screen: picked already.
        if (_kind == _ShareKind.screen && list.length == 1) _selected = list.first.id;
      });
      _refresh = Timer.periodic(
        const Duration(seconds: 3),
        (_) => unawaited(desktopCapturer.updateSources(types: [_sourceType]).catchError((_) => false)),
      );
    } catch (e) {
      debugPrint('Screens and windows: $e');
    }
  }

  Future<void> _loadCameras() async {
    final list = await widget.voice.cameras();
    if (!mounted) return;
    setState(() {
      _cameras = list;
      if (list.length == 1) _selected = list.first.deviceId;
    });
  }

  void _setKind(_ShareKind kind) {
    if (kind == _kind) return;
    setState(() {
      _kind = kind;
      _selected = null;
    });
    if (kind == _ShareKind.camera) {
      _refresh?.cancel();
      unawaited(_loadCameras());
    } else if (!kIsWeb) {
      unawaited(_loadSources());
    }
  }

  ShareChoice? get _choice {
    switch (_kind) {
      case _ShareKind.camera:
        final camera = _cameras?.where((c) => c.deviceId == _selected).firstOrNull;
        if (camera == null) return null;
        return ShareChoice(
          cameraId: camera.deviceId,
          label: camera.label.isEmpty ? 'Camera' : camera.label,
          quality: _quality,
          codec: _canBetter ? _codec : null,
        );
      case _ShareKind.screen:
      case _ShareKind.window:
        if (kIsWeb) return ShareChoice(label: 'your screen', quality: _quality, sound: _sound);
        final source = _sources[_selected];
        if (source == null) return null;
        return ShareChoice(
          sourceId: source.id,
          window: _kind == _ShareKind.window,
          label: source.name,
          quality: _quality,
          sound: _sound,
          codec: _canBetter ? _codec : null,
        );
    }
  }

  Future<void> _goLive() async {
    // A window's size is known before it goes out, so its quality is locked to fit it.
    if (_kind == _ShareKind.window && _window?.id != _selected) await _checkWindow();
    if (!mounted) return;
    final choice = _choice;
    if (choice != null) Navigator.pop(context, choice);
  }

  /// Says when the call's limit (see ScreenLimit) sends your screen lower than the quality picked.
  String? _limitNote() {
    final limit = widget.voice.screenLimitIfLive;
    if (!limit.lowers(_quality.height, _quality.fps)) return null;
    final others = widget.voice.screenCount - (widget.voice.sharingScreen ? 1 : 0);
    return '$others ${others == 1 ? 'other person is' : 'others are'} live in this call, so yours goes out at up to '
        '${limit.label} (it goes back up when fewer are live).';
  }

  @override
  Widget build(BuildContext context) => Dialog(
    backgroundColor: dialogColor,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 760, maxHeight: 620),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text('Go live', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                ),
                IconButton(
                  tooltip: 'Close',
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
            const SizedBox(height: 8),
            SegmentedButton<_ShareKind>(
              showSelectedIcon: false,
              segments: [
                if (kIsWeb)
                  const ButtonSegment(value: _ShareKind.screen, icon: Icon(Icons.monitor_rounded), label: Text('Screen or window'))
                else ...[
                  const ButtonSegment(value: _ShareKind.screen, icon: Icon(Icons.monitor_rounded), label: Text('Screens')),
                  const ButtonSegment(value: _ShareKind.window, icon: Icon(Icons.web_asset_rounded), label: Text('Windows')),
                ],
                const ButtonSegment(value: _ShareKind.camera, icon: Icon(Icons.videocam_rounded), label: Text('Camera')),
              ],
              selected: {_kind},
              onSelectionChanged: (picked) => _setKind(picked.first),
            ),
            const SizedBox(height: 14),
            // Shorter when the window is small, so the options below always fit.
            Flexible(child: SizedBox(height: 300, child: _what())),
            const SizedBox(height: 16),
            const Text('Quality', style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            SegmentedButton<ScreenQuality>(
              showSelectedIcon: false,
              segments: [
                for (final q in ScreenQuality.values)
                  ButtonSegment(
                    value: q,
                    label: Text(q.label),
                    enabled: !VoiceController.tallerThan(q, _screenHeight),
                    tooltip: VoiceController.tallerThan(q, _screenHeight)
                        ? 'Bigger than ${_kind == _ShareKind.window ? 'this window' : 'your screen'}'
                        : null,
                  ),
              ],
              selected: {_quality},
              onSelectionChanged: (picked) => setState(() => _picked = picked.first),
            ),
            const SizedBox(height: 6),
            Text(
              '${_quality.hint} About ${_uploadMbps(widget.voice, _quality)} Mbit/s upload. '
              'Viewers with slower internet get a smaller copy.'
              '${_sizeNote()}',
              style: const TextStyle(color: mutedText, fontSize: 12),
            ),
            if (VoiceController.choosesWhatToShare) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  const Text('Bitrate', style: TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(width: 12),
                  DropdownBox<int?>(
                    value: widget.voice.screenKbps,
                    items: [
                      DropdownMenuItem<int?>(value: null, child: Text('Automatic (${_mbps(_quality.kbps)})')),
                      for (final k in VoiceController.screenBitrates)
                        DropdownMenuItem<int?>(value: k, child: Text(_mbps(k))),
                    ],
                    onChanged: (k) async {
                      await widget.voice.setScreenKbps(k);
                      if (mounted) setState(() {});
                    },
                  ),
                ],
              ),
            ],
            if (_canBetter) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  const Text('Codec', style: TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(width: 12),
                  DropdownBox<ScreenCodec>(
                    value: _codec,
                    items: [
                      for (final c in ScreenCodec.values)
                        if (c == _codec ||
                            c == ScreenCodec.auto ||
                            c == ScreenCodec.h264 ||
                            (c == ScreenCodec.av1 && _canAv1) ||
                            (c == ScreenCodec.h265 && _canH265))
                          DropdownMenuItem<ScreenCodec>(value: c, child: Text(c.label)),
                    ],
                    onChanged: (c) => setState(() => _codec = c ?? _codec),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                _codec == ScreenCodec.h264
                    ? '${_codec.note}.'
                    : '${_codec.note}. Made on your graphics card. While someone watches who can’t play it, your '
                          'screen goes out in a codec they play instead.',
                style: const TextStyle(color: mutedText, fontSize: 12),
              ),
              for (final failed in VoiceController.codecTrouble.entries)
                if (_codec != ScreenCodec.h264)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      '${failed.key == 'av1' ? 'AV1' : 'H.265'} didn’t start on this computer, so it’s left out until '
                      'you open the app again. Why: ${failed.value}',
                      style: const TextStyle(color: mutedText, fontSize: 12),
                    ),
                  ),
            ],
            if (_limitNote() case final note?) ...[
              const SizedBox(height: 6),
              Text(note, style: const TextStyle(color: mutedText, fontSize: 12)),
            ],
            if (_kind != _ShareKind.camera) ...[
              const SizedBox(height: 8),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                dense: true,
                value: _sound,
                onChanged: (on) => setState(() => _sound = on ?? true),
                title: const Text('Share sound'),
                subtitle: Text(
                  kIsWeb
                      ? 'Your browser may also ask whether to share the sound.'
                      : _kind == _ShareKind.window
                      ? "The window's own sound."
                      : 'Everything you hear except this app.',
                  style: const TextStyle(color: mutedText, fontSize: 12),
                ),
              ),
            ] else
              const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
                const SizedBox(width: 8),
                FilledButton.icon(
                  icon: const Icon(Icons.sensors_rounded),
                  label: const Text('Go live'),
                  onPressed: _choice == null ? null : _goLive,
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );

  // The list to pick from.
  Widget _what() {
    if (_kind == _ShareKind.camera) {
      final cameras = _cameras;
      if (cameras == null) return const Center(child: CircularProgressIndicator());
      if (cameras.isEmpty) {
        return const Center(child: Text('No cameras or capture cards found.', style: TextStyle(color: mutedText)));
      }
      return ListView(
        children: [
          for (final c in cameras)
            ListTile(
              leading: const Icon(Icons.videocam_rounded),
              title: Text(c.label.isEmpty ? 'Camera' : c.label),
              selected: c.deviceId == _selected,
              selectedTileColor: cardColor,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              onTap: () => setState(() => _selected = c.deviceId),
            ),
        ],
      );
    }
    if (kIsWeb) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 24),
          child: Text(
            'After Go live, your browser asks which screen, window or tab to share.',
            textAlign: TextAlign.center,
            style: TextStyle(color: mutedText),
          ),
        ),
      );
    }
    final sources = _sources.values.where((s) => s.type == _sourceType).toList();
    if (sources.isEmpty) return const Center(child: CircularProgressIndicator());
    return GridView.extent(
      maxCrossAxisExtent: _kind == _ShareKind.screen ? 340 : 230,
      mainAxisSpacing: 10,
      crossAxisSpacing: 10,
      childAspectRatio: 16 / 11,
      children: [
        for (final s in sources)
          _SourceTile(
            source: s,
            selected: s.id == _selected,
            onTap: () {
              setState(() => _selected = s.id);
              unawaited(_checkWindow());
            },
            onDoubleTap: () {
              setState(() => _selected = s.id);
              unawaited(_goLive());
            },
          ),
      ],
    );
  }
}

/// A screen or window to pick, with its preview and name.
class _SourceTile extends StatelessWidget {
  const _SourceTile({required this.source, required this.selected, required this.onTap, required this.onDoubleTap});
  final DesktopCapturerSource source;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onDoubleTap;

  @override
  Widget build(BuildContext context) {
    final thumbnail = source.thumbnail;
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      onDoubleTap: onDoubleTap,
      child: Container(
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          color: selected ? cardColor : surfaceColor,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: selected ? accent : lineColor, width: 2),
        ),
        child: Column(
          children: [
            Expanded(
              child: thumbnail != null && thumbnail.isNotEmpty
                  ? Image.memory(thumbnail, gaplessPlayback: true, fit: BoxFit.contain)
                  : const Center(child: Icon(Icons.desktop_windows_rounded, color: mutedText)),
            ),
            const SizedBox(height: 6),
            Text(
              source.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, fontWeight: selected ? FontWeight.w700 : FontWeight.w500),
            ),
          ],
        ),
      ),
    );
  }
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

/// The screens you watch, side by side (one fills the space), under who else is sharing (to watch too). While you're
/// live, a bar says what you share, with Watch (your own stream as a tile), Change (what and how) and Stop.
class SharedScreens extends StatelessWidget {
  const SharedScreens(this.voice, {super.key, this.inCallPanel = false, this.docked, this.closeInRow = false});
  final VoiceController voice;
  /// In a DM's call panel: each screen also gets a button to fill the panel with it ([screenFillsCallPanel]).
  final bool inCallPanel;
  /// The screen whose sound, full screen and fill / "back to the call panel" buttons aren't on its tile: in a DM's
  /// call panel they're in the sliding bar ([CallDock]) or the call's row of buttons, not on the stream as well.
  final SharedScreen? docked;
  /// The docked screen's close (stop watching) button is in the call's row of buttons too, so not on its tile.
  final bool closeInRow;

  @override
  Widget build(BuildContext context) => ScreensOnView(child: _build(context));

  Widget _build(BuildContext context) {
    final screens = voice.screens;
    final mine = screens.where((s) => s.isYou).firstOrNull;
    final shown = [
      if (mine != null && voice.watchingOwnScreen) mine,
      ...screens.where((s) => !s.isYou && voice.isWatching(s.id)),
    ];
    return Column(
      children: [
        ScreenOffers(voice),
        if (mine != null)
          Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.fromLTRB(14, 6, 8, 6),
            decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(10)),
            child: Row(
              children: [
                const LiveBadge(),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        VoiceController.choosesWhatToShare
                            ? 'You’re live: ${voice.sharingFrom ?? 'your screen'} · '
                                  '${voice.screenLoweredTo ?? voice.liveScreenQuality.label}'
                                  '${switch (voice.screenOnGraphicsCard) {
                                    true => ' · Graphics card',
                                    false => ' · Processor',
                                    null => '',
                                  }}'
                                  '${switch (voice.screenHeldBack) {
                                    'upload' => ' · Held back by your upload',
                                    'computer' => ' · Held back by your computer',
                                    _ => '',
                                  }}'
                            : 'You’re live: your screen',
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      // How your stream is doing (tap for the details).
                      StreamHealthRow(voice),
                    ],
                  ),
                ),
                TextButton.icon(
                  icon: Icon(voice.watchingOwnScreen ? Icons.visibility_off_rounded : Icons.visibility_rounded, size: 18),
                  label: Text(voice.watchingOwnScreen ? 'Hide' : 'Watch'),
                  onPressed: () => voice.setWatchingOwnScreen(!voice.watchingOwnScreen),
                ),
                if (VoiceController.choosesWhatToShare) _LiveQualityButton(voice),
                if (VoiceController.choosesWhatToShare)
                  TextButton.icon(
                    icon: const Icon(Icons.tune_rounded, size: 18),
                    label: const Text('Change'),
                    onPressed: () => chooseAndShare(context, voice),
                  ),
                TextButton(onPressed: () => voice.setScreenShare(false), child: const Text('Stop')),
              ],
            ),
          ),
        if (shown.isNotEmpty)
          Expanded(
            child: Row(
              children: [
                for (final (i, s) in shown.indexed) ...[
                  if (i > 0) const SizedBox(width: 10),
                  Expanded(
                    child: _ScreenTile(
                      voice,
                      s,
                      inCallPanel: inCallPanel,
                      docked: docked != null && docked!.id == s.id && docked!.isYou == s.isYou,
                      closeInRow: closeInRow,
                    ),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

/// A bitrate in kbit/s, as Mbit/s.
String _mbps(int kbps) => '${kbps % 1000 == 0 ? kbps ~/ 1000 : (kbps / 1000).toStringAsFixed(1)} Mbit/s';

/// About how much upload sharing at [q] takes with the bitrate picked (see VoiceController.screenKbps), in Mbit/s.
int _uploadMbps(VoiceController voice, ScreenQuality q) =>
    ((voice.kbpsFor(q) + q.copyKbps.fold(0, (a, k) => a + k)) / 1000).round();

/// Changes your live screen's quality and bitrate while you're live (see VoiceController.setLiveScreenQuality and
/// VoiceController.setScreenKbps).
class _LiveQualityButton extends StatelessWidget {
  const _LiveQualityButton(this.voice);
  final VoiceController voice;

  @override
  Widget build(BuildContext context) {
    final current = voice.liveScreenQuality;
    final source = voice.liveSourceHeight;
    final hint = TextStyle(fontSize: 12, color: Theme.of(context).hintColor);
    Widget check(bool on) => SizedBox(width: 26, child: on ? const Icon(Icons.check_rounded, size: 18) : null);
    return PopupMenuButton<Object>(
      tooltip: 'Stream quality',
      onSelected: (picked) => switch (picked) {
        ScreenQuality q => voice.setLiveScreenQuality(q),
        (int? kbps,) => voice.setScreenKbps(kbps),
        _ => null,
      },
      itemBuilder: (context) => [
        for (final q in ScreenQuality.values)
          PopupMenuItem<Object>(
            value: q,
            // Not above the size of what you share (a 1080p screen can't go out at 1440p).
            enabled: q == current || !VoiceController.tallerThan(q, source),
            child: Row(
              children: [
                check(q == current),
                Text(q.label),
                const SizedBox(width: 12),
                Text(
                  VoiceController.tallerThan(q, source) ? 'Bigger than what you share' : '~${_uploadMbps(voice, q)} Mbit/s',
                  style: hint,
                ),
              ],
            ),
          ),
        const PopupMenuDivider(),
        PopupMenuItem<Object>(enabled: false, height: 32, child: Text('Bitrate', style: hint)),
        PopupMenuItem<Object>(
          value: const (null,),
          height: 36,
          child: Row(children: [check(voice.screenKbps == null), Text('Automatic (${_mbps(current.kbps)})')]),
        ),
        for (final k in VoiceController.screenBitrates)
          PopupMenuItem<Object>(
            value: (k,),
            height: 36,
            child: Row(children: [check(voice.screenKbps == k), Text(_mbps(k))]),
          ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.hd_rounded, size: 18, color: Theme.of(context).colorScheme.primary),
            const SizedBox(width: 6),
            Text('Quality', style: TextStyle(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.w500)),
          ],
        ),
      ),
    );
  }
}

/// How a shared screen is named on screen.
String _screenTitle(SharedScreen screen) => screen.isYou ? 'Your stream' : '${shownName(screen.name)}’s screen';

/// Whether the screens you watch fill a DM's call panel (who's in it and the call's buttons hidden), as a full screen
/// inside the panel alone.
final screenFillsCallPanel = ValueNotifier(false);

class _ScreenTile extends StatelessWidget {
  const _ScreenTile(this.voice, this.screen, {this.inCallPanel = false, this.docked = false, this.closeInRow = false});
  final VoiceController voice;
  final SharedScreen screen;
  final bool inCallPanel;
  /// Its sound, full screen and "back to the call panel" buttons are in the sliding bar instead (see [SharedScreens]).
  final bool docked;
  final bool closeInRow;

  @override
  // The tile takes the video's own shape (centred in its space), so there are no black bars beside or above it:
  // the renderer sizes itself to the video once it knows its shape (autoCenter off), and the Stack follows it.
  Widget build(BuildContext context) => SnowShield(child: Center(child: ClipRRect(
    borderRadius: BorderRadius.circular(12),
    child: ColoredBox(
      color: Colors.black,
      child: Stack(
        children: [
          GestureDetector(
            onDoubleTap: () => openScreen(context, voice, screen),
            onSecondaryTapUp: screen.isYou ? null : (d) => showStreamMenu(context, voice, screen, d.globalPosition),
            onLongPressStart: screen.isYou ? null : (d) => showStreamMenu(context, voice, screen, d.globalPosition),
            child: ScreensOnView.hidden(context)
                ? const SizedBox.expand()
                : AtChosenCopy(
                    voice,
                    screen.isYou ? null : screen.id,
                    VideoTrackRenderer(
                      screen.track,
                      fit: VideoViewFit.contain,
                      autoCenter: false,
                      placeholderBuilder: (_) => const SizedBox.expand(),
                    ),
                  ),
          ),
          if (!screen.isYou && !docked) Positioned(left: 6, top: 6, child: StreamVolumeButton(voice, screen.id)),
          Positioned(
            left: 10,
            bottom: 10,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(6)),
              child: Text(
                [
                  _screenTitle(screen),
                  if (!screen.isYou && voice.streamViewOf(screen.id) != StreamView.auto) voice.streamViewOf(screen.id).label,
                ].join(' · '),
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
              ),
            ),
          ),
          if (!screen.isYou && !kIsWeb && defaultTargetPlatform == TargetPlatform.windows)
            Positioned(left: 60, right: 60, top: 10, child: _HevcHint(voice, screen.id)),
          if (!screen.isYou) Positioned(left: 10, top: 60, child: StreamStatsBox(voice, screen.track)),
          // Stop watching: the screen goes back to a Watch bar.
          if (!(docked && closeInRow)) Positioned(
            right: 6,
            top: 6,
            child: IconButton(
              tooltip: screen.isYou ? 'Hide your stream' : 'Stop watching',
              style: IconButton.styleFrom(backgroundColor: Colors.black54),
              icon: const Icon(Icons.close_rounded, color: Colors.white),
              onPressed: () => screen.isYou ? voice.setWatchingOwnScreen(false) : voice.stopWatching(screen.id),
            ),
          ),
          if (inCallPanel && !docked)
            Positioned(
              right: 54,
              bottom: 6,
              child: ValueListenableBuilder(
                valueListenable: screenFillsCallPanel,
                builder: (context, filled, _) => IconButton(
                  tooltip: filled ? 'Back to the call panel' : 'Fill the call panel',
                  style: IconButton.styleFrom(backgroundColor: Colors.black54),
                  icon: Icon(filled ? Icons.close_fullscreen_rounded : Icons.open_in_full_rounded, color: Colors.white),
                  onPressed: () => screenFillsCallPanel.value = !filled,
                ),
              ),
            ),
          if (!docked)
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
  )));
}

/// The sound button on someone's stream: a click mutes it (or turns it back on), and while the pointer is on it a
/// slider for how loud it plays for you. Right-click (or press and hold) on the stream still opens its menu.
class StreamVolumeButton extends StatefulWidget {
  const StreamVolumeButton(this.voice, this.userId, {super.key});
  final VoiceController voice;
  final String userId;

  @override
  State<StreamVolumeButton> createState() => _StreamVolumeButtonState();
}

class _StreamVolumeButtonState extends State<StreamVolumeButton> {
  bool _open = false;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.voice,
    builder: (context, _) {
      final voice = widget.voice;
      final id = widget.userId;
      final muted = voice.streamMuted(id);
      final volume = voice.streamVolumeOf(id);
      return MouseRegion(
        onEnter: (_) => setState(() => _open = true),
        onExit: (_) => setState(() => _open = false),
        child: Container(
          decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(24)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: muted ? 'Unmute stream' : 'Mute stream',
                icon: Icon(
                  muted
                      ? Icons.volume_off_rounded
                      : volume < .5
                      ? Icons.volume_down_rounded
                      : Icons.volume_up_rounded,
                  color: muted ? Colors.redAccent : Colors.white,
                ),
                onPressed: () => voice.setStreamMuted(id, !muted),
              ),
              AnimatedSize(
                duration: const Duration(milliseconds: 160),
                child: _open
                    ? Padding(
                        padding: const EdgeInsets.only(right: 12),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(
                              width: 110,
                              child: SliderTheme(
                                data: SliderTheme.of(context).copyWith(
                                  trackHeight: 3,
                                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                                  overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
                                  activeTrackColor: accent,
                                  thumbColor: accent,
                                  inactiveTrackColor: Colors.white.withValues(alpha: .2),
                                ),
                                child: SmoothVolumeSlider(
                                  value: muted ? 0 : volume,
                                  max: maxPersonVolume,
                                  onChanged: (v) => voice.setStreamVolume(id, v),
                                ),
                              ),
                            ),
                            SizedBox(
                              width: 40,
                              child: Text(
                                muted ? 'Muted' : '${(volume * 100).round()}%',
                                textAlign: TextAlign.right,
                                style: const TextStyle(fontSize: 12, color: Colors.white),
                              ),
                            ),
                          ],
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// On a stream in H.265 that this computer plays on the processor (FFmpeg's decoder, as Windows' HEVC Video Extensions
/// aren't installed): a note with a button to get them from the Microsoft Store, so it plays on the graphics card.
/// Checked a few times while the stream starts; closing it hides it until the app restarts.
class _HevcHint extends StatefulWidget {
  const _HevcHint(this.voice, this.userId);
  final VoiceController voice;
  final String userId;

  static bool dismissed = false;
  // The free one, for any PC (the "from Device Manufacturer" listing).
  static final store = Uri.parse('ms-windows-store://pdp/?ProductId=9N4WGH0Z6VHQ');

  @override
  State<_HevcHint> createState() => _HevcHintState();
}

class _HevcHintState extends State<_HevcHint> {
  bool _show = false;
  Timer? _timer;
  int _checks = 0;

  @override
  void initState() {
    super.initState();
    if (_HevcHint.dismissed) return;
    _check();
    _timer = Timer.periodic(const Duration(seconds: 4), (_) => _check());
  }

  Future<void> _check() async {
    if (++_checks > 5) _timer?.cancel();
    final decoder = (await widget.voice.streamDecoder(widget.userId))?.toLowerCase() ?? '';
    if (!decoder.contains('ffmpeg_h265')) return;
    _timer?.cancel();
    if (await hevcExtensionInstalled() || !mounted) return;
    setState(() => _show = true);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_show || _HevcHint.dismissed) return const SizedBox.shrink();
    return Align(
      alignment: Alignment.topLeft,
      child: Container(
        padding: const EdgeInsets.fromLTRB(10, 4, 4, 4),
        decoration: BoxDecoration(color: Colors.black87, borderRadius: BorderRadius.circular(8)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Flexible(
              child: Text(
                'Playing on your processor. Get Windows’ HEVC Video Extensions (free) to play streams on your graphics card.',
                style: TextStyle(fontSize: 12, color: Colors.white),
              ),
            ),
            const SizedBox(width: 8),
            TextButton(
              onPressed: () => launchUrl(_HevcHint.store, mode: LaunchMode.externalApplication),
              child: const Text('Get it'),
            ),
            IconButton(
              tooltip: 'Hide',
              iconSize: 16,
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.close_rounded, color: Colors.white70),
              onPressed: () => setState(() => _HevcHint.dismissed = true),
            ),
          ],
        ),
      ),
    );
  }
}

/// Someone's screen filling the window; closes with the button, Escape, or when they stop sharing.
void openScreen(BuildContext context, VoiceController voice, SharedScreen screen) => openVideo(
  context,
  voice,
  screen.track,
  _screenTitle(screen),
  stillShown: () => voice.screens.any((s) => identical(s.track, screen.track)),
  stream: screen.isYou ? null : screen,
);

/// Right-click (or press and hold) on someone's shared screen: mute its sound, set how loud it plays for you
/// (apart from their voice), or watch a smaller copy that's lighter on the processor.
Future<void> showStreamMenu(BuildContext context, VoiceController voice, SharedScreen screen, Offset at) async {
  final id = screen.id;
  final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
  final picked = await showMenu<String>(
    context: context,
    position: RelativeRect.fromRect(at & const Size(1, 1), Offset.zero & overlay.size),
    items: [
      PopupMenuItem<String>(
        enabled: false,
        child: ListenableBuilder(
          listenable: voice,
          builder: (context, _) {
            final muted = voice.streamMuted(id);
            final volume = voice.streamVolumeOf(id);
            return SizedBox(
              width: 240,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: const Text(
                          'Stream volume',
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontWeight: FontWeight.w600, color: Colors.white),
                        ),
                      ),
                      Text(muted ? 'Muted' : '${(volume * 100).round()}%', style: const TextStyle(color: mutedText)),
                    ],
                  ),
                  Row(
                    children: [
                      Icon(
                        muted || volume == 0 ? Icons.volume_off_rounded : Icons.volume_down_rounded,
                        size: 18,
                        color: mutedText,
                      ),
                      Expanded(
                        child: SmoothVolumeSlider(
                          value: muted ? 0 : volume,
                          max: maxPersonVolume,
                          onChanged: (v) => voice.setStreamVolume(id, v),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            );
          },
        ),
      ),
      if (!kIsWeb)
        PopupMenuItem<String>(
          enabled: false,
          height: 32,
          child: FutureBuilder<bool?>(
            future: voice.streamOnGraphicsCard(id),
            builder: (context, gpu) => Text(
              switch (gpu.data) {
                true => 'Playing on your graphics card',
                false => 'Playing on your processor',
                null => '',
              },
              style: const TextStyle(color: mutedText, fontSize: 12),
            ),
          ),
        ),
      PopupMenuItem(value: 'mute', child: Text(voice.streamMuted(id) ? 'Unmute stream' : 'Mute stream')),
      const PopupMenuItem(value: 'reset', child: Text('Reset stream volume')),
      PopupMenuItem(value: 'stats', child: Text(streamStatsShown.value ? 'Hide stream stats' : 'Show stream stats')),
      const PopupMenuDivider(),
      PopupMenuItem<String>(
        enabled: false,
        height: 32,
        child: FutureBuilder<String?>(
          future: voice.streamOneCopy(id),
          builder: (context, oneCopy) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Watch in', style: TextStyle(fontWeight: FontWeight.w600, color: Colors.white)),
              if (oneCopy.data != null)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: SizedBox(
                    width: 240,
                    child: Text(oneCopy.data!, style: const TextStyle(color: mutedText, fontSize: 12)),
                  ),
                ),
            ],
          ),
        ),
      ),
      for (final view in StreamView.values)
        PopupMenuItem(
          value: 'view:${view.name}',
          child: Row(
            children: [
              SizedBox(
                width: 28,
                child: voice.streamViewOf(id) == view ? const Icon(Icons.check_rounded, size: 18) : null,
              ),
              Text(view.label),
              const SizedBox(width: 10),
              Flexible(
                child: Text(
                  view.note,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: mutedText, fontSize: 12),
                ),
              ),
            ],
          ),
        ),
    ],
  );
  if (picked != null && picked.startsWith('view:')) {
    voice.setStreamView(id, StreamView.values.byName(picked.substring(5)));
  }
  if (picked == 'mute') voice.setStreamMuted(id, !voice.streamMuted(id));
  if (picked == 'stats') streamStatsShown.value = !streamStatsShown.value;
  if (picked == 'reset') {
    voice.setStreamMuted(id, false);
    voice.setStreamVolume(id, 1);
  }
}

/// A video from the call (a shared screen, or someone's camera) filling the window; closes with the button, Escape,
/// or once [stillShown] says it has ended. [mirror] for your own camera, shown as in a mirror.
void openVideo(
  BuildContext context,
  VoiceController voice,
  VideoTrack track,
  String title, {
  required bool Function() stillShown,
  bool mirror = false,
  SharedScreen? stream,
}) => unawaited(
  Navigator.push(
    context,
    MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => _TrueFullScreen(
        child: _FullScreen(voice, track, title, stillShown: stillShown, mirror: mirror, stream: stream),
      ),
    ),
  ),
);

/// While it's shown, the app is truly full screen: the Windows window covers the whole monitor (taskbar included),
/// the website asks the browser for full screen, and phones hide their status and navigation bars.
class _TrueFullScreen extends StatefulWidget {
  const _TrueFullScreen({required this.child});
  final Widget child;

  @override
  State<_TrueFullScreen> createState() => _TrueFullScreenState();
}

class _TrueFullScreenState extends State<_TrueFullScreen> {
  static bool get _phone =>
      !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);

  @override
  void initState() {
    super.initState();
    _set(true);
  }

  @override
  void dispose() {
    _set(false);
    super.dispose();
  }

  void _set(bool on) {
    if (kIsWeb) {
      setPageFullScreen(on);
    } else if (Desktop.available) {
      unawaited(Desktop.fullScreen(on));
    } else if (_phone) {
      unawaited(
        on
            ? SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky)
            : SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge),
      );
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Someone's shared screen at the copy picked under "Watch in" (Full, 720p, 360p) however small it's shown. The voice
/// service sends the copy that fits the size the picture takes on screen (adaptive stream), which a picked quality
/// could only lower: here the renderer is laid out at the stream's full size and scaled down to fit, so the size asked
/// for is always the full one and the picked quality decides. With Auto (or [userId] null: your own screen, a camera)
/// it stays as it was.
class AtChosenCopy extends StatelessWidget {
  const AtChosenCopy(this.voice, this.userId, this.child, {super.key});
  final VoiceController voice;
  final String? userId;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final id = userId;
    if (id == null) return child;
    return ListenableBuilder(
      listenable: voice,
      builder: (context, _) {
        if (!voice.streamViewOf(id).fixed) return child;
        final size = voice.streamSize(id);
        return FittedBox(
          fit: BoxFit.contain,
          child: SizedBox(
            width: (size?.width ?? 2560).toDouble(),
            height: (size?.height ?? 1440).toDouble(),
            child: child,
          ),
        );
      },
    );
  }
}

class _FullScreen extends StatelessWidget {
  const _FullScreen(this.voice, this.track, this.title, {required this.stillShown, this.mirror = false, this.stream});
  final VoiceController voice;
  final VideoTrack track;
  final String title;
  final bool Function() stillShown;
  final bool mirror;
  /// Someone else's shared screen: right-click (or press and hold) for its sound.
  final SharedScreen? stream;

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

  Widget _view(BuildContext context) => ScreensOnView(child: SnowShield(child: CallbackShortcuts(
    bindings: {const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.maybePop(context)},
    child: Focus(
      autofocus: true,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: CallDock(
          voice,
          title: title,
          stream: stream,
          chat: true,
          child: Stack(
            children: [
              Positioned.fill(
                child: GestureDetector(
                  onSecondaryTapUp: stream == null ? null : (d) => showStreamMenu(context, voice, stream!, d.globalPosition),
                  onLongPressStart: stream == null ? null : (d) => showStreamMenu(context, voice, stream!, d.globalPosition),
                  child: InteractiveViewer(
                    minScale: 1,
                    maxScale: 5,
                    child: AtChosenCopy(
                      voice,
                      stream == null || stream!.isYou ? null : stream!.id,
                      VideoTrackRenderer(
                        track,
                        fit: VideoViewFit.contain,
                        mirrorMode: mirror ? VideoViewMirrorMode.mirror : VideoViewMirrorMode.off,
                      ),
                    ),
                  ),
                ),
              ),
              if (stream != null)
                Positioned(left: 12, top: 68, child: SafeArea(child: StreamStatsBox(voice, track))),
            ],
          ),
        ),
      ),
    ),
  )));
}

/// Where the call's buttons sit on a stream watched full screen (Settings → Watching streams): a bar on the right
/// or a dock at the bottom centre, both with the stream's sound and closing it. Kept on this device only.
enum FullScreenControlsSide { right, bottom }

class FullScreenControls {
  FullScreenControls._();
  static const _key = 'fullScreenControls';
  static SharedPreferences? _prefs;
  static final side = ValueNotifier(FullScreenControlsSide.right);

  /// Reads the saved choice; once, at start.
  static void init(SharedPreferences prefs) {
    _prefs = prefs;
    side.value = prefs.getString(_key) == 'bottom' ? FullScreenControlsSide.bottom : FullScreenControlsSide.right;
  }

  static void set(FullScreenControlsSide value) {
    side.value = value;
    unawaited(_prefs?.setString(_key, value.name));
  }
}

/// The call's buttons on a stream watched full screen (and on one filling a DM's call panel), on the side picked in
/// [FullScreenControls]: shown when the page
/// opens, they slide away after a moment and come back while the mouse is near that edge (or on a touch), and stay
/// while the mouse is on them. Both have the same parts: Close, (in a call panel) full screen, who's streaming, the
/// stream's sound and the call's buttons; the dock at the bottom is the bar on the right laid on its side, with Close
/// and full screen at its right end.
class CallDock extends StatefulWidget {
  const CallDock(
    this.voice, {
    super.key,
    required this.title,
    required this.stream,
    required this.child,
    this.onClose,
    this.closeLabel = 'Close full screen',
    this.closeIcon = Icons.close_rounded,
    this.onFullScreen,
    this.chat = false,
  });
  final VoiceController voice;
  /// A chat button that opens your DMs in a panel beside the stream (on a stream watched full screen; a DM's call
  /// panel has its chat beside it already).
  final bool chat;
  final String title;
  /// The bar's close button (none: it closes the page it's on).
  final VoidCallback? onClose;
  final String closeLabel;
  final IconData closeIcon;
  /// A full screen button in the bar (a stream filling a DM's call panel); none on a stream that is full screen.
  final VoidCallback? onFullScreen;
  /// Someone else's shared screen (its sound in the bar); null for a camera or your own stream.
  final SharedScreen? stream;
  final Widget child;

  @override
  State<CallDock> createState() => _CallDockState();
}

class _CallDockState extends State<CallDock> {
  static const _hideAfter = Duration(milliseconds: 500);
  /// How near the edge (in logical pixels) the mouse brings the controls back.
  static const _edgeZone = 90.0;

  bool _shown = true;
  bool _onDock = false;
  Timer? _hide;
  /// The DMs panel beside the stream is open, and the conversation open in it (none: the list).
  bool _chatOpen = false;
  /// Shrunk to a small pill in its corner (tap it to bring the box back).
  bool _chatSmall = false;
  /// Where you dragged the box (or its pill): its top-left corner. None: its corner away from the bar. Kept while this
  /// stream is open.
  Offset? _chatAt;
  /// Where it is on screen now (kept inside the stream); dragging moves it from there.
  Offset _chatShownAt = Offset.zero;

  void _dragChat(DragUpdateDetails d) =>
      // Every move adds up, also several before the next frame (else the box falls behind the mouse).
      setState(() => _chatAt = _chatShownAt += d.delta);
  DmChat? _dm;
  /// The Servers tab, the server picked there (its channels listed) and the channel open from it.
  bool _servers = false;
  String? _serverId;
  String? _channelId;

  @override
  void initState() {
    super.initState();
    _hideLater();
  }

  @override
  void dispose() {
    _hide?.cancel();
    super.dispose();
  }

  void _hideLater() {
    _hide?.cancel();
    if (_onDock) return;
    _hide = Timer(_hideAfter, () {
      if (mounted && !_onDock) setState(() => _shown = false);
    });
  }

  void _show() {
    if (!_shown) setState(() => _shown = true);
    _hideLater();
  }

  // Slides out by [away] (to the right or down) and fades, and can't be clicked while away.
  Widget _sliding(Offset away, Widget child) => IgnorePointer(
    ignoring: !_shown,
    child: AnimatedSlide(
      offset: _shown ? Offset.zero : away,
      duration: const Duration(milliseconds: 120),
      curve: Curves.easeOutCubic,
      child: AnimatedOpacity(
        opacity: _shown ? 1 : 0,
        duration: const Duration(milliseconds: 120),
        child: MouseRegion(
          onEnter: (_) {
            _onDock = true;
            _show();
          },
          onExit: (_) {
            _onDock = false;
            _hideLater();
          },
          child: child,
        ),
      ),
    ),
  );

  static final _panel = BoxDecoration(
    color: const Color(0xD1111215),
    border: Border.all(color: Colors.white.withValues(alpha: .08)),
    borderRadius: BorderRadius.circular(28),
  );

  // A line between the bar's parts: across the bar on the right, upright in the dock at the bottom.
  Widget _divider({bool upright = false}) => Container(
    width: upright ? 1 : 48,
    height: upright ? 40 : 1,
    margin: upright ? const EdgeInsets.symmetric(horizontal: 14) : const EdgeInsets.symmetric(vertical: 10),
    color: Colors.white.withValues(alpha: .1),
  );

  // One of the bar's own buttons (Close, full screen): round like the call's, the same on the right and at the bottom.
  Widget _barButton(IconData icon, String label, VoidCallback onTap) => Tooltip(
    message: label,
    child: Material(
      color: cardColor,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Padding(padding: const EdgeInsets.all(16), child: Icon(icon, size: 26, color: Colors.white)),
      ),
    ),
  );

  // Opens or closes your DMs beside the stream; its badge counts the messages you haven't read.
  Widget _chatButton(BuildContext context) {
    final state = AppScope.of(context);
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final unread = state.dmUnread;
        return Badge(
          isLabelVisible: unread > 0 && (!_chatOpen || _chatSmall),
          label: Text(unread > 99 ? '99+' : '$unread'),
          backgroundColor: danger,
          textColor: Colors.white,
          offset: const Offset(-2, 2),
          child: Tooltip(
            message: _chatOpen && !_chatSmall ? 'Close messages' : 'Messages',
            child: Material(
              color: _chatOpen && !_chatSmall ? Colors.white : cardColor,
              shape: const CircleBorder(),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: () => setState(() {
                  // Shrunk: brings the box back; otherwise opens or closes it.
                  if (_chatOpen && _chatSmall) {
                    _chatSmall = false;
                  } else {
                    _chatOpen = !_chatOpen;
                    _chatSmall = false;
                  }
                }),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Icon(
                    Icons.chat_bubble_rounded,
                    size: 26,
                    color: _chatOpen && !_chatSmall ? Colors.black : Colors.white,
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  // Your DMs in a small box shaped like a phone, in a corner over the stream: your conversations, and one opened in
  // it (Back to the list). Opening one opens it in the app too, so it's there once full screen closes. Minimize
  // shrinks it to a pill (who you're texting, and unread messages); tapping that brings the box back.
  Widget _chatBox(BuildContext context, Size box) {
    final state = AppScope.of(context);
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): () => setState(() => _chatSmall = true)},
      child: ListenableBuilder(
        listenable: state,
        builder: (context, _) {
          final chat = state.chat;
          final dm = _dm;
          // A DM, or a server's text channel, open in the box (while it's still the one open in the app).
          final dmChat = dm != null && chat != null && chat.channelId == dm.channelId ? chat : null;
          final channelChat = dmChat == null && _channelId != null && chat?.channelId == _channelId ? chat : null;
          final group = state.group?.id == _serverId ? state.group : null;
          final channel = channelChat == null ? null : group?.channels.where((c) => c.id == _channelId).firstOrNull;
          final pickingChannel = dmChat == null && channelChat == null && _servers && _serverId != null;
          if (_chatSmall) {
            return _chatPill(
              state,
              dmChat != null
                  ? DmAvatar(dm!, myId: state.user?.id ?? '', size: 28)
                  : channelChat != null && group != null
                  ? ServerAvatar(group.id, group.name, icon: group.icon, size: 28)
                  : null,
              dmChat != null
                  ? dm!.title
                  : channelChat != null
                  ? '#${channel?.name ?? channelChat.channelName}'
                  : _servers
                  ? 'Servers'
                  : 'Messages',
            );
          }
          // The top bar: Back and what's open, or the tabs; then Minimize and Close.
          final List<Widget> top;
          if (dmChat != null) {
            top = [
              IconButton(
                tooltip: 'All messages',
                icon: const Icon(Icons.arrow_back_rounded),
                onPressed: () => setState(() => _dm = null),
              ),
              DmAvatar(dm!, myId: state.user?.id ?? '', size: 28),
              const SizedBox(width: 8),
              Expanded(child: _boxTitle(dm.title)),
            ];
          } else if (channelChat != null || pickingChannel) {
            top = [
              IconButton(
                tooltip: channelChat != null ? 'All channels' : 'All servers',
                icon: const Icon(Icons.arrow_back_rounded),
                onPressed: () => setState(() => channelChat != null ? _channelId = null : _serverId = null),
              ),
              if (group != null) ...[
                ServerAvatar(group.id, group.name, icon: group.icon, size: 28),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: _boxTitle(
                  channelChat != null ? '#${channel?.name ?? channelChat.channelName}' : (group?.name ?? 'Loading…'),
                ),
              ),
            ];
          } else {
            top = [
              const SizedBox(width: 8),
              _tab('Messages', !_servers, () => setState(() => _servers = false)),
              _tab('Servers', _servers, () => setState(() => _servers = true)),
              const Spacer(),
              if (!_servers)
                IconButton(
                  tooltip: 'New message or group chat',
                  icon: const Icon(Icons.edit_square, size: 20),
                  onPressed: () => newMessage(context, state),
                ),
            ];
          }
          final Widget body;
          if (dmChat != null) {
            body = ChatView(state, dmChat, showHeader: false, showCall: false, key: ObjectKey(dmChat));
          } else if (channelChat != null) {
            body = ChatView(state, channelChat, showHeader: false, showCall: false, key: ObjectKey(channelChat));
          } else if (pickingChannel) {
            body = group == null
                ? const Center(child: CircularProgressIndicator())
                : ListView(
                    padding: const EdgeInsets.all(8),
                    children: [
                      for (final c in group.channels)
                        _boxRow(
                          leading: Icon(channelIcon(c), color: mutedText, size: 20),
                          title: c.name,
                          unread: c.mentions > 0 ? c.mentions : 0,
                          bold: c.unread > 0,
                          onTap: () {
                            state.openChannel(c);
                            setState(() => _channelId = c.id);
                          },
                        ),
                    ],
                  );
          } else if (_servers) {
            body = state.groups.isEmpty
                ? const Center(
                    child: Text("You're not in any servers yet.", style: TextStyle(color: mutedText)),
                  )
                : ListView(
                    padding: const EdgeInsets.all(8),
                    children: [
                      for (final g in state.groups)
                        _boxRow(
                          leading: ServerAvatar(g.id, g.name, icon: g.icon, size: 34),
                          title: g.name,
                          unread: g.mentions,
                          bold: g.unread,
                          onTap: () {
                            setState(() {
                              _serverId = g.id;
                              _channelId = null;
                            });
                            unawaited(state.openGroup(g.id).catchError((Object _) {}));
                          },
                        ),
                    ],
                  );
          } else {
            body = DmList(
              state,
              showHeader: false,
              onOpen: (dm) {
                state.openDmChat(dm);
                setState(() => _dm = dm);
              },
            );
          }
          return Container(
            width: box.width,
            height: box.height,
            decoration: BoxDecoration(
              color: const Color(0xF0111215),
              border: Border.all(color: Colors.white.withValues(alpha: .12), width: 1.5),
              borderRadius: BorderRadius.circular(28),
              boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 24, offset: Offset(0, 8))],
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Its top bar moves the box around the stream.
                MouseRegion(
                  cursor: SystemMouseCursors.move,
                  child: GestureDetector(
                    onPanUpdate: _dragChat,
                    child: Container(
                      height: 56,
                      padding: const EdgeInsets.only(left: 6, right: 4, top: 4),
                      decoration: BoxDecoration(
                        border: Border(bottom: BorderSide(color: Colors.white.withValues(alpha: .08))),
                      ),
                      child: Row(
                        children: [
                          ...top,
                          IconButton(
                            tooltip: 'Minimize',
                            icon: const Icon(Icons.minimize_rounded),
                            onPressed: () => setState(() => _chatSmall = true),
                          ),
                          IconButton(
                            tooltip: 'Close',
                            icon: const Icon(Icons.close_rounded),
                            onPressed: () => setState(() => _chatOpen = false),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                Expanded(child: body),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _boxTitle(String text) =>
      Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700));

  // Messages or Servers at the top of the box.
  Widget _tab(String label, bool on, VoidCallback onTap) => Padding(
    padding: const EdgeInsets.only(right: 4),
    child: Material(
      color: on ? cardColor : Colors.transparent,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Text(
            label,
            style: TextStyle(fontWeight: FontWeight.w700, color: on ? Colors.white : mutedText),
          ),
        ),
      ),
    ),
  );

  // A server or channel in the box's lists: its picture or sign, name (bold while unread) and @mentions.
  Widget _boxRow({
    required Widget leading,
    required String title,
    required int unread,
    required bool bold,
    required VoidCallback onTap,
  }) => Material(
    color: Colors.transparent,
    borderRadius: BorderRadius.circular(8),
    child: InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
        child: Row(
          children: [
            leading,
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
                  color: bold ? Colors.white : mutedText,
                ),
              ),
            ),
            if (unread > 0)
              Badge(label: Text(unread > 99 ? '99+' : '$unread'), backgroundColor: danger, textColor: Colors.white),
          ],
        ),
      ),
    ),
  );

  // The chat box minimized: what's open in it (or Messages, Servers), and how many DMs you haven't read.
  Widget _chatPill(AppState state, Widget? picture, String title) {
    final unread = state.dmUnread;
    // Dragged, it moves (with the box it opens into); tapped, it opens.
    return GestureDetector(
      onPanUpdate: _dragChat,
      child: Material(
        color: const Color(0xF0111215),
        shape: StadiumBorder(side: BorderSide(color: Colors.white.withValues(alpha: .12), width: 1.5)),
        elevation: 6,
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: () => setState(() => _chatSmall = false),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 4, 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                picture ?? const Padding(padding: EdgeInsets.all(4), child: Icon(Icons.chat_bubble_rounded, size: 20)),
                const SizedBox(width: 8),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 180),
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                if (unread > 0) ...[
                  const SizedBox(width: 8),
                  Badge(label: Text(unread > 99 ? '99+' : '$unread'), backgroundColor: danger, textColor: Colors.white),
                ],
                IconButton(
                  tooltip: 'Close',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.close_rounded, size: 18),
                  onPressed: () => setState(() => _chatOpen = false),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // The chat box where it goes: where you dragged it (it moves with the mouse, its size stays), or its corner; kept
  // wholly on the stream. Minimized, its pill sits where the box's bottom was, so it opens back into the same place.
  Widget _placedChatBox(BuildContext context, FullScreenControlsSide side, BoxConstraints size) {
    final width = size.maxWidth < 470 ? size.maxWidth - 24 : 420.0;
    final height = math.min(size.maxHeight, (size.maxHeight - 40).clamp(200.0, 640.0));
    final low = side == FullScreenControlsSide.bottom && size.maxWidth < 1400 ? 120.0 : 20.0;
    final wanted =
        _chatAt ??
        Offset(
          side == FullScreenControlsSide.right ? 20 : size.maxWidth - 20 - width,
          size.maxHeight - low - height,
        );
    final at = Offset(
      wanted.dx.clamp(0.0, math.max(0.0, size.maxWidth - width)),
      wanted.dy.clamp(0.0, math.max(0.0, size.maxHeight - height)),
    );
    _chatShownAt = at;
    // It grows out of (and shrinks back into) its bottom corner nearer the edge, fading: when it opens or closes, and
    // between the box and its pill. Where nothing is drawn, clicks go through to the stream.
    final corner = at.dx + width / 2 > size.maxWidth / 2 ? Alignment.bottomRight : Alignment.bottomLeft;
    final pillCorner = Alignment(-1, corner.y); // the pill sits at the box's bottom left
    return Positioned(
      left: at.dx,
      top: at.dy,
      width: width,
      height: height,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 240),
        reverseDuration: const Duration(milliseconds: 160),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        layoutBuilder: (current, previous) =>
            Stack(alignment: Alignment.bottomLeft, children: [...previous, ?current]),
        transitionBuilder: (child, animation) => FadeTransition(
          opacity: animation,
          child: ScaleTransition(
            scale: Tween(begin: .82, end: 1.0).animate(animation),
            alignment: child.key == const ValueKey('pill') ? pillCorner : corner,
            child: child,
          ),
        ),
        child: !_chatOpen
            ? const SizedBox.shrink(key: ValueKey('closed'))
            : KeyedSubtree(
                key: ValueKey(_chatSmall ? 'pill' : 'box'),
                child: _chatBox(context, Size(width, height)),
              ),
      ),
    );
  }

  // Who's streaming (picture, name, LIVE), or the page's title for a camera or your own stream: under each other in
  // the bar on the right, beside each other in the dock at the bottom.
  Widget _who({required bool vertical}) {
    final stream = widget.stream;
    final name = Text(
      stream == null ? widget.title : shownName(stream.name),
      textAlign: vertical ? TextAlign.center : TextAlign.start,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
    );
    return Tooltip(
      message: widget.title,
      child: vertical
          ? Column(
              children: [
                if (stream != null) Avatar(stream.name, size: 40),
                const SizedBox(height: 4),
                SizedBox(width: 76, child: name),
                if (stream != null) ...[const SizedBox(height: 4), const LiveBadge(small: true)],
              ],
            )
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (stream != null) ...[Avatar(stream.name, size: 40), const SizedBox(width: 8)],
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 96),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      name,
                      if (stream != null) ...[const SizedBox(height: 4), const LiveBadge(small: true)],
                    ],
                  ),
                ),
              ],
            ),
    );
  }

  // The stream's sound: how loud (in words), the slider and the mute button.
  Widget _volumeText(bool muted, double volume) =>
      Text(muted ? 'Muted' : '${(volume * 100).round()}%', style: const TextStyle(fontSize: 11, color: mutedText));

  Widget _volumeSlider(SharedScreen stream, bool muted, double volume) => SmoothVolumeSlider(
    value: muted ? 0 : volume,
    max: maxPersonVolume,
    onChanged: (v) {
      if (muted && v > 0) widget.voice.setStreamMuted(stream.id, false);
      widget.voice.setStreamVolume(stream.id, v);
    },
  );

  Widget _muteButton(SharedScreen stream, bool muted, double volume) => IconButton(
    tooltip: muted ? 'Unmute stream' : 'Mute stream',
    icon: Icon(
      muted || volume == 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded,
      color: muted ? danger : Colors.white,
    ),
    onPressed: () => widget.voice.setStreamMuted(stream.id, !muted),
  );

  // The bar on the right: Close, full screen (in a call panel), who's streaming, the stream's sound, then the call's
  // buttons.
  Widget _rightBar(BuildContext context) {
    final voice = widget.voice;
    final stream = widget.stream;
    return Container(
      width: 84,
      padding: const EdgeInsets.symmetric(vertical: 14),
      decoration: _panel,
      child: ListenableBuilder(
        listenable: voice,
        builder: (context, _) {
          final muted = stream != null && voice.streamMuted(stream.id);
          final volume = stream == null ? 1.0 : voice.streamVolumeOf(stream.id);
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _barButton(widget.closeIcon, widget.closeLabel, widget.onClose ?? () => Navigator.maybePop(context)),
              if (widget.chat) ...[const SizedBox(height: 10), _chatButton(context)],
              if (widget.onFullScreen != null) ...[
                const SizedBox(height: 10),
                _barButton(Icons.fullscreen_rounded, 'Full screen', widget.onFullScreen!),
              ],
              const SizedBox(height: 10),
              _who(vertical: true),
              if (stream != null) ...[
                _divider(),
                _volumeText(muted, volume),
                SizedBox(
                  height: 110,
                  child: RotatedBox(quarterTurns: 3, child: _volumeSlider(stream, muted, volume)),
                ),
                _muteButton(stream, muted, volume),
              ],
              _divider(),
              CallControls(voice, vertical: true),
            ],
          );
        },
      ),
    );
  }

  // The dock at the bottom: the bar on the right laid on its side, with the same parts; Close and full screen come
  // last, at the far right.
  Widget _bottomDock(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 20),
    child: Container(
      // The same shape as the bar on the right: as tall as that one is wide, with its corners.
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      decoration: _panel,
      // Smaller in a narrow window rather than running off it.
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: ListenableBuilder(
          listenable: widget.voice,
          builder: (context, _) {
            final voice = widget.voice;
            final stream = widget.stream;
            final muted = stream != null && voice.streamMuted(stream.id);
            final volume = stream == null ? 1.0 : voice.streamVolumeOf(stream.id);
            return Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _who(vertical: false),
                if (stream != null) ...[
                  _divider(upright: true),
                  _muteButton(stream, muted, volume),
                  SizedBox(width: 130, child: _volumeSlider(stream, muted, volume)),
                  SizedBox(width: 40, child: _volumeText(muted, volume)),
                ],
                _divider(upright: true),
                CallControls(voice),
                // Messages, Close (back to the call panel) and full screen at the far right.
                _divider(upright: true),
                if (widget.chat) ...[_chatButton(context), const SizedBox(width: 16)],
                _barButton(widget.closeIcon, widget.closeLabel, widget.onClose ?? () => Navigator.maybePop(context)),
                if (widget.onFullScreen != null) ...[
                  const SizedBox(width: 16),
                  _barButton(Icons.fullscreen_rounded, 'Full screen', widget.onFullScreen!),
                ],
              ],
            );
          },
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: FullScreenControls.side,
    builder: (context, side, _) => LayoutBuilder(
      builder: (context, size) => MouseRegion(
        onHover: (e) {
          final near = side == FullScreenControlsSide.right
              ? e.localPosition.dx > size.maxWidth - _edgeZone
              : e.localPosition.dy > size.maxHeight - _edgeZone;
          if (near) _show();
        },
        child: Listener(
          // Touch: any touch brings them back for a moment.
          onPointerDown: (e) {
            if (e.kind == PointerDeviceKind.touch) _show();
          },
          // Clipped, so the controls sliding away stay inside the call's border (they slid over the message box).
          child: ClipRect(
            child: Stack(
              children: [
                Positioned.fill(child: widget.child),
                // Your DMs in a box like a phone's, at first in the bottom corner away from the bar: bottom left
                // when the bar is on the right, bottom right beside the dock (above it in a narrow window).
                // Dragged by its top bar (or its pill), it stays where you put it, kept inside the stream.
                if (widget.chat) _placedChatBox(context, side, size),
                if (side == FullScreenControlsSide.right)
                  Positioned(
                    right: 20,
                    top: 0,
                    bottom: 0,
                    child: SafeArea(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        child: Center(
                          // Smaller in a short window rather than running off it.
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: _sliding(const Offset(1.4, 0), _rightBar(context)),
                          ),
                        ),
                      ),
                    ),
                  )
                else
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: SafeArea(child: Center(child: _sliding(const Offset(0, 1.6), _bottomDock(context)))),
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// How many places show the screens you watch right now (the call, a DM's call, a screen full size). The mini player
/// (mini_player.dart) only shows while there are none.
final screensOnView = ValueNotifier<int>(0);

/// Counts [child] in [screensOnView] while its page is on view: not while another page covers it (a dialog doesn't).
class ScreensOnView extends StatefulWidget {
  const ScreensOnView({super.key, required this.child});
  final Widget child;

  /// Whether a page fully covers this one (a stream opened full screen): its streams and cameras then let go of their
  /// pictures, so the same stream isn't drawn twice (each copy holds its own frames, tens of MB at 1440p).
  static bool hidden(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_Hidden>()?.notifier?.value ?? false;

  @override
  State<ScreensOnView> createState() => _ScreensOnViewState();
}

class _ScreensOnViewState extends State<ScreensOnView> {
  // Moves away from dismissed once a page is opened on top of this one (dialogs leave it be).
  Animation<double>? _covered;
  bool _counted = false;
  final _hidden = ValueNotifier(false);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final covered = ModalRoute.of(context)?.secondaryAnimation;
    if (!identical(covered, _covered)) {
      _covered?.removeStatusListener(_update);
      _covered = covered?..addStatusListener(_update);
    }
    _update();
  }

  void _update([AnimationStatus? _]) {
    _count(mounted && (_covered?.isDismissed ?? true));
    // Only once fully covered, and back as soon as the page on top starts going.
    if (mounted) _hidden.value = _covered?.isCompleted ?? false;
  }

  // After the frame: the mini player rebuilds when the count changes, which can't happen mid-build.
  void _count(bool on) {
    if (on == _counted) return;
    _counted = on;
    WidgetsBinding.instance.addPostFrameCallback((_) => screensOnView.value += on ? 1 : -1);
  }

  @override
  void dispose() {
    _covered?.removeStatusListener(_update);
    _count(false);
    _hidden.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _Hidden(notifier: _hidden, child: widget.child);
}

class _Hidden extends InheritedNotifier<ValueNotifier<bool>> {
  const _Hidden({required super.notifier, required super.child});
}

/// A volume slider that follows the mouse smoothly: the thumb moves at once, while the new volume goes to the call at
/// most every [_every] (each change re-applies the audio and rebuilds the call), and once more when let go.
class SmoothVolumeSlider extends StatefulWidget {
  const SmoothVolumeSlider({super.key, required this.value, required this.max, required this.onChanged});
  final double value;
  final double max;
  final ValueChanged<double> onChanged;

  @override
  State<SmoothVolumeSlider> createState() => _SmoothVolumeSliderState();
}

class _SmoothVolumeSliderState extends State<SmoothVolumeSlider> {
  static const _every = Duration(milliseconds: 40);
  double? _dragging;
  double? _pending;
  Timer? _send;

  @override
  void dispose() {
    _send?.cancel();
    super.dispose();
  }

  void _flush() {
    final v = _pending;
    _pending = null;
    if (v != null) widget.onChanged(v);
  }

  void _changed(double v) {
    setState(() => _dragging = v);
    _pending = v;
    if (_send?.isActive ?? false) return;
    _flush();
    _send = Timer(_every, _flush);
  }

  void _ended(double v) {
    _send?.cancel();
    _pending = v;
    _flush();
    setState(() => _dragging = null);
  }

  @override
  Widget build(BuildContext context) => Slider(
    value: (_dragging ?? widget.value).clamp(0, widget.max).toDouble(),
    max: widget.max,
    onChanged: _changed,
    onChangeEnd: _ended,
  );
}
