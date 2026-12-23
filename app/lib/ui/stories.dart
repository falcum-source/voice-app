import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/gestures.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart' show Permission, PermissionActions, PermissionStatusGetters;
import 'package:video_player/video_player.dart';

import '../api.dart';
import '../l10n/language.dart';
import '../picked_files.dart';
import '../pictures.dart';
import '../state.dart';
import 'profile_card.dart' show showProfile;
import 'theme.dart';
import 'story_editor.dart';
import 'video_view.dart' show VideoVolume, readyVideo, videoLengthOf, videoSizeOf;
import 'window_active.dart' show windowShown;

/// Whether a camera can be opened for a story here: phones (apps and phone browsers) and browsers, which offer the
/// camera or fall back to choosing a file. Computers without a camera picker choose a picture instead.
bool get _storyCamera {
  try {
    return kIsWeb || ImagePicker().supportsImageSource(ImageSource.camera);
  } catch (_) {
    return false;
  }
}

/// Where a story's picture or video comes from.
enum _From { photo, film, library }

/// The story row at the top of the DMs: your own bubble (your picture with a + to add a story, ringed once you have
/// one; it asks: take a photo, film a video or choose one), friends who are live, then your friends' stories: the ones you haven't watched first with a
/// coloured ring, the watched ones after them with a grey ring, still there to watch again.
class StoryRow extends StatefulWidget {
  const StoryRow(this.state, {super.key});
  final AppState state;

  @override
  State<StoryRow> createState() => _StoryRowState();
}

class _StoryRowState extends State<StoryRow> {
  bool busy = false;
  final _scroll = ScrollController();

  /// The last wheel notch the row took (a gliding notch keeps its own time).
  Duration? _wheelAt;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// The mouse wheel over the row scrolls it sideways. Once it's at its end the wheel scrolls the conversations below
  /// again, but not within the same spin: that would carry the row off just as you reach the last story. Touchpads
  /// and middle-click scrolling go sideways by themselves, so their up and down is left to the list around it.
  void _wheel(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || event.kind != PointerDeviceKind.mouse || !_scroll.hasClients) return;
    final position = _scroll.position;
    final by = event.scrollDelta.dy;
    if (by == 0 || position.maxScrollExtent <= position.minScrollExtent) return;
    final moves = by > 0 ? position.pixels < position.maxScrollExtent : position.pixels > position.minScrollExtent;
    final last = _wheelAt;
    if (!moves && (last == null || event.timeStamp - last > const Duration(milliseconds: 300))) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      _wheelAt = event.timeStamp;
      position.pointerScroll(by);
    });
  }

  /// What goes out for a picture or video, made ready; throws why it can't be a story.
  Future<OutgoingPicture> _prepare(Uint8List bytes) async {
    final type = videoTypeOf(bytes);
    if (type == null) {
      final picture = await preparePicture(bytes);
      if (picture.bytes.length > 10 * 1024 * 1024) throw ApiException(413, 'Stories can be up to 10 MB.');
      return picture;
    }
    if (bytes.length > maxVideoBytes) throw ApiException(413, context.l10n.storyVideoTooBig);
    // A little over is fine: cameras stop a moment late. A video that doesn't say is measured by the server.
    final length = videoLengthOf(bytes);
    if (length != null && length > storyVideoLength + const Duration(seconds: 1)) {
      throw ApiException(400, context.l10n.storyVideoTooLong(storyVideoLength.inSeconds));
    }
    final (width, height) = videoSizeOf(bytes) ?? (720, 1280);
    return OutgoingPicture(bytes, type, width, height);
  }

  /// Takes a picture or video (or, where there's no camera, chooses one) and opens it in the editor, ready to share.
  Future<void> _add([_From from = _From.library]) async {
    final state = widget.state;
    final session = state.api.token;
    if (busy) return;
    setState(() => busy = true);
    var video = from == _From.film;
    try {
      final bytes = await storyPicturePicker(context, camera: from != _From.library, video: from == _From.film);
      if (bytes == null || !mounted || session != state.api.token) return;
      video = videoTypeOf(bytes) != null;
      final picture = await _prepare(bytes);
      if (!mounted || session != state.api.token) return;
      final result = await Navigator.push<StoryDraft>(
        context,
        MaterialPageRoute(
          builder: (_) => StoryEditor(
            picture.bytes,
            username: state.user?.username,
            // The editor's camera button: another picture (or video) in place of the one being edited.
            retake: video && _storyCamera && _inCall ? null : (context) => _retake(context, video),
            canPostOfficial: state.api.owner,
          ),
        ),
      );
      if (result == null || !mounted || session != state.api.token) return;
      video = videoTypeOf(result.bytes) != null;
      final shared = identical(result.bytes, picture.bytes) ? picture : await _prepare(result.bytes);
      if (!mounted || session != state.api.token) return;
      // A video can take a while to upload; the + shows it's busy.
      if (shared.video) showMessage(context, context.l10n.storyVideoSharing);
      await state.api.postStory(shared, layers: result.layers.isEmpty ? null : result.layers, official: result.official);
      if (mounted) showMessage(context, result.official ? 'Shared as Destinova with everyone' : 'Story shared with friends');
      await state.loadDms().catchError((Object _) {});
    } catch (error) {
      if (mounted) showMessage(context, error is ApiException ? error.message : video ? context.l10n.storyVideoFailed : 'Couldn’t share this picture.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  /// Filming needs the microphone, which a call has (on the iPhone it would cut the call's sound).
  bool get _inCall => widget.state.voice.connected || widget.state.voice.connecting;

  /// The + (and your bubble with no story): take a photo, film a video or choose one, then the editor. Where there's no
  /// camera to open, it goes straight to choosing one.
  Future<void> _addStory() async {
    if (busy) return;
    if (!_storyCamera) return _add();
    final from = await showModalBottomSheet<_From>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              key: const ValueKey('story-pick-camera'),
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Take a photo'),
              onTap: () => Navigator.pop(context, _From.photo),
            ),
            ListTile(
              key: const ValueKey('story-pick-film'),
              enabled: !_inCall,
              leading: const Icon(Icons.videocam_outlined),
              title: Text(context.l10n.storyFilm),
              subtitle: Text(
                _inCall ? context.l10n.storyFilmInCall : context.l10n.storyFilmLength(storyVideoLength.inSeconds),
              ),
              onTap: () => Navigator.pop(context, _From.film),
            ),
            ListTile(
              key: const ValueKey('story-pick-gallery'),
              leading: const Icon(Icons.photo_library_outlined),
              title: Text(context.l10n.storyChooseMedia),
              onTap: () => Navigator.pop(context, _From.library),
            ),
          ],
        ),
      ),
    );
    if (from != null && mounted) await _add(from);
  }

  Future<Uint8List?> _retake(BuildContext context, bool video) async {
    final bytes = await storyPicturePicker(context, camera: true, video: video);
    if (bytes == null || videoTypeOf(bytes) == null) return bytes;
    try {
      return (await _prepare(bytes)).bytes;
    } catch (error) {
      if (context.mounted) {
        showMessage(context, error is ApiException ? error.message : context.l10n.storyVideoFailed);
      }
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final meId = state.user?.id;
    final mine = <Story>[];
    final groups = <String, List<Story>>{};
    for (final s in state.stories) {
      if (!s.active) continue;
      if (s.author == meId) {
        mine.add(s);
      } else {
        (groups[s.author] ??= []).add(s);
      }
    }
    // Unwatched first (in the server's order), then the ones watched all the way through.
    final fresh = [
      for (final list in groups.values)
        if (!list.every(state.watched)) list,
    ];
    final officialIndex = fresh.indexWhere((list) => list.first.official);
    if (officialIndex > 0) fresh.insert(0, fresh.removeAt(officialIndex));
    final watched = [
      for (final list in groups.values)
        if (list.every(state.watched)) list,
    ];
    final authors = [...fresh, ...watched];
    const pink = Color(0xFFFF2860);
    // Every bubble is the same size: a thin ring hugging the picture with a small gap, like other story apps.
    // Avatar keeps a 4.5 px clear margin for its speaking ring, so it is drawn larger than the ring's inside and the
    // picture itself ends 3 px inside the ring.
    const ring = 62.0, line = 2.5, picture = ring - 2 * (line + 3);
    final seenRing = Colors.white.withValues(alpha: .28);
    Widget bubble(
      String label,
      Widget child,
      VoidCallback? tap, {
      Key? key,
      Color? ringColor,
      bool live = false,
      bool dim = false,
      VoidCallback? longPress,
      List<Widget> badges = const [],
    }) => SizedBox(
      key: key,
      width: 76,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: tap,
        onLongPress: longPress,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SizedBox.square(
              dimension: ring,
              child: Stack(
                alignment: Alignment.center,
                clipBehavior: Clip.none,
                children: [
                  child,
                  if (ringColor != null)
                    IgnorePointer(
                      key: const ValueKey('story-ring'),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(color: ringColor, width: dim ? 1.5 : line),
                        ),
                        child: const SizedBox.expand(),
                      ),
                    ),
                  if (live)
                    Positioned(
                      bottom: -4,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                        decoration: BoxDecoration(
                          color: pink,
                          borderRadius: BorderRadius.circular(5),
                          border: Border.all(color: panelColor.withValues(alpha: 1), width: 1.5),
                        ),
                        child: const Text(
                          'LIVE',
                          style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w900),
                        ),
                      ),
                    ),
                  ...badges,
                ],
              ),
            ),
            const SizedBox(height: 5),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12),
            ),
          ],
        ),
      ),
    );
    Widget face(String name) => Avatar(name, size: picture + 9);
    final me = state.user?.username;
    final hasStory = mine.isNotEmpty;
    // The + on your picture always adds a story, also when the bubble itself opens the one you have.
    final plus = Positioned(
      right: -6,
      bottom: -6,
      child: Tooltip(
        message: 'Add to your story',
        child: InkResponse(
          key: const ValueKey('story-add'),
          radius: 18,
          onTap: busy ? null : _addStory,
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: Container(
              width: 22,
              height: 22,
              decoration: BoxDecoration(
                color: accent,
                shape: BoxShape.circle,
                border: Border.all(color: panelColor.withValues(alpha: 1), width: 2),
              ),
              child: busy
                  ? Padding(
                      padding: const EdgeInsets.all(3),
                      child: CircularProgressIndicator(strokeWidth: 2, color: accentInk),
                    )
                  : Icon(Icons.add, size: 16, color: accentInk),
            ),
          ),
        ),
      ),
    );
    final mineWatched = hasStory && mine.every(state.watched);
    return SizedBox(
      height: 96,
      child: Listener(
        onPointerSignal: _wheel,
        child: ListView(
          controller: _scroll,
          scrollDirection: Axis.horizontal,
          children: [
            bubble(
              'Your story',
              me != null ? face(me) : CircleAvatar(radius: picture / 2, backgroundColor: Colors.white12),
              busy
                  ? null
                  : hasStory
                  ? () => _watch(context, state, [mine], 0, onAdd: _addStory)
                  : _addStory,
              key: const ValueKey('story-mine'),
              ringColor: hasStory ? (mineWatched ? seenRing : accent) : null,
              longPress: busy ? null : _addStory,
              badges: [plus],
            ),
            for (final f in state.friends.friends)
              if (f.streaming != null || f.live.isNotEmpty)
                bubble(f.name, face(f.username), () => showProfile(context, state, f), ringColor: pink, live: true),
            for (final (i, list) in authors.indexed)
              bubble(
                shownName(list.first.username),
                list.first.official
                    ? ClipOval(child: Image(image: _logo, width: picture, height: picture))
                    : face(list.first.username),
                () => _watch(context, state, authors, i),
                key: ValueKey('story-${list.first.author}'),
                ringColor: i < fresh.length ? accent : seenRing,
                dim: i >= fresh.length,
              ),
          ],
        ),
      ),
    );
  }
}

// Destinova's own picture, decoded at half its 1024 pixels (1 MB instead of 4). Much smaller would make its edges jagged.
const _logo = ResizeImage(AssetImage('assets/icon/icon.png'), width: 512);

/// Where the story row gets its pictures and videos; tests put their own in.
@visibleForTesting
Future<Uint8List?> Function(BuildContext context, {bool camera, bool video}) storyPicturePicker = pickStoryPicture;

/// A picture or video for a story: from the camera when [camera] and there is one (filmed when [video]), else chosen
/// from the device (either).
Future<Uint8List?> pickStoryPicture(BuildContext context, {bool camera = false, bool video = false}) async {
  final useCamera = camera && _storyCamera;
  XFile? file;
  try {
    // Android refuses the camera to an app that lists the camera permission (for calls) but hasn't been given it.
    if (useCamera && !kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      if (!(await Permission.camera.request()).isGranted) throw StateError('camera');
    }
    if (!context.mounted) return null;
    // Camera photos are made smaller here already (preparePicture does the rest); chosen pictures go as they are, so
    // GIFs stay animated.
    file = !useCamera
        ? await ImagePicker().pickMedia()
        : video
        ? await ImagePicker().pickVideo(source: ImageSource.camera, maxDuration: storyVideoLength)
        : await ImagePicker().pickImage(source: ImageSource.camera, maxWidth: 2048, maxHeight: 2048, imageQuality: 90);
  } catch (_) {
    if (context.mounted) {
      showMessage(
        context,
        useCamera
            ? 'Couldn’t open the camera. Check that $appName is allowed to use it.'
            : context.l10n.storyLibraryFailed,
      );
    }
    return null;
  }
  if (file == null) return null;
  try {
    // Refused before it's read into memory: a long video can be gigabytes.
    if (await file.length() > maxVideoBytes) {
      if (context.mounted) showMessage(context, context.l10n.storyVideoTooBig);
      return null;
    }
    return await file.readAsBytes();
  } finally {
    unawaited(dropPicked([file.path]));
  }
}

/// Opens a story's video, ready to play (null when it's gone or no longer [wanted]); tests put their own in.
@visibleForTesting
Future<VideoPlayerController?> Function(Api api, Story story, bool Function() wanted) storyVideoOpener =
    (api, story, wanted) => readyVideo(
      'story-${story.id}',
      wanted: wanted,
      link: () => api.storyVideoLink(story.id),
      load: () => api.storyVideo(story.id),
    );

class StoryReplay extends StatelessWidget {
  const StoryReplay(this.state, this.author, {super.key});
  final AppState state;
  final String author;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: state,
    builder: (context, _) {
      final list = state.stories.where((s) => s.author == author && s.active).toList();
      if (list.isEmpty) return const SizedBox.shrink();
      return TextButton.icon(
        icon: const Icon(Icons.play_circle_outline),
        label: Text(list.every(state.watched) ? 'Replay story' : 'Watch story'),
        onPressed: () => _watch(context, state, [list], 0),
      );
    },
  );
}

/// Above a reply to a story in a DM: whose story it was and a small copy of it, which opens it. Once the story is gone
/// (its day is over, or it was taken down) it says so instead.
class StoryReplyPreview extends StatefulWidget {
  const StoryReplyPreview(this.state, this.storyId, {super.key, required this.mine, this.opens = true});
  final AppState state;
  final String storyId;

  /// The reply is yours (so the story is theirs).
  final bool mine;
  final bool opens;

  @override
  State<StoryReplyPreview> createState() => _StoryReplyPreviewState();
}

class _StoryReplyPreviewState extends State<StoryReplyPreview> {
  // The last few, so scrolling past one again doesn't fetch it again.
  static final _loaded = <String, Future<(Uint8List?, List<StoryLayer>)>>{};
  static const _kept = 6;

  static Future<(Uint8List?, List<StoryLayer>)> _load(Api api, String id) {
    final had = _loaded.remove(id);
    if (had != null) return _loaded[id] = had;
    Future<(Uint8List?, List<StoryLayer>)> fetch() async {
      var layers = <StoryLayer>[];
      Uint8List? bytes;
      try {
        bytes = await api.storyImage(id, readLayers: (raw) => layers = StoryLayer.decode(raw));
      } catch (_) {
        // Shown as an empty frame; it's tried again the next time it's on screen.
      }
      if (bytes == null) unawaited(_loaded.remove(id));
      return (bytes, layers);
    }

    if (_loaded.length >= _kept) unawaited(_loaded.remove(_loaded.keys.first));
    return _loaded[id] = fetch();
  }

  Future<(Uint8List?, List<StoryLayer>)>? _picture;

  @override
  void didUpdateWidget(StoryReplyPreview old) {
    super.didUpdateWidget(old);
    if (old.storyId != widget.storyId) _picture = null;
  }

  void _open(Story story) {
    final state = widget.state;
    final list = state.stories.where((s) => s.author == story.author && s.active).toList();
    if (list.contains(story)) _watch(context, state, [list], 0, from: story);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.state,
    builder: (context, _) {
      final story = widget.state.stories.where((s) => s.id == widget.storyId && s.active).firstOrNull;
      const small = TextStyle(fontSize: 12, color: mutedText);
      return Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 4, 4),
        child: Column(
          crossAxisAlignment: widget.mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(widget.mine ? context.l10n.storyRepliedToTheirs : context.l10n.storyRepliedToYours, style: small),
            if (story != null)
              Padding(padding: const EdgeInsets.only(top: 4), child: _thumbnail(context, story))
            else if (widget.state.storiesLoaded)
              Text(context.l10n.storyReplyGone, style: small.copyWith(fontStyle: FontStyle.italic)),
          ],
        ),
      );
    },
  );

  Widget _thumbnail(BuildContext context, Story story) {
    final frame = SizedBox(
      width: 81,
      height: 144,
      child: IgnorePointer(
        child: FutureBuilder(
          future: _picture ??= _load(widget.state.api, story.id),
          builder: (context, result) {
            final bytes = result.data?.$1;
            return Stack(
              fit: StackFit.expand,
              children: [
                if (bytes == null)
                  DecoratedBox(
                    decoration: BoxDecoration(color: Colors.white10, borderRadius: BorderRadius.circular(10)),
                  )
                else
                  StoryCanvas(
                    radius: 10,
                    image: StoryPicture(
                      bytes,
                      cacheWidth: (81 * MediaQuery.devicePixelRatioOf(context)).round(),
                      keep: true,
                    ),
                    layers: result.data!.$2,
                  ),
                if (story.video) const Center(child: Icon(Icons.play_circle_fill_rounded, color: Colors.white70, size: 30)),
              ],
            );
          },
        ),
      ),
    );
    if (!widget.opens) return frame;
    return Semantics(
      button: true,
      label: context.l10n.storyReplyOpen,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => _open(story), child: frame),
      ),
    );
  }
}

void _watch(BuildContext context, AppState state, List<List<Story>> authors, int start, {VoidCallback? onAdd, Story? from}) {
  Navigator.push(
    context,
    PageRouteBuilder<void>(
      // See-through, so what's behind shows as a story is pulled down to close it.
      opaque: false,
      transitionDuration: const Duration(milliseconds: 220),
      // The viewer animates its own way out (see _ViewerState._close).
      reverseTransitionDuration: Duration.zero,
      pageBuilder: (_, _, _) => _Viewer(state, authors, start, onAdd: onAdd, from: from),
      transitionsBuilder: (context, animation, _, child) {
        if (MediaQuery.disableAnimationsOf(context)) return child;
        final eased = animation.drive(CurveTween(curve: surfaceCurve));
        return FadeTransition(
          opacity: eased,
          child: ScaleTransition(scale: eased.drive(Tween(begin: .92, end: 1)), child: child),
        );
      },
    ),
  );
}

class _Viewer extends StatefulWidget {
  const _Viewer(this.state, this.authors, this.start, {this.onAdd, this.from});
  final AppState state;
  final List<List<Story>> authors;
  final int start;

  /// The story to open on; else the first one you haven't watched.
  final Story? from;

  /// Adds to your story (the "Add" button while watching your own).
  final VoidCallback? onAdd;

  @override
  State<_Viewer> createState() => _ViewerState();
}

class _ViewerState extends State<_Viewer> with TickerProviderStateMixin {
  int index = 0;
  late int author;
  List<Story> get stories => widget.authors[author];
  Story get current => stories[index];
  late Future<Uint8List?> image;
  List<StoryLayer> layers = [];
  static const _still = Duration(seconds: 6);
  late final progress = AnimationController(vsync: this, duration: _still);

  /// The video being watched, once it's ready (null for a picture).
  VideoPlayerController? clip;
  int _clipRequest = 0;

  /// The video can't be played here: its first frame shows instead, as long as a picture does.
  bool clipFailed = false;
  bool posterShown = false;

  /// Moves on when a player doesn't say it has finished.
  Timer? clipEnd;

  /// Sound off, for the rest of the stories watched now.
  bool muted = false;

  /// How far the story has been pulled down to close it, and the animation that springs it back or sends it away.
  final pull = ValueNotifier(Offset.zero);
  late final settle = AnimationController(vsync: this);
  Offset settleFrom = Offset.zero, settleTo = Offset.zero;

  /// Set once the story is pulled down (rather than sideways or up) during a drag.
  bool pulling = false, closing = false;
  Timer? expiry;
  bool shown = false;

  @override
  void initState() {
    super.initState();
    author = widget.start;
    // Like other story apps, a friend's stories pick up at the first one you haven't watched yet.
    final from = widget.from;
    index = math.max(
      0,
      from != null ? stories.indexOf(from) : stories.indexWhere((s) => s.active && !widget.state.watched(s)),
    );
    session = widget.state.api.token;
    progress.addStatusListener((status) {
      if (status != AnimationStatus.completed) return;
      if (clip == null) return _move(1);
      // The bar can be done a moment before the video is.
      clipEnd?.cancel();
      clipEnd = Timer(const Duration(milliseconds: 1500), () {
        if (mounted && !paused) _move(1);
      });
    });
    windowShown.addListener(_shownChanged);
    _load();
  }

  /// Whether the bar runs by itself: for a picture, or a video that can't be played (else it follows the video).
  bool get _bySelf => shown && (!current.video || clipFailed);

  /// A picture's time stands still while the app is in the background: the bar's clock doesn't, so coming back after a
  /// few seconds went straight on to the next story. (Videos: their player pauses by itself.)
  void _shownChanged() {
    if (closing || clip != null) return;
    if (!windowShown.value) {
      progress.stop();
    } else if (_bySelf && !paused) {
      progress.forward();
    }
  }

  void _load() {
    paused = false;
    shown = false;
    _releaseClip();
    clipFailed = posterShown = false;
    progress.duration = _still;
    progress.reset();
    expiry?.cancel();
    expiry = Timer(current.expires.difference(DateTime.now()), () => _move(1));
    layers = [];
    final story = current;
    image = widget.state.api.storyImage(
      story.id,
      readLayers: (raw) {
        if (mounted && current == story) layers = StoryLayer.decode(raw);
      },
    );
    if (story.video) unawaited(_openClip(story));
  }

  void _releaseClip() {
    _clipRequest++;
    clipEnd?.cancel();
    final old = clip;
    clip = null;
    if (old == null) return;
    old.removeListener(_clipChanged);
    unawaited(old.pause());
    // Often called by the player itself (it has ended, or failed): let go once it's done telling.
    unawaited(Future.microtask(old.dispose));
  }

  Future<void> _openClip(Story story) async {
    final request = _clipRequest;
    bool wanted() => mounted && !closing && request == _clipRequest;
    VideoPlayerController? made;
    try {
      made = await storyVideoOpener(widget.state.api, story, wanted);
      if (!wanted()) return;
      if (made == null || made.value.duration <= Duration.zero) throw StateError('no video');
      await made.setVolume(muted ? 0 : await VideoVolume.load());
      if (!wanted()) return;
      final ready = made;
      made = null;
      progress.duration = ready.value.duration;
      setState(() => clip = ready);
      ready.addListener(_clipChanged);
      if (!paused) await ready.play();
    } catch (_) {
      if (wanted()) _failClip(story);
    } finally {
      unawaited(made?.dispose());
    }
  }

  void _failClip(Story story) {
    setState(() {
      _releaseClip();
      clipFailed = true;
    });
    progress.duration = _still;
    if (shown) {
      if (!paused && windowShown.value) progress.forward();
    } else if (posterShown) {
      _displayed(story);
    }
  }

  /// Keeps the bar with the video: it runs by itself between the player's updates, waits while the video loads, and is
  /// put right when it's off.
  void _clipChanged() {
    final value = clip?.value;
    if (value == null || closing) return;
    if (value.hasError) return _failClip(current);
    if (value.isCompleted) {
      if (!paused) _move(1);
      return;
    }
    if (paused || !value.isPlaying || value.isBuffering) return progress.stop();
    if (value.position == Duration.zero) return; // asked to play, not there yet
    if (!shown) _displayed(current);
    final length = value.duration.inMilliseconds;
    final at = value.position.inMilliseconds / length;
    if ((progress.value - at).abs() * length > 350) {
      progress.value = at.clamp(0, .999);
      clipEnd?.cancel(); // the bar was done, but the video isn't
    }
    if (!progress.isAnimating && !progress.isCompleted) progress.forward();
  }

  void _setMuted(bool off) {
    setState(() => muted = off);
    unawaited(VideoVolume.load().then((level) => clip?.setVolume(muted ? 0 : level)));
  }

  /// Holds the story (a finger on it, or a sheet over it) until [_resume].
  void _hold() {
    paused = true;
    progress.stop();
    clipEnd?.cancel();
    unawaited(clip?.pause());
  }

  bool get own => current.mine || current.author == widget.state.user?.id;
  bool paused = false;
  bool sheetOpen = false;
  Offset drag = Offset.zero;
  late final String? session;

  void _resume() {
    if (closing) return;
    paused = false;
    final clip = this.clip;
    if (!current.active || (clip?.value.isCompleted ?? false)) {
      _move(1);
    } else if (clip != null) {
      unawaited(clip.play());
    } else if (_bySelf && windowShown.value) {
      progress.forward();
    }
  }

  void _resumeDrag() {
    if (closing) return;
    if (pulling) _animatePull(Offset.zero, 260, Curves.easeOutBack);
    pulling = false;
    if (paused && !sheetOpen) _resume();
  }

  void _startDrag(DragStartDetails details) {
    if (closing) return;
    drag = Offset.zero;
    pulling = false;
    settle.stop();
    _hold();
  }

  void _updateDrag(DragUpdateDetails details) {
    if (closing) return;
    drag += details.delta;
    // Decide once the finger has moved a little: a mostly downward drag pulls the story along with it.
    if (!pulling && drag.distance > 8 && drag.dy > 0 && drag.dy > drag.dx.abs()) pulling = true;
    if (pulling) pull.value = Offset(drag.dx * .6, math.max(0, drag.dy));
  }

  void _animatePull(Offset to, int milliseconds, Curve curve, {VoidCallback? then}) {
    settleFrom = pull.value;
    settleTo = to;
    settle.duration = Motion.time(context, milliseconds);
    final run = settle.forward(from: 0).orCancel;
    void step() => pull.value = Offset.lerp(settleFrom, settleTo, curve.transform(settle.value))!;
    settle.addListener(step);
    run.then((_) => then?.call(), onError: (Object _) {}).whenComplete(() => settle.removeListener(step));
    if (settle.duration == Duration.zero) step();
  }

  /// Slides the story down and fades it out, then closes the viewer, and runs [after] once it's gone.
  void _close({VoidCallback? after}) {
    if (closing || !mounted) return;
    closing = true;
    _hold();
    expiry?.cancel();
    final height = MediaQuery.sizeOf(context).height;
    _animatePull(
      Offset(pull.value.dx, height),
      200,
      Curves.easeIn,
      then: () {
        if (!mounted) return;
        Navigator.pop(context);
        after?.call();
      },
    );
  }

  void _endDrag(DragEndDetails details) {
    if (closing) return;
    final velocity = details.velocity.pixelsPerSecond;
    if (pulling) {
      if (drag.dy > 110 || (velocity.dy > 600 && drag.dy > 20)) {
        _close();
      } else {
        _animatePull(Offset.zero, 260, Curves.easeOutBack);
        _resume();
      }
      return;
    }
    if (drag.distance < 42 && velocity.distance < 350) {
      _resume();
      return;
    }
    final direction = drag.distance >= 42 ? drag : velocity;
    final vertical = direction.dy.abs() > direction.dx.abs();
    final forward = (vertical ? direction.dy : direction.dx) < 0;
    if (vertical) {
      if (forward) {
        _actions();
      } else {
        _close();
      }
    } else {
      _move(forward ? 1 : -1, skipAuthor: widget.authors.length > 1);
    }
  }

  Future<void> _actions() async {
    if (sheetOpen) return;
    if (current.official && !own) {
      _resume();
      return;
    }
    if (!current.active || session != widget.state.api.token) {
      _close();
      return;
    }
    sheetOpen = true;
    _hold();
    final story = current;
    final viewers = own ? widget.state.api.storyViewers(story.id) : null;
    final sent = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => SafeArea(
        top: false,
        child: viewers != null ? _StoryViewers(viewers) : _StoryReply(widget.state, story, session),
      ),
    );
    if (!mounted) return;
    sheetOpen = false;
    if (sent == true) showMessage(context, 'Reply sent');
    _resume();
  }

  /// Asks, then takes your story down for everyone.
  Future<void> _delete() async {
    if (sheetOpen || closing) return;
    sheetOpen = true;
    _hold();
    final story = current;
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.storyDeleteQuestion),
        content: Text(context.l10n.storyDeleteWarning),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(context.l10n.cancel)),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: danger, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.l10n.delete),
          ),
        ],
      ),
    );
    Object? problem;
    if (sure == true) {
      try {
        await widget.state.deleteStory(story);
      } catch (error) {
        problem = error;
      }
    }
    if (!mounted) return;
    sheetOpen = false;
    if (sure == true && problem == null) {
      showMessage(context, context.l10n.storyDeleted);
      return _gone(story);
    }
    if (problem != null) {
      showMessage(context, problem is ApiException ? problem.message : context.l10n.storyDeleteFailed);
    }
    _resume();
  }

  /// Takes a deleted story out of the ones being watched: on to the next one, else the one before it, else it closes.
  void _gone(Story story) {
    if (closing) return;
    final list = widget.authors.firstWhere((list) => list.contains(story));
    // You can have moved on while it was being deleted.
    final here = identical(list, stories), watching = story == current;
    if (here && list.length == 1) return _close();
    setState(() {
      final at = list.indexOf(story);
      list.removeAt(at);
      if (here && (at < index || index == list.length)) index--;
      if (watching) _load();
    });
    if (!watching) _resume();
  }

  void _move(int step, {bool skipAuthor = false}) {
    if (ModalRoute.of(context)?.isCurrent != true) return;
    // Swipes switch authors. Taps and playback walk through each author's frames.
    final firstGroup = skipAuthor ? author + step : author;
    for (var group = firstGroup; group >= 0 && group < widget.authors.length; group += step) {
      final list = widget.authors[group];
      final direction = skipAuthor ? 1 : step;
      final start = group == author ? index + step : (direction > 0 ? 0 : list.length - 1);
      for (var next = start; next >= 0 && next < list.length; next += direction) {
        if (!list[next].active) continue;
        setState(() {
          author = group;
          index = next;
          _load();
        });
        return;
      }
    }
    if (step > 0) {
      _close();
    } else {
      _resume();
    }
  }

  /// How wide to decode a story: twice the widest it can be here (as sharp as whole), not a photo's 2560 pixels in a
  /// window where it shows 400. In steps, so dragging the window's edge doesn't decode it at every pixel.
  int get _width {
    final screen = MediaQuery.sizeOf(context);
    final widest = math.min(screen.width, screen.height * 9 / 16) * MediaQuery.devicePixelRatioOf(context);
    return math.max(1, (widest * 2 / 64).ceil()) * 64;
  }

  /// A video's first frame is there: enough when it can't be played.
  void _posterDisplayed() {
    posterShown = true;
    if (clipFailed) _displayed(current);
  }

  void _displayed(Story story) {
    if (shown) return;
    shown = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || story != current || !story.active) return;
      if (!paused && clip == null && windowShown.value) progress.forward();
      unawaited(
        widget.state.markWatched(story).catchError((Object _) {
          if (mounted) showMessage(context, 'Couldn’t save your viewing progress.');
        }),
      );
    });
  }

  @override
  void dispose() {
    windowShown.removeListener(_shownChanged);
    expiry?.cancel();
    _releaseClip();
    progress.dispose();
    settle.dispose();
    pull.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    // Back closes the story the same way as pulling it down.
    canPop: false,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) _close();
    },
    child: ValueListenableBuilder(
      valueListenable: pull,
      builder: (context, offset, child) {
        final height = MediaQuery.sizeOf(context).height;
        // 0 at rest, 1 once pulled half the screen down: the story shrinks to 85% and what's behind shows through.
        final t = (offset.dy / (height * .5)).clamp(0.0, 1.0);
        final away = closing ? settle.value : 0.0;
        return ColoredBox(
          color: Colors.black.withValues(alpha: (1 - .85 * t) * (1 - away)),
          child: Opacity(
            opacity: 1 - away,
            child: Transform.translate(
              offset: offset,
              child: Transform.scale(scale: 1 - .15 * t, child: child),
            ),
          ),
        );
      },
      child: _story(context),
    ),
  );

  Widget _story(BuildContext context) => Scaffold(
    backgroundColor: Colors.transparent,
    body: SafeArea(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanStart: _startDrag,
        onPanUpdate: _updateDrag,
        onPanEnd: _endDrag,
        onPanCancel: _resumeDrag,
        child: Column(
          children: [
            // Only the bar of the story on screen moves: the others, and the story itself, aren't drawn again for it.
            RepaintBoundary(
              child: Row(
                children: [
                  for (int i = 0; i < stories.length; i++)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.all(2),
                        child: AnimatedBuilder(
                          animation: i == index ? progress : const AlwaysStoppedAnimation<double>(0),
                          builder: (context, _) => LinearProgressIndicator(
                            value: i == index ? progress.value : (i < index ? 1.0 : 0.0),
                            color: Colors.white,
                            backgroundColor: Colors.white30,
                            minHeight: 3,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            ListTile(
              leading: current.official
                  ? const CircleAvatar(backgroundImage: _logo)
                  : Avatar(current.username),
              title: Text(current.username, style: const TextStyle(color: Colors.white)),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (current.video)
                    IconButton(
                      tooltip: muted ? context.l10n.unmute : context.l10n.mute,
                      icon: Icon(muted ? Icons.volume_off_rounded : Icons.volume_up_rounded, color: Colors.white),
                      onPressed: () => _setMuted(!muted),
                    ),
                  if (own && widget.onAdd != null)
                    IconButton(
                      tooltip: 'Add to your story',
                      icon: const Icon(Icons.add_circle_outline, color: Colors.white),
                      onPressed: () => _close(after: widget.onAdd),
                    ),
                  IconButton(
                    tooltip: 'Close',
                    icon: const Icon(Icons.close, color: Colors.white),
                    onPressed: _close,
                  ),
                ],
              ),
            ),
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: (tap) => _move(tap.localPosition.dx < MediaQuery.sizeOf(context).width / 3 ? -1 : 1),
                onLongPressStart: (_) => _hold(),
                onLongPressEnd: (_) => _resume(),
                child: Center(
                  child: FutureBuilder<Uint8List?>(
                    key: ValueKey(current.id),
                    future: image,
                    builder: (context, result) {
                      if (result.connectionState != ConnectionState.done) return const CircularProgressIndicator();
                      final bytes = result.data;
                      if (bytes == null && clip == null) return const Text('Story unavailable', style: TextStyle(color: Colors.white));
                      return StoryCanvas(
                        radius: 14,
                        image: current.video
                            ? StoryVideo(clip, poster: bytes, cacheWidth: _width, onDisplayed: _posterDisplayed)
                            : StoryPicture(bytes!, cacheWidth: _width, onDisplayed: () => _displayed(current)),
                        layers: layers,
                        onLink: (url) async {
                          sheetOpen = true;
                          _hold();
                          await openStoryLink(context, url);
                          if (!mounted) return;
                          sheetOpen = false;
                          _resume();
                        },
                      );
                    },
                  ),
                ),
              ),
            ),
            if (!current.official || own)
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Flexible(
                    child: TextButton.icon(
                      onPressed: _actions,
                      style: TextButton.styleFrom(foregroundColor: Colors.white),
                      icon: const Icon(Icons.keyboard_arrow_up),
                      label: Text(own ? 'Viewers' : 'Send message'),
                    ),
                  ),
                  if (own)
                    Flexible(
                      child: TextButton.icon(
                        key: const ValueKey('story-delete'),
                        onPressed: _delete,
                        style: TextButton.styleFrom(foregroundColor: Colors.white),
                        icon: const Icon(Icons.delete_outline),
                        label: Text(context.l10n.delete),
                      ),
                    ),
                ],
              ),
          ],
        ),
      ),
    ),
  );
}

class _StoryViewers extends StatelessWidget {
  const _StoryViewers(this.viewers);
  final Future<List<String>> viewers;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: MediaQuery.sizeOf(context).height * 0.5,
    child: FutureBuilder<List<String>>(
      future: viewers,
      builder: (context, result) {
        if (result.hasError) return const Center(child: Text('Couldn’t load viewers.'));
        final names = result.data;
        if (names == null) return const Center(child: CircularProgressIndicator());
        return Column(
          children: [
            Text('Seen by ${names.length}', style: Theme.of(context).textTheme.titleLarge),
            Expanded(
              child: names.isEmpty
                  ? const Center(child: Text('No views yet'))
                  : ListView.builder(
                      itemCount: names.length,
                      itemBuilder: (_, i) => ListTile(leading: Avatar(names[i]), title: Text(names[i])),
                    ),
            ),
          ],
        );
      },
    ),
  );
}

class _StoryReply extends StatefulWidget {
  const _StoryReply(this.state, this.story, this.session);
  final AppState state;
  final Story story;
  final String? session;

  @override
  State<_StoryReply> createState() => _StoryReplyState();
}

class _StoryReplyState extends State<_StoryReply> {
  final message = TextEditingController();
  bool sending = false;
  String? error;

  @override
  void dispose() {
    message.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = message.text.trim();
    if (sending || text.isEmpty) return;
    if (!widget.story.active || widget.session != widget.state.api.token) {
      setState(() => error = 'This story is no longer available.');
      return;
    }
    setState(() {
      sending = true;
      error = null;
    });
    try {
      await widget.state.sendDm(
        widget.story.author,
        '${ChatMessage.storyReplyMark}$text',
        storyId: widget.story.id,
      );
      if (mounted && ModalRoute.of(context)?.isCurrent == true) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        sending = false;
        error = e is ApiException ? e.message : 'Couldn’t send your reply. Try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: EdgeInsets.fromLTRB(16, 0, 16, MediaQuery.viewInsetsOf(context).bottom + 16),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('Reply privately to ${widget.story.username}', style: Theme.of(context).textTheme.titleMedium),
        Wrap(
          children: [
            for (final emoji in ['❤️', '😂', '🔥', '👏', '😍'])
              TextButton(
                onPressed: sending
                    ? null
                    : () {
                        message.text += emoji;
                        message.selection = TextSelection.collapsed(offset: message.text.length);
                      },
                child: Text(emoji, style: const TextStyle(fontSize: 24)),
              ),
          ],
        ),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: message,
                autofocus: true,
                readOnly: sending,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _send(),
                decoration: InputDecoration(hintText: 'Send a message', errorText: error, errorMaxLines: 3),
              ),
            ),
            IconButton(
              tooltip: 'Send',
              onPressed: sending ? null : _send,
              icon: sending
                  ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator())
                  : const Icon(Icons.send),
            ),
          ],
        ),
      ],
    ),
  );
}
