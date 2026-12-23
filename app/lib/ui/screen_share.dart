// Sharing your screen in a call, and watching the screens others share: the button, the shared screens, and a
// full-screen view (zoom with the mouse wheel or by pinching).
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show DesktopCapturerSource, SourceType, desktopCapturer;
import 'package:livekit_client/livekit_client.dart'
    show AdaptiveStreamPixelDensity, MediaDevice, TrackSource, VideoRenderMode, VideoTrack, VideoTrackRenderer, VideoViewFit, VideoViewMirrorMode;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api.dart' show shownName;
import '../audio_mode.dart' show isIOS, onPhone;
import '../desktop.dart';
import '../hevc_extension.dart';
import '../l10n/language.dart';
import '../main.dart' show AppScope;
import '../memory_trim.dart';
import '../page_title.dart' show setPageFullScreen;
import '../screen_playback.dart';
import '../stream_out.dart';
import '../track_volume.dart' show maxStreamVolume;
import '../visible_timer.dart';
import '../voice.dart';
import '../voice_library.dart';
import 'camera.dart' show SeenCamera;
import 'pc_pip.dart';
import 'phone_chat_box.dart';
import 'snowfall.dart' show SnowShield;
import 'stream_stats.dart';
import 'theme.dart';
import 'window_active.dart' show windowShown;
import 'voice_view.dart' show CallControls, StreamHealthRow;

/// Starts sharing, after choosing what and how in [GoLiveDialog]. While you're live it opens [showLiveMenu] above the
/// button ([context] is the button's own): stop, or change what you share and how. On phones, where the system
/// chooses what's shared, it stops straight away.
Future<void> toggleScreenShare(BuildContext context, VoiceController voice) async {
  if (voice.sharingScreen) {
    if (!VoiceController.choosesWhatToShare) return voice.setScreenShare(false);
    return showLiveMenu(context, voice);
  }
  // The phone records the screen for one thing at a time: not while it streams to Twitch or YouTube.
  if (StreamOut.instance.on) {
    showMessage(context, 'Stop the current capture before sharing your screen.');
    return;
  }
  // The iPhone: the system's "Start Broadcast" sheet.
  if (!VoiceController.choosesWhatToShare) return voice.setScreenShare(true);
  await chooseAndShare(context, voice);
}

/// The menu on the streaming button while you're live, opening upwards from the button ([context] is the
/// button's): stop streaming, or change the stream's settings ([GoLiveDialog], open on what you share now).
Future<void> showLiveMenu(BuildContext context, VoiceController voice) async {
  final session = voice.shareSession;
  final picked = await pickFromLiveMenu(context);
  if (!context.mounted || session != voice.shareSession) return;
  if (picked == 'stop') return voice.setScreenShare(false);
  if (picked == 'settings') await chooseAndShare(context, voice);
}

/// [showLiveMenu]'s menu itself: 'stop', 'settings', or null when it's closed without picking.
@visibleForTesting
Future<String?> pickFromLiveMenu(BuildContext context) {
  final button = context.findRenderObject()! as RenderBox;
  final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
  final at = button.localToGlobal(Offset.zero, ancestor: overlay) & button.size;
  // Two rows and the menu's own padding (8 above and below), with a little room to the button. Too close to the
  // top of the window for that: below the button instead.
  const height = 2 * kMinInteractiveDimension + 16, room = 6.0;
  final top = at.top - height - room >= 8 ? at.top - height - room : at.bottom + room;
  PopupMenuItem<String> item(String value, IconData icon, String label, {Color? color}) => PopupMenuItem(
    value: value,
    child: Row(
      children: [
        Icon(icon, size: 20, color: color ?? accent),
        const SizedBox(width: 12),
        Flexible(child: Text(label, overflow: TextOverflow.ellipsis, style: TextStyle(color: color))),
      ],
    ),
  );
  return showMenu<String>(
    popUpAnimationStyle: popupMotion(context),
    context: context,
    position: RelativeRect.fromRect(Rect.fromLTWH(at.left, top, at.width, 0), Offset.zero & overlay.size),
    items: [
      item('stop', Icons.stop_screen_share_rounded, 'Stop streaming', color: danger),
      item('settings', Icons.tune_rounded, 'Change streaming settings'),
    ],
  );
}

/// Opens [GoLiveDialog] and goes live with what's chosen. Already live: switches over to it, or, when only the
/// quality changed (the apps, where what you share is known), changes that without sharing again, so viewers keep
/// watching.
Future<void> chooseAndShare(BuildContext context, VoiceController voice) async {
  final state = AppScope.of(context);
  final session = voice.shareSession;
  final source = voice.liveSource;
  bool current() => context.mounted && session == voice.shareSession && source == voice.liveSource;
  unawaited(state.refreshScreenAdmin());
  final choice = await showAppDialog<ShareChoice>(
    context: context,
    builder: (_) => ListenableBuilder(listenable: state, builder: (_, _) => GoLiveDialog(voice)),
  );
  if (choice == null || !current()) return;
  if (choice.sharpen case final on?) await voice.setSharpenScreen(on);
  if (!current()) return;
  final codec = choice.codec;
  final codecChanged = codec != null && codec != voice.screenCodec;
  if (codecChanged) await voice.setScreenCodec(codec);
  if (!current()) return;
  final live = voice.liveSource;
  if (!kIsWeb &&
      !codecChanged &&
      live != null &&
      live.sourceId == choice.sourceId &&
      live.window == choice.window &&
      live.cameraId == choice.cameraId &&
      (choice.sound == null || choice.sound == voice.shareScreenSound)) {
    return voice.setLiveScreenQuality(choice.quality);
  }
  await voice.setScreenShare(
    true,
    sourceId: choice.sourceId,
    window: choice.window,
    cameraId: choice.cameraId,
    label: choice.label,
    quality: choice.quality,
    withSound: choice.sound,
    fresh: true,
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
    this.sharpen,
    this.codec,
  });
  final String? sourceId;
  /// Whether [sourceId] is an app's window (closing the app ends the stream).
  final bool window;
  /// Whether the screen's sound goes too (null for a camera, which has none).
  final bool? sound;
  final bool? sharpen;
  final ScreenCodec? codec;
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
  /// Whether you're live already: the dialog then opens on what you share now, as your stream's settings.
  late final bool _live = widget.voice.sharingScreen;
  late ScreenQuality _picked = _live ? widget.voice.liveScreenQuality : widget.voice.screenQuality;

  /// The chosen window's size, checked when it's picked (see [_checkWindow]).
  ({String id, double short, bool needsAdmin})? _window;

  /// The chosen window's app runs as administrator and this app doesn't: Windows shows nothing of it.
  bool get _windowNeedsAdmin => _kind == _ShareKind.window && _window?.id == _selected && _window?.needsAdmin == true;

  double? get _heightLimit => widget.voice.canUpscaleScreen && _kind != _ShareKind.camera ? null : _screenHeight;

  /// Keep the native size for the explanation even when an admin can upscale.
  double? get _screenHeight => switch (_kind) {
    _ShareKind.screen => VoiceController.biggestScreen,
    _ShareKind.window => _window?.id == _selected ? _window?.short : null,
    _ShareKind.camera => null,
  };

  /// Says when what you share is smaller than the quality, so it goes out at its own size.
  String _sizeNote() {
    final h = _screenHeight;
    if (h == null || h + 8 >= _quality.height) return '';
    if (_heightLimit == null && _quality == ScreenQuality.p1440fps60) {
      return ' Upscaled from ${h.round()}p to 1440p. This uses extra processing.';
    }
    return ' Goes out at ${h.round()}p, the size of ${_kind == _ShareKind.window ? 'this window' : 'your screen'}.';
  }

  int _windowCheck = 0;

  /// Read the chosen window's size. A later selection or tab change
  /// cancels a pending Go live, even if the new tab picks a screen for us.
  Future<bool> _checkWindow() async {
    final id = _selected;
    if (kIsWeb || _kind != _ShareKind.window || id == null) return false;
    final request = _sourceRequest, check = ++_windowCheck;
    final size = await Desktop.windowSize(id);
    if (!mounted ||
        request != _sourceRequest ||
        check != _windowCheck ||
        _kind != _ShareKind.window ||
        id != _selected) {
      return false;
    }
    if (size != null) {
      setState(
        () => _window = (id: id, short: math.min(size.width, size.height).toDouble(), needsAdmin: size.needsAdmin),
      );
    }
    return true;
  }

  ScreenQuality get _quality => VoiceController.fitting(_members1440(context) ? _picked : _below1440(_picked), _heightLimit);
  late bool _sound = widget.voice.shareScreenSound;
  late bool _sharpen = widget.voice.sharpenScreen;
  late ScreenCodec _codec = widget.voice.screenCodec;
  bool get _showCodec => Desktop.available && (_canAv1 || _canH265 || _codec != ScreenCodec.auto);
  bool _supports(ScreenCodec codec) => switch (codec) {
    ScreenCodec.av1 => _canAv1,
    ScreenCodec.h265 => _canH265,
    _ => true,
  };

  bool _canAv1 = false;
  bool _canH265 = false;
  _ShareKind _kind = _ShareKind.screen;
  final _sources = <String, DesktopCapturerSource>{};
  final _previews = <String, Uint8List>{}; // the preview of each as last drawn
  List<MediaDevice>? _cameras;
  String? _selected; // a source id or a camera id, depending on [_kind]
  final _subscriptions = <StreamSubscription<DesktopCapturerSource>>[];
  VisibleTimer? _refresh;
  bool _updatingSources = false;
  int _sourceRequest = 0;
  bool _loadingSources = true;
  bool _loadFailed = false;

  @override
  void initState() {
    super.initState();
    if (!kIsWeb) {
      void changed(DesktopCapturerSource source) {
        _dropOldPreviews();
        if (mounted) setState(() {});
      }

      // The Windows app: once the voice library is there (voice_library.dart; _loadSources starts it).
      VoiceLibrary.whenLoaded(() {
        if (!mounted) return;
        _subscriptions
          ..add(desktopCapturer.onAdded.stream.listen((s) {
            if (_kind != _ShareKind.camera && s.type == _sourceType) changed(_sources[s.id] = s);
          }))
          ..add(desktopCapturer.onRemoved.stream.listen((s) {
            if (_kind == _ShareKind.camera || s.type != _sourceType) return;
            if (_selected == s.id) {
              _selected = null;
              _window = null;
            }
            changed(_sources.remove(s.id) ?? s);
          }))
          ..add(desktopCapturer.onThumbnailChanged.stream.listen(changed))
          ..add(desktopCapturer.onNameChanged.stream.listen(changed));
      });
    }
    // Live already: open on the screen, window or camera you share now.
    if (widget.voice.liveSource case final live?) {
      _kind = live.cameraId != null
          ? _ShareKind.camera
          : live.window
          ? _ShareKind.window
          : _ShareKind.screen;
      _selected = live.cameraId ?? live.sourceId;
    }
    if (_kind == _ShareKind.camera) {
      unawaited(_loadCameras());
    } else if (!kIsWeb) {
      unawaited(_loadSources());
      unawaited(_checkWindow());
    }
    unawaited(() async {
      final h265 = await VoiceController.canShareIn('h265'), av1 = await VoiceController.canShareIn('av1');
      if (!mounted) return;
      setState(() {
        _canH265 = h265;
        _canAv1 = av1 && !VoiceController.codecGone('av1');
      });
    }());
  }

  @override
  void dispose() {
    _refresh?.dispose();
    for (final s in _subscriptions) {
      unawaited(s.cancel());
    }
    _sources.clear();
    _dropOldPreviews();
    super.dispose();
  }

  /// Each new preview is another picture to Flutter's cache. The ones they replace are never shown again, but stayed
  /// in it (after the dialog closed too) and pushed out the pictures of the chats. Those of windows scrolled out of
  /// view stay, so they're there at once on the way back.
  void _dropOldPreviews() {
    _previews.removeWhere((id, old) {
      if (identical(_sources[id]?.thumbnail, old)) return false;
      unawaited(ResizeImage(MemoryImage(old), width: _previewWidth).evict());
      return true;
    });
    for (final s in _sources.values) {
      if (s.thumbnail case final now?) _previews[s.id] = now;
    }
  }

  SourceType get _sourceType => _kind == _ShareKind.window ? SourceType.Window : SourceType.Screen;

  // The previews update every few seconds while the list is open.
  Future<void> _loadSources() async {
    _refresh?.dispose();
    final request = ++_sourceRequest;
    final type = _sourceType;
    try {
      await VoiceLibrary.load();
      if (!mounted || request != _sourceRequest) return;
      final list = await desktopCapturer.getSources(types: [type]);
      // A late answer from the previous tab must not install a second periodic timer.
      if (!mounted || request != _sourceRequest) return;
      setState(() {
        _loadingSources = false;
        _sources
          ..clear()
          ..addEntries(list.where((s) => s.type == type).map((s) => MapEntry(s.id, s)));
        // One screen: picked already. A closed source is never substituted
        // while changing a live stream's settings.
        if (_kind == _ShareKind.screen && _selected == null && _sources.length == 1) _selected = _sources.keys.first;
      });
      _dropOldPreviews();
      _refresh = VisibleTimer(windowShown, const Duration(seconds: 3), () async {
        if (_updatingSources || !mounted || request != _sourceRequest) return;
        _updatingSources = true;
        try {
          await desktopCapturer.updateSources(types: [type]);
        } catch (e) {
          debugPrint('Refreshing screens and windows: $e');
        } finally {
          _updatingSources = false;
        }
      }, refreshOnResume: true);
    } catch (e) {
      debugPrint('Screens and windows: $e');
      _showLoadError(request);
    }
  }

  Future<void> _loadCameras() async {
    final request = ++_sourceRequest;
    try {
      final list = await widget.voice.cameras();
      if (!mounted || request != _sourceRequest || _kind != _ShareKind.camera) return;
      setState(() {
        _cameras = list;
        _loadingSources = false;
        if (list.length == 1) _selected = list.first.deviceId;
      });
    } catch (e) {
      debugPrint('Cameras: $e');
      _showLoadError(request);
    }
  }

  void _showLoadError(int request) {
    if (!mounted || request != _sourceRequest) return;
    setState(() {
      _loadingSources = false;
      _loadFailed = true;
    });
  }

  void _readSelection() {
    _refresh?.dispose();
    setState(() {
      _loadingSources = true;
      _loadFailed = false;
      _cameras = null;
      _sources.clear();
      _selected = null;
      _window = null;
    });
    _dropOldPreviews();
    if (_kind == _ShareKind.camera) {
      unawaited(_loadCameras());
    } else if (!kIsWeb) {
      unawaited(_loadSources());
    }
  }

  void _setKind(_ShareKind kind) {
    if (kind == _kind) return;
    _kind = kind;
    _readSelection();
  }

  ShareChoice? get _choice {
    switch (_kind) {
      case _ShareKind.camera:
        final camera = _cameras?.where((c) => c.deviceId == _selected).firstOrNull;
        if (camera == null) return null;
        return ShareChoice(
          cameraId: camera.deviceId,
          codec: _showCodec ? _codec : null,
          label: camera.label.isEmpty ? 'Camera' : camera.label,
          quality: _quality,
        );
      case _ShareKind.screen:
      case _ShareKind.window:
        if (kIsWeb) return ShareChoice(label: 'your screen', quality: _quality, sound: _sound);
        final source = _sources[_selected];
        if (source == null || source.type != _sourceType) return null;
        return ShareChoice(
          sourceId: source.id,
          window: _kind == _ShareKind.window,
          label: source.name,
          quality: _quality,
          sound: _sound,
          sharpen: Desktop.available ? _sharpen : null,
          codec: _showCodec ? _codec : null,
        );
    }
  }

  Future<void> _goLive() async {
    // A window's size is known before it goes out, so its quality is locked to fit it.
    if (_kind == _ShareKind.window && _window?.id != _selected) {
      if (!await _checkWindow()) return;
      // A window Windows won't let us share (see [_windowNeedsAdmin]): the dialog stays, now saying so. Going live
      // once more tries anyway.
      if (_windowNeedsAdmin) return;
    }
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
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
                Expanded(
                  child: Text(
                    _live ? 'Streaming settings' : 'Go live',
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                  ),
                ),
                IconButton(
                  tooltip: 'Close',
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Expanded(child: LayoutBuilder(builder: _options)),
            const SizedBox(height: 8),
            Wrap(
              alignment: WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
                const SizedBox(width: 8),
                FilledButton.icon(
                  icon: MotionIcon(_live ? Icons.check_rounded : Icons.sensors_rounded),
                  label: Text(_live ? 'Apply' : 'Go live'),
                  onPressed: _choice == null ? null : _goLive,
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );

  // The sources and options scroll together when the window is short.
  // Keep the action buttons visible even with larger Windows text.
  Widget _options(BuildContext context, BoxConstraints size) {
    final narrow = size.maxWidth < 480 * MediaQuery.textScalerOf(context).scale(14) / 14;
    final previewHeight = (size.maxHeight - (_showCodec ? 340 : 260)).clamp(150.0, 300.0);
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (narrow)
            DropdownBox<_ShareKind>(
              value: _kind,
              isExpanded: true,
              items: [
                DropdownMenuItem(value: _ShareKind.screen, child: Text(kIsWeb ? 'Screen or window' : 'Screens')),
                if (!kIsWeb) const DropdownMenuItem(value: _ShareKind.window, child: Text('Windows')),
                const DropdownMenuItem(value: _ShareKind.camera, child: Text('Camera')),
              ],
              onChanged: (kind) {
                if (kind != null) _setKind(kind);
              },
            )
          else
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
          SizedBox(height: previewHeight, child: _what()),
          const SizedBox(height: 16),
          const Text('Quality', style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          if (narrow)
            DropdownBox<ScreenQuality>(
              isExpanded: true,
              value: _quality,
              items: [
                for (final q in ScreenQuality.values)
                  DropdownMenuItem(
                    value: q,
                    enabled: !VoiceController.tallerThan(q, _heightLimit) && !_lockedFor(context, q),
                    child: Text(q.label, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (q) {
                if (q != null) setState(() => _picked = q);
              },
            )
          else
            SegmentedButton<ScreenQuality>(
              showSelectedIcon: false,
              segments: [
                for (final q in ScreenQuality.values)
                  ButtonSegment(
                    value: q,
                    label: Text(q.label),
                    icon: _lockedFor(context, q) ? const Icon(Icons.lock_outline_rounded, size: 16) : null,
                    enabled: !VoiceController.tallerThan(q, _heightLimit) && !_lockedFor(context, q),
                    tooltip: _lockedFor(context, q)
                        ? 'For members (Settings → Shop)'
                        : VoiceController.tallerThan(q, _heightLimit)
                        ? 'Bigger than ${_kind == _ShareKind.window ? 'this window' : 'your screen'}'
                        : null,
                  ),
              ],
              selected: {_quality},
              onSelectionChanged: (picked) => setState(() => _picked = picked.first),
            ),
          const SizedBox(height: 6),
          Text(
            '${_quality.hint(context.l10n)} '
            '${widget.voice.uploadHint(_quality, limit: widget.voice.screenLimitIfLive, strings: context.l10n)}'
            '${_sizeNote()}',
            style: const TextStyle(color: mutedText, fontSize: 12),
          ),
          if (_showCodec) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 12,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Text('Video codec', style: TextStyle(fontWeight: FontWeight.w600)),
                DropdownBox<ScreenCodec>(
                  value: _codec,
                  items: [
                    for (final c in ScreenCodec.values)
                      if (c == _codec || _supports(c))
                        DropdownMenuItem<ScreenCodec>(value: c, enabled: _supports(c), child: Text(c.label)),
                  ],
                  onChanged: (c) {
                    if (c != null) setState(() => _codec = c);
                  },
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              !_supports(_codec)
                  ? 'This codec is unavailable here. Choose Automatic to use the best available format.'
                  : isTestApp && _codec == ScreenCodec.h265
                  ? 'This test build keeps H.265 selected if the encoder fails. Choose Automatic to allow fallback.'
                  : _codec.note,
              style: const TextStyle(color: mutedText, fontSize: 12),
            ),
            for (final failed in VoiceController.codecTrouble.entries)
              if (failed.key != 'h264')
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    VoiceController.codecGone(failed.key)
                        ? '${failed.key == 'av1' ? 'AV1' : 'H.265'} is unavailable on this computer. ${failed.value}'
                        : '${failed.key == 'av1' ? 'AV1' : 'H.265'} didn’t start last time. '
                              'Going live tries it again. ${failed.value}',
                    style: const TextStyle(color: mutedText, fontSize: 12),
                  ),
                ),
          ],
          if (_limitNote() case final note?) ...[
            const SizedBox(height: 6),
            Text(note, style: const TextStyle(color: mutedText, fontSize: 12)),
          ],
          if (_windowNeedsAdmin) ...[
            const SizedBox(height: 6),
            Text(
              'This app runs as administrator, so Windows won’t let $appName share its window. Share your whole '
              'screen instead, or turn on “Run $appName as administrator” in Settings → App settings.',
              style: const TextStyle(color: danger, fontSize: 12),
            ),
          ],
          if (_kind != _ShareKind.camera) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: CheckboxListTile(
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
                ),
                if (Desktop.available && isTestApp)
                  Expanded(
                    child: CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      dense: true,
                      value: _sharpen,
                      onChanged: (on) => setState(() => _sharpen = on ?? false),
                      title: const Text('Sharpen shared screens'),
                      subtitle: const Text('Clearer edges, extra CPU use.', style: TextStyle(color: mutedText, fontSize: 12)),
                    ),
                  ),
              ],
            ),
          ] else
            const SizedBox(height: 16),
        ],
      ),
    );
  }

  Widget _noDevices(String empty) => Center(
    child: SingleChildScrollView(
      primary: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            _loadFailed ? 'Couldn’t load the list of ${_kind == _ShareKind.camera ? 'cameras' : 'screens and windows'}.' : empty,
            style: const TextStyle(color: mutedText),
            textAlign: TextAlign.center,
          ),
          TextButton.icon(
            onPressed: _readSelection,
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Refresh list'),
          ),
        ],
      ),
    ),
  );

  // The list to pick from.
  Widget _what() {
    if (_loadingSources && (!kIsWeb || _kind == _ShareKind.camera)) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_kind == _ShareKind.camera) {
      final cameras = _cameras;
      if (cameras == null || cameras.isEmpty) return _noDevices('No cameras or capture cards found.');
      return ListView(
        primary: false,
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
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Text(
            _live
                ? 'After Apply, your browser asks again which screen, window or tab to share.'
                : 'After Go live, your browser asks which screen, window or tab to share.',
            textAlign: TextAlign.center,
            style: const TextStyle(color: mutedText),
          ),
        ),
      );
    }
    final sources = _sources.values.where((s) => s.type == _sourceType).toList();
    if (sources.isEmpty) {
      return _noDevices(_kind == _ShareKind.window ? 'No windows available to share.' : 'No screens available to share.');
    }
    return GridView.extent(
      primary: false,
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

const _previewWidth = 480;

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
                  // Decoded small: a preview comes as a picture of the whole screen or window, and at full size
                  // each one took as much memory as that screen (30 MB for a wide one), kept after the list closed.
                  ? Image.memory(
                      thumbnail,
                      gaplessPlayback: true,
                      fit: BoxFit.contain,
                      cacheWidth: _previewWidth,
                      filterQuality: FilterQuality.medium,
                    )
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
            child: LayoutBuilder(
              builder: (context, box) {
                final what = [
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
                ];
                final buttons = [
                  TextButton.icon(
                    icon: MotionIcon(voice.watchingOwnScreen ? Icons.visibility_off_rounded : Icons.visibility_rounded, size: 18),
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
                ];
                // On a narrow window or phone the buttons go on their own line: next to the text, Stop would fall off.
                final room = MediaQuery.textScalerOf(context).scale(VoiceController.choosesWhatToShare ? 520 : 300);
                if (box.maxWidth >= room) return Row(children: [...what, ...buttons]);
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(children: what),
                    Wrap(alignment: WrapAlignment.end, crossAxisAlignment: WrapCrossAlignment.center, children: buttons),
                  ],
                );
              },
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

/// Changes the quality of a live share.
class _LiveQualityButton extends StatelessWidget {
  const _LiveQualityButton(this.voice);
  final VoiceController voice;

  @override
  Widget build(BuildContext context) {
    final current = voice.liveScreenQuality;
    final source = voice.canUpscaleScreen && voice.liveSource?.cameraId == null ? null : voice.liveSourceHeight;
    final hint = TextStyle(fontSize: 12, color: Theme.of(context).hintColor);
    Widget check(bool on) => SizedBox(width: 26, child: on ? const Icon(Icons.check_rounded, size: 18) : null);
    return PopupMenuButton<Object>(
      popUpAnimationStyle: popupMotion(context),
      tooltip: 'Stream quality',
      onSelected: (picked) => switch (picked) {
        ScreenQuality q => voice.setLiveScreenQuality(q),
        _ => null,
      },
      itemBuilder: (context) => [
        for (final q in ScreenQuality.values)
          PopupMenuItem<Object>(
            value: q,
            enabled: q == current || (!VoiceController.tallerThan(q, source) && !_lockedFor(context, q)),
            child: Row(
              children: [
                check(q == current),
                Text(q.label),
                const SizedBox(width: 12),
                Text(
                  _lockedFor(context, q)
                      ? 'For members'
                      : VoiceController.tallerThan(q, source)
                      ? 'Bigger than what you share'
                      : 'Up to ${voice.screenLimit.capKbps(q.kbps) ~/ 1000} Mbit/s',
                  style: hint,
                ),
              ],
            ),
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

/// Phones and tablets (the apps, and the website on one): a watched stream's buttons come on a tap and fade after
/// [touchControlsFor], are bigger, and a stream only goes full screen (no filling the call or its panel).
bool get touchStreams =>
    defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS;

/// How long a stream's buttons stay after a tap on a phone before they fade away.
const touchControlsFor = Duration(seconds: 3);

class _ScreenTile extends StatefulWidget {
  const _ScreenTile(this.voice, this.screen, {this.inCallPanel = false, this.docked = false, this.closeInRow = false});
  final VoiceController voice;
  final SharedScreen screen;
  final bool inCallPanel;
  /// Its sound, full screen and "back to the call panel" buttons are in the sliding bar instead (see [SharedScreens]).
  /// Not on phones: there they're always on the stream (and the call's row has none).
  final bool docked;
  final bool closeInRow;

  @override
  State<_ScreenTile> createState() => _ScreenTileState();
}

class _ScreenTileState extends State<_ScreenTile> {
  /// Phones: whether the buttons are shown (a tap brings them for [touchControlsFor]).
  bool _controls = false;
  Timer? _hide;

  @override
  void dispose() {
    _hide?.cancel();
    super.dispose();
  }

  // A tap on the stream shows the buttons for a few seconds, or hides them if they're showing.
  void _tapped() {
    _hide?.cancel();
    setState(() => _controls = !_controls);
    if (_controls) _keep();
  }

  // Keeps them another few seconds (a button was used).
  void _keep() {
    _hide?.cancel();
    _hide = Timer(touchControlsFor, () {
      if (mounted) setState(() => _controls = false);
    });
  }

  // A round button on the stream: bigger on phones, where it's pressed with a finger.
  Widget _button({required String tooltip, required IconData icon, required VoidCallback onPressed}) => IconButton(
    tooltip: tooltip,
    iconSize: touchStreams ? 30 : null,
    padding: touchStreams ? const EdgeInsets.all(12) : null,
    style: IconButton.styleFrom(backgroundColor: Colors.black54),
    icon: MotionIcon(icon, color: Colors.white),
    onPressed: () {
      if (touchStreams) _keep();
      onPressed();
    },
  );

  @override
  // The tile takes the video's own shape (centred in its space), so there are no black bars beside or above it:
  // the renderer sizes itself to the video once it knows its shape (autoCenter off), and the Stack follows it.
  Widget build(BuildContext context) {
    final voice = widget.voice;
    final screen = widget.screen;
    final touch = touchStreams;
    final docked = widget.docked && !touch;
    final closeInRow = widget.closeInRow && !touch;
    // On phones the buttons fade in and out together; elsewhere they're always there.
    Widget fading(Widget child) => !touch
        ? child
        : IgnorePointer(
            ignoring: !_controls,
            child: AnimatedOpacity(
              opacity: _controls ? 1 : 0,
              duration: Motion.time(context, 250),
              curve: Motion.enter,
              child: child,
            ),
          );
    final edge = touch ? 10.0 : 6.0;
    return SnowShield(child: Center(child: ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: ColoredBox(
        color: Colors.black,
        child: Stack(
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: touch ? _tapped : null,
              onDoubleTap: () => openScreen(context, voice, screen),
              onSecondaryTapUp: screen.isYou ? null : (d) => showStreamMenu(context, voice, screen, d.globalPosition),
              onLongPressStart: screen.isYou ? null : (d) => showStreamMenu(context, voice, screen, d.globalPosition),
              child: ScreensOnView.hidden(context)
                  ? const SizedBox.expand()
                  : ScreenVideo(voice, screen, ScreenSurface.tile),
            ),
            if (!screen.isYou && !docked)
              Positioned(
                left: edge,
                top: edge,
                child: fading(Listener(
                  onPointerDown: touch ? (_) => _keep() : null,
                  child: StreamVolumeButton(voice, screen.id),
                )),
              ),
            Positioned(
              left: 10,
              bottom: 10,
              child: fading(Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(6)),
                child: Text(
                  [
                    _screenTitle(screen),
                    if (!screen.isYou && voice.streamViewOf(screen.id) != StreamView.auto) voice.streamViewOf(screen.id).label,
                  ].join(' · '),
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                ),
              )),
            ),
            if (!screen.isYou && !kIsWeb && defaultTargetPlatform == TargetPlatform.windows)
              Positioned(left: 60, right: 60, top: 10, child: _HevcHint(voice, screen.id)),
            if (!screen.isYou) Positioned(left: 10, top: 60, child: StreamStatsBox(voice, screen.track)),
            // Stop watching: the screen goes back to a Watch bar.
            if (!(docked && closeInRow))
              Positioned(
                right: edge,
                top: edge,
                child: fading(_button(
                  tooltip: screen.isYou ? 'Hide your stream' : 'Stop watching',
                  icon: Icons.close_rounded,
                  onPressed: () => screen.isYou ? voice.setWatchingOwnScreen(false) : voice.stopWatching(screen.id),
                )),
              ),
            // Filling the call panel: not on phones, where a stream only goes full screen.
            if (widget.inCallPanel && !docked && !touch)
              Positioned(
                right: 54,
                bottom: 6,
                child: ValueListenableBuilder(
                  valueListenable: screenFillsCallPanel,
                  builder: (context, filled, _) => _button(
                    tooltip: filled ? 'Back to the call panel' : 'Fill the call panel',
                    icon: filled ? Icons.close_fullscreen_rounded : Icons.open_in_full_rounded,
                    onPressed: () => screenFillsCallPanel.value = !filled,
                  ),
                ),
              ),
            if (!docked)
              Positioned(
                right: edge,
                bottom: edge,
                child: fading(_button(
                  tooltip: 'Full screen',
                  icon: Icons.fullscreen_rounded,
                  onPressed: () => openScreen(context, voice, screen),
                )),
              ),
          ],
        ),
      ),
    )));
  }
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
                icon: MotionIcon(
                  muted
                      ? Icons.volume_off_rounded
                      : volume < .5
                      ? Icons.volume_down_rounded
                      : Icons.volume_up_rounded,
                  color: muted ? Colors.redAccent : Colors.white,
                ),
                onPressed: () => voice.setStreamMuted(id, !muted),
              ),
              MotionSize(
                milliseconds: 160,
                alignment: Alignment.center,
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
                                  max: maxStreamVolume,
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
void openScreen(BuildContext context, VoiceController voice, SharedScreen screen) {
  if (!screen.isYou) {
    voice.preferScreen(screen.id);
    _openWatchedScreen(context, voice, screen.id);
    return;
  }
  openVideo(
    context,
    voice,
    screen.track,
    _screenTitle(screen),
    stillShown: () => voice.screens.any((s) => identical(s.track, screen.track)),
  );
}

// Keep only the participant id in the route. A new quality or codec can
// replace the track while the user is still watching the same person.
void _openWatchedScreen(BuildContext context, VoiceController voice, String id) {
  unawaited(Navigator.push(context, MaterialPageRoute<void>(
    fullscreenDialog: true,
    builder: (_) => _TrueFullScreen(
      child: WatchedScreenPage(
        voice: voice,
        userId: id,
        builder: (screen) => _FullScreen(voice, screen.track, _screenTitle(screen), stream: screen),
      ),
    ),
  )));
}

class WatchedScreenPage extends StatefulWidget {
  const WatchedScreenPage({super.key, required this.voice, required this.userId, required this.builder});
  final VoiceController voice;
  final String userId;
  final Widget Function(SharedScreen) builder;

  @override
  State<WatchedScreenPage> createState() => _WatchedScreenPageState();
}

class _WatchedScreenPageState extends State<WatchedScreenPage> {
  SharedScreen? _screen;
  bool _watching = false;

  bool get _active => widget.voice.connected && widget.voice.isWatching(widget.userId);

  void _sync() {
    final active = _active;
    final next = active
        ? widget.voice.screens.where((s) => !s.isYou && s.id == widget.userId).firstOrNull
        : null;
    if (_watching == active && identical(next?.track, _screen?.track) && next?.name == _screen?.name) return;
    setState(() {
      _watching = active;
      _screen = next;
    });
  }

  @override
  void initState() {
    super.initState();
    widget.voice.addListener(_sync);
    _sync();
  }

  @override
  void didUpdateWidget(WatchedScreenPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.voice != widget.voice) {
      oldWidget.voice.removeListener(_sync);
      widget.voice.addListener(_sync);
    }
    _sync();
  }

  @override
  void dispose() {
    widget.voice.removeListener(_sync);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_watching && ModalRoute.isCurrentOf(context) == true) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_active && ModalRoute.isCurrentOf(context) == true) Navigator.maybePop(context);
      });
    }
    // Drop the texture during the controller's existing reconnect grace
    // period. A hidden full screen must also yield its renderer to PiP.
    final screen = _screen;
    if (Desktop.available && !TickerMode.valuesOf(context).enabled) return const SizedBox.shrink();
    if (screen != null) return KeyedSubtree(key: ObjectKey(screen.track), child: widget.builder(screen));
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.maybePop(context)},
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(backgroundColor: Colors.black, leading: const CloseButton(color: Colors.white)),
          body: const Center(child: CircularProgressIndicator(semanticsLabel: 'Waiting for screen share')),
        ),
      ),
    );
  }
}

/// Right-click (or press and hold) on someone's shared screen: mute its sound, set how loud it plays for you
/// (apart from their voice), or watch a smaller copy that's lighter on the processor.
Future<void> showStreamMenu(BuildContext context, VoiceController voice, SharedScreen screen, Offset at) async {
  final id = screen.id;
  final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
  final picked = await showMenu<String>(
    popUpAnimationStyle: popupMotion(context),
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
                          max: maxStreamVolume,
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
                  view == StreamView.auto && onPhone ? 'Fits the screen, up to 720p' : view.note,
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

  ModalRoute<Object?>? _route;
  bool _covers = false;

  @override
  void initState() {
    super.initState();
    _set(true);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route != _route) {
      _route?.animation?.removeStatusListener(_cover);
      _route = route?..animation?.addStatusListener(_cover);
    }
    _cover();
  }

  /// This page is black where the picture isn't: once it's all the way in, nothing of the app's background shows on a
  /// phone. (On a PC the title bar is above it.) It's back as anything opens over the page and before the page leaves.
  void _cover([AnimationStatus? _]) =>
      _count(_phone && _route != null && _route!.isCurrent && _route!.animation!.isCompleted);

  void _count(bool covers) {
    if (covers == _covers) return;
    _covers = covers;
    AppBackground.covers.value += covers ? 1 : -1;
  }

  @override
  void deactivate() {
    // Its route may be taken away without leaving first. This comes before the frame without it is drawn.
    _count(false);
    super.deactivate();
  }

  @override
  void dispose() {
    _route?.animation?.removeStatusListener(_cover);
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
  // Keep the mini player suppressed across track changes and reconnect gaps.
  Widget build(BuildContext context) => ScreensOnView(child: widget.child);
}

/// A covered Windows window can still receive and upload every video frame.
/// Release just the view after the background grace period. LiveKit can then
/// suspend video through adaptive stream without changing watch or audio state.
Widget watchedVideo(Widget child) {
  if (!Desktop.available) return child;
  return ValueListenableBuilder<bool>(
    valueListenable: MemoryTrim.hidden,
    child: child,
    builder: (_, hidden, video) => hidden ? const SizedBox.expand() : video!,
  );
}

/// One rendering path for tiles, full screen and the floating player.
/// The iOS texture renderer converts even hardware-decoded frames to I420,
/// rotates them and writes BGRA on the CPU. The native display layer can
/// present the decoder's CVPixelBuffer directly, including rotated video.
class ScreenVideo extends StatelessWidget {
  const ScreenVideo(this.voice, this.screen, this.surface, {super.key});

  final VoiceController voice;
  final SharedScreen screen;
  final ScreenSurface surface;

  @override
  Widget build(BuildContext context) {
    if (onPhone && !TickerMode.valuesOf(context).enabled) return const SizedBox.expand();
    final tile = surface == ScreenSurface.tile;
    final preview = surface == ScreenSurface.preview;
    final renderer = VideoTrackRenderer(
      screen.track,
      key: ObjectKey(screen.track),
      fit: VideoViewFit.contain,
      autoCenter: !tile,
      renderMode: isIOS ? VideoRenderMode.platformView : VideoRenderMode.auto,
      adaptiveStreamPixelDensity: onPhone
          ? AdaptiveStreamPixelDensity.fixed(MediaQuery.devicePixelRatioOf(context).clamp(1.0, preview ? 1.5 : 2.0))
          : AdaptiveStreamPixelDensity.auto,
      // Keep the native view mounted as the first frame arrives.
      placeholderBuilder: tile && !isIOS ? (_) => const SizedBox.expand() : null,
    );
    final picture = isIOS ? IgnorePointer(child: renderer) : renderer;
    final child = preview ? watchedVideo(picture) : AtChosenCopy(voice, screen.isYou ? null : screen.id, picture);
    if (!onPhone) return child;
    final playback = voice.phoneScreens;
    return ValueListenableBuilder(
      valueListenable: screen.isYou ? windowShown : playback.inline,
      child: child,
      builder: (_, inline, video) {
        if (!inline) return const SizedBox.expand();
        return screen.isYou ? video! : _PhoneScreenView(playback, screen.track, surface, video!);
      },
    );
  }
}

class _PhoneScreenView extends StatefulWidget {
  const _PhoneScreenView(this.playback, this.track, this.surface, this.child);
  final PhoneScreenPlayback playback;
  final VideoTrack track;
  final ScreenSurface surface;
  final Widget child;

  @override
  State<_PhoneScreenView> createState() => _PhoneScreenViewState();
}

class _PhoneScreenViewState extends State<_PhoneScreenView> {
  late VoidCallback _hide;

  @override
  void initState() {
    super.initState();
    _hide = widget.playback.show(widget.track, widget.surface);
  }

  @override
  void didUpdateWidget(_PhoneScreenView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.playback != widget.playback ||
        !identical(oldWidget.track, widget.track) ||
        oldWidget.surface != widget.surface) {
      _hide();
      _hide = widget.playback.show(widget.track, widget.surface);
    }
  }

  @override
  void dispose() {
    _hide();
    super.dispose();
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
    return watchedVideo(ListenableBuilder(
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
    ));
  }
}

class _FullScreen extends StatelessWidget {
  const _FullScreen(this.voice, this.track, this.title, {this.stillShown, this.mirror = false, this.stream});
  final VoiceController voice;
  final VideoTrack track;
  final String title;
  final bool Function()? stillShown;
  final bool mirror;
  /// Someone else's shared screen: right-click (or press and hold) for its sound.
  final SharedScreen? stream;

  @override
  Widget build(BuildContext context) => stillShown == null ? _view(context) : ListenableBuilder(
    listenable: voice,
    builder: (context, child) {
      if (!stillShown!()) {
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

  Widget _view(BuildContext context) => SnowShield(child: CallbackShortcuts(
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
                    child: RepaintBoundary(
                      child: stream != null
                          ? ScreenVideo(voice, stream!, ScreenSurface.fullScreen)
                          : track.source == TrackSource.camera
                          ? SeenCamera(VideoTrackRenderer(
                              track,
                              fit: VideoViewFit.contain,
                              mirrorMode: mirror ? VideoViewMirrorMode.mirror : VideoViewMirrorMode.off,
                            ))
                          : VideoTrackRenderer(
                              track,
                              fit: VideoViewFit.contain,
                              renderMode: isIOS && track.source == TrackSource.screenShareVideo
                                  ? VideoRenderMode.platformView
                                  : VideoRenderMode.auto,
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
  ));
}

/// Where the call's buttons sit on a stream watched full screen: always the dock at the bottom centre (the user
/// fixed it there; the Right/Bottom choice in Settings was removed). The bar on the right is kept in code.
enum FullScreenControlsSide { right, bottom }

class FullScreenControls {
  FullScreenControls._();
  static const _key = 'fullScreenControls';
  static final side = ValueNotifier(FullScreenControlsSide.bottom);

  /// Clears the old saved choice; once, at start.
  static void init(SharedPreferences prefs) {
    if (prefs.containsKey(_key)) unawaited(prefs.remove(_key));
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
  /// On a phone they stay a few seconds after a tap ([touchControlsFor]); with a mouse they come back near the edge.
  static Duration get _hideAfter => touchStreams ? touchControlsFor : const Duration(milliseconds: 500);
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
  /// What's open in the box (kept while it's closed).
  final _chatPlace = ChatBoxPlace();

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
    final touch = touchStreams;
    if (_onDock && !touch) return;
    _hide = Timer(_hideAfter, () {
      if (mounted && (touch || !_onDock)) setState(() => _shown = false);
    });
  }

  void _show() {
    if (!_shown) setState(() => _shown = true);
    _hideLater();
  }

  // Phones: a tap on the stream brings the buttons for a few seconds, or puts them away if they're showing.
  void _toggle() {
    if (!_shown) return _show();
    _hide?.cancel();
    setState(() => _shown = false);
  }

  // Slides out by [away] (to the right or down) and fades, and can't be clicked while away.
  Widget _sliding(Offset away, Widget child) => IgnorePointer(
    ignoring: !_shown,
    child: AnimatedSlide(
      offset: _shown ? Offset.zero : away,
      duration: Motion.time(context, touchStreams ? 250 : 120),
      curve: Curves.easeOutCubic,
      child: AnimatedOpacity(
        opacity: _shown ? 1 : 0,
        duration: Motion.time(context, touchStreams ? 250 : 120),
        curve: Motion.enter,
        child: MouseRegion(
          onEnter: (_) {
            _onDock = true;
            _show();
          },
          onExit: (_) {
            _onDock = false;
            _hideLater();
          },
          // A phone: using a button keeps them a few seconds longer.
          child: Listener(onPointerDown: touchStreams ? (_) => _show() : null, child: child),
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
  // The small window above everything: this full view closes, so the app is as it was when you come back.
  void _pictureInPicture() {
    final closePanel = widget.onClose;
    final id = widget.stream?.id;
    if (closePanel == null) {
      unawaited(PcPip.fromFullScreen(context, widget.voice, id));
    } else {
      closePanel();
      unawaited(PcPip.enter(screenId: id));
    }
  }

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

  // The chat box where it goes: where you dragged it (it moves with the mouse, its size stays), or its corner; kept
  // wholly on the stream. Minimized, its pill sits where the box's bottom was, so it opens back into the same place.
  Widget _placedChatBox(BuildContext context, FullScreenControlsSide side, BoxConstraints size) {
    final width = size.maxWidth < 470 ? size.maxWidth - 24 : 420.0;
    final height = math.min(size.maxHeight, (size.maxHeight - 40).clamp(200.0, 640.0));
    final low = side != FullScreenControlsSide.bottom
        ? 20.0
        : _phoneDockFor(size.maxWidth)
        ? 250.0
        : size.maxWidth < 1400
        ? 120.0
        : 20.0;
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
        duration: Motion.time(context, 240),
        reverseDuration: Motion.time(context, 160),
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
                child: PhoneChatBox(
                  size: Size(width, height),
                  place: _chatPlace,
                  small: _chatSmall,
                  onMinimize: () => setState(() => _chatSmall = true),
                  onRestore: () => setState(() => _chatSmall = false),
                  onClose: () => setState(() => _chatOpen = false),
                  onDrag: _dragChat,
                ),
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
    max: maxStreamVolume,
    onChanged: (v) {
      if (muted && v > 0) widget.voice.setStreamMuted(stream.id, false);
      widget.voice.setStreamVolume(stream.id, v);
    },
  );

  Widget _muteButton(SharedScreen stream, bool muted, double volume) => IconButton(
    tooltip: muted ? 'Unmute stream' : 'Mute stream',
    icon: MotionIcon(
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
              if (PcPip.available) ...[
                const SizedBox(height: 10),
                _barButton(Icons.picture_in_picture_alt_rounded, 'Picture in picture', _pictureInPicture),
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
                if (PcPip.available) ...[
                  const SizedBox(width: 16),
                  _barButton(Icons.picture_in_picture_alt_rounded, 'Picture in picture', _pictureInPicture),
                ],
              ],
            );
          },
        ),
      ),
    ),
  );

  /// A phone's dock, in rows and as wide as the screen, where the one-row dock would have to shrink to fit.
  static bool _phoneDockFor(double width) => touchStreams && width < 900;

  // The dock on a phone: who's streaming with Messages and Close, the stream's sound across the dock, then the call's
  // buttons, all at full size (the one-row dock shrank to fit a phone's width).
  Widget _phoneDock(BuildContext context, double width) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
    child: Container(
      width: math.min(width - 24, 560),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: _panel,
      child: ListenableBuilder(
        listenable: widget.voice,
        builder: (context, _) {
          final voice = widget.voice;
          final stream = widget.stream;
          final muted = stream != null && voice.streamMuted(stream.id);
          final volume = stream == null ? 1.0 : voice.streamVolumeOf(stream.id);
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(child: Align(alignment: Alignment.centerLeft, child: _who(vertical: false))),
                  if (widget.chat) ...[_chatButton(context), const SizedBox(width: 12)],
                  _barButton(widget.closeIcon, widget.closeLabel, widget.onClose ?? () => Navigator.maybePop(context)),
                  if (widget.onFullScreen != null) ...[
                    const SizedBox(width: 12),
                    _barButton(Icons.fullscreen_rounded, 'Full screen', widget.onFullScreen!),
                  ],
                  if (PcPip.available) ...[
                    const SizedBox(width: 12),
                    _barButton(Icons.picture_in_picture_alt_rounded, 'Picture in picture', _pictureInPicture),
                  ],
                ],
              ),
              if (stream != null) ...[
                const SizedBox(height: 6),
                Row(
                  children: [
                    _muteButton(stream, muted, volume),
                    Expanded(child: _volumeSlider(stream, muted, volume)),
                    SizedBox(width: 44, child: _volumeText(muted, volume)),
                  ],
                ),
              ],
              const SizedBox(height: 8),
              FittedBox(fit: BoxFit.scaleDown, child: CallControls(voice)),
            ],
          );
        },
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
          // Touch (not on a phone, where a tap on the stream does it): any touch brings them back for a moment.
          onPointerDown: (e) {
            if (e.kind == PointerDeviceKind.touch && !touchStreams) _show();
          },
          // Clipped, so the controls sliding away stay inside the call's border (they slid over the message box).
          child: ClipRect(
            child: Stack(
              children: [
                Positioned.fill(
                  child: touchStreams
                      ? GestureDetector(behavior: HitTestBehavior.translucent, onTap: _toggle, child: widget.child)
                      : widget.child,
                ),
                // Your DMs in a box like a phone's, at first in the bottom corner away from the bar: bottom left
                // when the bar is on the right, bottom right beside the dock (above it in a narrow window).
                // Dragged by its top bar (or its pill), it stays where you put it, kept inside the stream.
                // Keep the entire box inside the safe area so its composer doesn't
                // reserve both landscape cutouts again inside the floating window.
                if (widget.chat)
                  Positioned.fill(
                    child: SafeArea(
                      child: LayoutBuilder(
                        builder: (context, bounds) => Stack(children: [_placedChatBox(context, side, bounds)]),
                      ),
                    ),
                  ),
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
                    child: SafeArea(
                      child: Center(
                        child: _phoneDockFor(size.maxWidth)
                            ? _sliding(const Offset(0, 1.2), _phoneDock(context, size.maxWidth))
                            : _sliding(const Offset(0, 1.6), _bottomDock(context)),
                      ),
                    ),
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
      (Desktop.available && !TickerMode.valuesOf(context).enabled) ||
      (context.dependOnInheritedWidgetOfExactType<_Hidden>()?.notifier?.value ?? false);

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
    // Keep ownership until the tile actually stops drawing. Otherwise the
    // mini player creates a second video texture during page transitions.
    final hidden = _covered?.isCompleted ?? false;
    _count(mounted && !hidden);
    if (mounted) _hidden.value = hidden;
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

/// Whether 1440p streaming is open to you: the shop holds it back for those it applies to (for now only admins looking
/// at it as a new account) unless they're members or in their trial.
bool _members1440(BuildContext context) {
  final state = AppScope.of(context);
  return state.voice.canUpscaleScreen || (state.shop?.stream1440 ?? true);
}

/// Whether [q] is only for members, for you.
bool _lockedFor(BuildContext context, ScreenQuality q) => q == ScreenQuality.p1440fps60 && !_members1440(context);

/// The next quality down from 1440p.
ScreenQuality _below1440(ScreenQuality q) => q == ScreenQuality.p1440fps60 ? ScreenQuality.p1080fps60 : q;
