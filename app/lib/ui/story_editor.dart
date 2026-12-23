import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show ImageFilter;

import 'package:flutter/rendering.dart' show RenderStack;
import 'package:flutter/services.dart' show TextInputFormatter;
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart';

import '../api.dart' show OutgoingPicture;
import '../l10n/language.dart';
import '../video_poster.dart';
import '../video_source.dart';
import 'theme.dart';
import 'unsaved_work.dart';
import 'video_view.dart' show VideoVolume;

const _palette = [
  Colors.white,
  Colors.black,
  Color(0xffc9f569),
  Color(0xffffae63),
  Color(0xfffd7695),
  Color(0xffb6a2ff),
  Color(0xff74ddff),
  Color(0xffffdf69),
];
const _stickers = [
  '❤️',
  '🔥',
  '✨',
  '🎮',
  '🎉',
  '😎',
  '😂',
  '😍',
  '🥳',
  '👀',
  '🚀',
  '🍀',
  '💯',
  '🌈',
  '🦋',
  '🎧',
  '🌙',
  '⚡',
  '🐾',
  '🏆',
];

Uri? storyUrl(String value) {
  final uri = Uri.tryParse(value);
  if (value.length > 512 ||
      RegExp(r'[\s\\]').hasMatch(value) ||
      uri == null ||
      !['http', 'https'].contains(uri.scheme) ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty) {
    return null;
  }
  return uri;
}

/// How long a link's own wording can be, in UTF-16 units (the server's limit too, stories.mjs).
const _wordingMax = 160;

/// [value] as a link's wording: one line, without the invisible characters the server refuses. Empty if it's no wording.
String _wording(Object? value) => value is! String || value.length > _wordingMax
    ? ''
    : value.replaceAll(RegExp(r'[\u0000-\u001f\u202a-\u202e\u2066-\u2069]+'), ' ').trim();

class StoryLayer {
  StoryLayer(this.kind, this.text);
  final String kind;
  String text;

  /// What a link says instead of its site's name (empty: the site's name). Apps from before this show the name.
  String label = '';
  double x = .5, y = .5, scale = 1, angle = 0;
  int style = 0, color = 0;
  Map<String, dynamic> toJson() => {
    'kind': kind,
    'text': text,
    if (label.isNotEmpty) 'label': label,
    'x': x,
    'y': y,
    'angle': angle,
    'scale': scale,
    'style': style,
    'color': color,
  };
  static String encode(List<StoryLayer> items) => base64Url.encode(utf8.encode(jsonEncode(items)));
  static List<StoryLayer> decode(String? raw) {
    if (raw == null || raw.length > 6000) return [];
    try {
      final data = jsonDecode(utf8.decode(base64Url.decode(raw))) as List;
      if (data.length > 16) return [];
      return data.map((e) {
        final item = StoryLayer(e['kind'], e['text'])
          ..x = (e['x'] as num).clamp(0, 1).toDouble()
          ..y = (e['y'] as num).clamp(0, 1).toDouble()
          ..scale = (e['scale'] as num).clamp(.4, 3).toDouble()
          ..angle = (e['angle'] as num).clamp(-7, 7).toDouble()
          ..style = (e['style'] as int).clamp(0, 5)
          ..color = (e['color'] as int).clamp(0, 7);
        if (item.kind == 'link') {
          if (storyUrl(item.text) == null) throw const FormatException();
          item.label = _wording(e['label']);
        }
        return item;
      }).toList();
    } catch (_) {
      return [];
    }
  }
}

Future<void> openStoryLink(BuildContext context, String value) async {
  final url = storyUrl(value);
  if (url == null) return;
  final yes = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Open external link?'),
      content: SingleChildScrollView(child: Text(url.toString(), textDirection: TextDirection.ltr)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Open')),
      ],
    ),
  );
  if (yes != true) return;
  try {
    if (await launchUrl(url, mode: LaunchMode.externalApplication)) return;
  } catch (_) {}
  if (context.mounted) showMessage(context, 'Couldn’t open this link.');
}

/// A story's picture on its 9:16 canvas: the whole picture in the middle, and the space around it filled with a
/// blurred, darkened copy of it (never flat black). The same in the editor and the viewer, so what you make is what
/// your friends see.
class StoryPicture extends StatefulWidget {
  const StoryPicture(this.bytes, {super.key, this.onDisplayed, this.cacheWidth, this.keep = false});
  final Uint8List bytes;

  /// How wide to decode it, where it's shown small; its full size when null.
  final int? cacheWidth;

  /// Leaves it in Flutter's picture cache when it goes, for one shown again from the same [bytes] later. Any other would
  /// only push out pictures that can still show: a story is fetched again each time it's watched.
  final bool keep;
  final VoidCallback? onDisplayed;

  @override
  State<StoryPicture> createState() => _StoryPictureState();
}

class _StoryPictureState extends State<StoryPicture> {
  static const _blurred = 48;

  void _forget(StoryPicture old) {
    if (old.keep) return;
    for (final width in [_blurred, old.cacheWidth]) {
      ResizeImage.resizeIfNeeded(width, null, MemoryImage(old.bytes))
          .obtainKey(ImageConfiguration.empty)
          .then((key) => PaintingBinding.instance.imageCache.evict(key, includeLive: false));
    }
  }

  @override
  void didUpdateWidget(StoryPicture old) {
    super.didUpdateWidget(old);
    if (old.bytes != widget.bytes || old.cacheWidth != widget.cacheWidth) _forget(old);
  }

  @override
  void dispose() {
    _forget(widget);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Colors.black,
    child: Stack(
      fit: StackFit.expand,
      children: [
        // Decoded tiny, so the blur is cheap and smooth.
        ImageFiltered(
          imageFilter: ImageFilter.blur(sigmaX: 14, sigmaY: 14, tileMode: TileMode.clamp),
          child: Image.memory(
            widget.bytes,
            fit: BoxFit.cover,
            cacheWidth: _blurred,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          ),
        ),
        const ColoredBox(color: Color(0x73000000)),
        Image.memory(
          widget.bytes,
          fit: BoxFit.contain,
          cacheWidth: widget.cacheWidth,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => const Center(
            child: Text('Story unavailable', style: TextStyle(color: Colors.white)),
          ),
          frameBuilder: (_, child, frame, _) {
            if (frame != null) widget.onDisplayed?.call();
            return child;
          },
        ),
      ],
    ),
  );
}

/// A story's video on the same canvas: whole, in the middle, on a blurred copy of its first frame ([poster]), which
/// also shows until the video is ready ([player]) and where it can't be played.
class StoryVideo extends StatelessWidget {
  const StoryVideo(this.player, {super.key, this.poster, this.cacheWidth, this.onDisplayed});
  final VideoPlayerController? player;
  final Uint8List? poster;

  /// As [StoryPicture]'s, for the [poster].
  final int? cacheWidth;

  /// The first frame is there.
  final VoidCallback? onDisplayed;

  @override
  Widget build(BuildContext context) {
    final player = this.player, poster = this.poster;
    final ready = player != null && player.value.isInitialized;
    return ColoredBox(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (poster != null) StoryPicture(poster, cacheWidth: cacheWidth, onDisplayed: onDisplayed),
          // Taps and swipes are the story's, not the video's (a browser's own video would take them).
          if (ready)
            IgnorePointer(
              child: Center(
                child: AspectRatio(aspectRatio: player.value.aspectRatio, child: VideoPlayer(player)),
              ),
            ),
        ],
      ),
    );
  }
}

/// Opens a video that isn't sent yet in a player; tests put their own in.
@visibleForTesting
Future<VideoPlayerController?> Function(OutgoingPicture video) storyClipOpener = _openClip;

var _clips = 0;
Future<VideoPlayerController?> _openClip(OutgoingPicture video) async {
  final VideoPlayerController? player;
  if (video.file case final file?) {
    player = sendingController(file);
  } else {
    // Never the name of a video kept from before (they outlive the app).
    final id = 'story-new-${DateTime.now().millisecondsSinceEpoch}-${_clips++}';
    player = await videoController(id, () async => video.bytes);
  }
  try {
    await player?.initialize();
    return player;
  } catch (_) {
    unawaited(player?.dispose());
    rethrow;
  }
}

// Keep a single 360 × 640 design space across editor, preview and viewer.
class StoryCanvas extends StatelessWidget {
  const StoryCanvas({
    super.key,
    required this.image,
    required this.layers,
    this.selected,
    this.onSelect,
    this.onEdit,
    this.onLink,
    this.radius = 0,
  });
  final Widget image;

  /// How round the canvas's corners are, in screen pixels.
  final double radius;
  final List<StoryLayer> layers;
  final StoryLayer? selected;
  final ValueChanged<StoryLayer>? onSelect, onEdit;
  final ValueChanged<String>? onLink;
  @override
  Widget build(BuildContext context) => AspectRatio(
    aspectRatio: 9 / 16,
    child: ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: FittedBox(
        fit: BoxFit.contain,
        child: SizedBox(
          width: 360,
          height: 640,
          child: Stack(
            fit: StackFit.expand,
            children: [
              image,
              for (final item in layers)
                Positioned(
                  key: ObjectKey(item),
                  left: item.x * 360 - 150,
                  top: item.y * 640 - 110,
                  width: 300,
                  height: 220,
                  child: Center(
                    child: Transform.rotate(
                      angle: item.angle,
                      child: Transform.scale(scale: item.scale, child: _handle(item)),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );
  Widget _handle(StoryLayer item) {
    final sticker = item.kind == 'sticker', link = item.kind == 'link';
    final ink = _palette[item.color];
    final label = link ? '↗  ${item.label.isEmpty ? storyUrl(item.text)?.host ?? '' : item.label}' : item.text;
    final child = Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: sticker
            ? null
            : link || item.style >= 3
            ? Colors.black87
            : null,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(width: 1.5, color: item == selected ? accent : Colors.transparent),
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 270),
          child: Text(
            label,
            textScaler: TextScaler.noScaling,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: sticker
                  ? 64
                  : link
                  ? 18
                  : 28,
              fontWeight: item.style % 3 == 1 ? FontWeight.w400 : FontWeight.w800,
              fontStyle: item.style % 3 == 2 ? FontStyle.italic : FontStyle.normal,
              color: link ? Colors.white : ink,
              shadows: [Shadow(color: ink == Colors.black ? Colors.white70 : Colors.black87, blurRadius: 5)],
            ),
          ),
        ),
      ),
    );
    if (onSelect == null) {
      return link
          ? GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => onLink?.call(item.text), child: child)
          : IgnorePointer(child: child);
    }
    return _MoveLayer(item: item, select: onSelect!, edit: onEdit!, child: child);
  }
}

class _MoveLayer extends StatefulWidget {
  const _MoveLayer({required this.item, required this.select, required this.edit, required this.child});
  final StoryLayer item;
  final ValueChanged<StoryLayer> select, edit;
  final Widget child;
  @override
  State<_MoveLayer> createState() => _MoveLayerState();
}

class _MoveLayerState extends State<_MoveLayer> {
  double base = 1, turn = 0;
  Offset start = Offset.zero, origin = Offset.zero;
  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: () => widget.select(widget.item),
    onDoubleTap: () => widget.edit(widget.item),
    onScaleStart: (d) {
      final i = widget.item;
      widget.select(i);
      base = i.scale;
      turn = i.angle;
      start = d.focalPoint;
      origin = Offset(i.x, i.y);
    },
    onScaleUpdate: (d) {
      final i = widget.item;
      final canvas = context.findAncestorRenderObjectOfType<RenderStack>();
      if (canvas == null) return;
      final delta = canvas.globalToLocal(d.focalPoint) - canvas.globalToLocal(start);
      i.x = (origin.dx + delta.dx / 360).clamp(.04, .96);
      i.y = (origin.dy + delta.dy / 640).clamp(.03, .97);
      i.scale = (base * d.scale).clamp(.4, 3.0);
      i.angle = (turn + d.rotation).remainder(2 * math.pi);
      widget.select(i);
    },
    child: widget.child,
  );
}

/// What the editor shares: the picture or video (a new one if it was retaken) and its elements, encoded (empty for none).
class StoryDraft {
  const StoryDraft(this.picture, this.layers, {this.official = false});
  final bool official;
  final OutgoingPicture picture;
  final String layers;
}

/// Makes a story out of a [picture] or a video: text, stickers and links on top, a preview, then share. Pops with a
/// [StoryDraft], whose picture is then the caller's to let go of, or nothing when closed.
class StoryEditor extends StatefulWidget {
  const StoryEditor(this.picture, {super.key, this.username, this.retake, this.canPostOfficial = false});
  final bool canPostOfficial;
  final OutgoingPicture picture;

  /// Who is posting, for the small picture on the "Your story" button.
  final String? username;

  /// Takes another picture (or films another video) in place of this one (the camera button); none hides the button.
  final Future<OutgoingPicture?> Function(BuildContext context)? retake;
  @override
  State<StoryEditor> createState() => _StoryEditorState();
}

class _StoryEditorState extends State<StoryEditor> with UnsavedWork {
  final layers = <StoryLayer>[];
  StoryLayer? selected;
  bool preview = false;
  late OutgoingPicture picture = widget.picture;

  /// Handed over with a [StoryDraft]: it isn't this page's any more.
  bool shared = false;

  /// The video playing over and over behind the elements, and its first frame (null for a picture, or until ready).
  VideoPlayerController? clip;
  Uint8List? poster;

  /// This device can't play the video (a format it doesn't know). It can still be shared: the server makes it one
  /// everyone can play.
  bool unplayable = false;

  bool get video => picture.video;

  @override
  void initState() {
    super.initState();
    unawaited(_open());
  }

  @override
  void dispose() {
    unawaited(_close(clip, shared ? null : picture));
    super.dispose();
  }

  /// Lets go of a player, then of the video it played if that's [unwanted]: Windows can't delete one that's open.
  static Future<void> _close(VideoPlayerController? player, OutgoingPicture? unwanted) async {
    try {
      await player?.dispose();
    } finally {
      unwanted?.discard();
    }
  }

  /// Shows [picture], in place of [before] if it was taken again.
  Future<void> _open([OutgoingPicture? before]) async {
    final old = clip, shown = picture;
    clip = null;
    poster = null;
    unplayable = false;
    unawaited(_close(old, before));
    if (!shown.video) return;
    bool current() => mounted && identical(shown, picture);
    final file = shown.file;
    unawaited(
      (file == null ? videoPoster(shown.bytes, shown.type) : videoPosterOf(file.path)).then((frame) {
        if (current() && frame != null) setState(() => poster = frame);
      }, onError: (Object _) {}),
    );
    VideoPlayerController? made;
    try {
      made = await storyClipOpener(shown);
      if (made == null) throw StateError('no player');
      if (!current()) return;
      await made.setLooping(true);
      await made.setVolume(await VideoVolume.load());
      if (!current()) return;
      final ready = made;
      made = null;
      setState(() => clip = ready);
      await ready.play();
    } catch (_) {
      if (current() && clip == null) setState(() => unplayable = true);
    } finally {
      unawaited(made?.dispose());
    }
  }

  /// Whether the tool column shows each tool's name, like the chevron under it in other story apps.
  bool labels = false;
  void select(StoryLayer i) => setState(() => selected = i);
  Future<void> edit(String kind, [StoryLayer? existing]) async {
    if (existing == null && layers.length >= 16) {
      showMessage(context, 'Up to 16 elements per Story.');
      return;
    }
    final link = kind == 'link';
    var wording = existing?.label ?? '';
    String? result;
    if (kind == 'sticker') {
      result = await showModalBottomSheet<String>(
        context: context,
        builder: (ctx) => SafeArea(
          child: SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Wrap(
                alignment: WrapAlignment.center,
                children: [
                  for (final s in _stickers)
                    TextButton(
                      onPressed: () => Navigator.pop(ctx, s),
                      child: Text(s, style: const TextStyle(fontSize: 32)),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
    } else {
      var value = existing?.text ?? '';
      String? error;
      void done(BuildContext ctx, StateSetter refresh) {
        final v = value.trim();
        if (v.isEmpty || link && storyUrl(v) == null) {
          refresh(() => error = link ? 'Enter an http or https address' : 'Enter some text');
          return;
        }
        Navigator.pop(ctx, v);
      }

      result = await showDialog<String>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, refresh) => AlertDialog(
            title: Text(link ? 'Link' : 'Text'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextFormField(
                    initialValue: value,
                    autofocus: true,
                    maxLines: link ? 1 : 5,
                    maxLength: link ? 512 : 160,
                    keyboardType: link ? TextInputType.url : TextInputType.multiline,
                    textInputAction: link ? TextInputAction.next : null,
                    decoration: InputDecoration(
                      hintText: link ? 'https://example.com' : 'Write something',
                      errorText: error,
                      errorMaxLines: 2,
                    ),
                    // The wording's hint follows the address.
                    onChanged: (v) => refresh(() {
                      value = v;
                      error = null;
                    }),
                  ),
                  if (link) ...[
                    const SizedBox(height: 14),
                    TextFormField(
                      initialValue: wording,
                      maxLength: 40,
                      // An emoji can be many units long: never more than the server takes.
                      inputFormatters: [
                        TextInputFormatter.withFunction((old, next) => next.text.length > _wordingMax ? old : next),
                      ],
                      textCapitalization: TextCapitalization.sentences,
                      textInputAction: TextInputAction.done,
                      decoration: InputDecoration(
                        labelText: ctx.l10n.storyLinkWording,
                        // What it says when this is left empty.
                        hintText: storyUrl(value.trim())?.host ?? 'example.com',
                        floatingLabelBehavior: FloatingLabelBehavior.always,
                      ),
                      onChanged: (v) => wording = v,
                      onFieldSubmitted: (_) => done(ctx, refresh),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
              FilledButton(
                onPressed: () => done(ctx, refresh),
                child: const Text('Done'),
              ),
            ],
          ),
        ),
      );
    }
    if (!mounted || result == null) return;
    final i = existing ?? StoryLayer(kind, result);
    setState(() {
      i.text = result!;
      i.label = _wording(wording);
      if (existing == null) {
        i.y = .35 + (layers.length % 5) * .09;
        layers.add(i);
      }
      selected = i;
    });
  }

  Future<void> shareOfficial() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Share as Destinova?'),
        content: const Text('Everyone will see this story under the Destinova name for 24 hours.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Share with everyone')),
        ],
      ),
    );
    if (mounted && confirmed == true) share(official: true);
  }

  void share({bool official = false}) {
    final data = layers.isEmpty ? '' : StoryLayer.encode(layers);
    if (data.length > 6000) {
      showMessage(context, 'Shorten the text or remove an element before sharing.');
      return;
    }
    shared = true;
    Navigator.pop(context, StoryDraft(picture, data, official: official));
  }

  Future<void> _retake() async {
    final next = await widget.retake?.call(context);
    if (next == null) return;
    // Closed meanwhile, or on its way out: the one before is being shared then.
    if (!mounted || shared) return next.discard();
    final before = picture;
    setState(() => picture = next);
    unawaited(_open(before));
  }

  @override
  Widget build(BuildContext context) {
    final i = selected;
    final translucent = Colors.black.withValues(alpha: .4);
    // A round button on a see-through dark circle, as on the canvas of other story apps.
    Widget round(String name, Widget icon, VoidCallback action, {double size = 44}) => IconButton(
      tooltip: name,
      onPressed: action,
      icon: icon,
      style: IconButton.styleFrom(
        backgroundColor: translucent,
        foregroundColor: Colors.white,
        fixedSize: Size.square(size),
        minimumSize: Size.square(size),
        padding: EdgeInsets.zero,
        shape: const CircleBorder(),
      ),
    );
    Widget tool(String name, IconData icon, VoidCallback action) => round(name, Icon(icon, size: 22), action, size: 40);
    const shadow = [Shadow(color: Colors.black54, blurRadius: 6)];

    final tools = <(String, Widget, VoidCallback)>[
      (
        'Text',
        const Text(
          'Aa',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: Colors.white),
        ),
        () => edit('text'),
      ),
      ('Sticker', const Icon(Icons.emoji_emotions_outlined), () => edit('sticker')),
      ('Link', const Icon(Icons.link), () => edit('link')),
      ('Preview', const Icon(Icons.visibility_outlined), () => setState(() => preview = true)),
      if (widget.retake != null)
        ('Camera', Icon(video ? Icons.videocam_outlined : Icons.photo_camera_outlined), _retake),
    ];

    final canvas = Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            // A tap on the picture (not on an element) puts the element tools away.
            onTap: preview || i == null ? null : () => setState(() => selected = null),
            child: StoryCanvas(
              radius: 20,
              image: video ? StoryVideo(clip, poster: poster) : StoryPicture(picture.bytes),
              layers: layers,
              selected: preview ? null : i,
              onSelect: preview ? null : select,
              onEdit: (item) => edit(item.kind, item),
              onLink: (url) => openStoryLink(context, url),
            ),
          ),
        ),
        if (video && clip == null)
          Center(
            child: unplayable
                ? Container(
                    margin: const EdgeInsets.symmetric(horizontal: 40),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(14)),
                    child: Text(
                      context.l10n.storyVideoNoPreview,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white),
                    ),
                  )
                : const CircularProgressIndicator(color: Colors.white),
          ),
        Positioned(
          left: 10,
          top: 10,
          child: round(preview ? 'Back to editing' : 'Close', Icon(preview ? Icons.arrow_back : Icons.close), () {
            if (preview) {
              setState(() => preview = false);
            } else {
              Navigator.pop(context);
            }
          }),
        ),
        if (preview)
          Positioned(
            top: 20,
            left: 60,
            right: 60,
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                decoration: BoxDecoration(color: translucent, borderRadius: BorderRadius.circular(20)),
                child: const Text(
                  'Preview · 24 hours',
                  style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
                ),
              ),
            ),
          )
        else
          Positioned(
            right: 10,
            top: 10,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (final (name, icon, action) in tools)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (labels)
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: Text(
                              name,
                              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, shadows: shadow),
                            ),
                          ),
                        round(name, icon, action),
                      ],
                    ),
                  ),
                IconButton(
                  tooltip: labels ? 'Hide tool names' : 'Show tool names',
                  onPressed: () => setState(() => labels = !labels),
                  style: IconButton.styleFrom(shape: const CircleBorder()),
                  icon: Icon(
                    labels ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down,
                    color: Colors.white,
                    shadows: shadow,
                  ),
                ),
              ],
            ),
          ),
        if (!preview)
          Positioned(
            left: 8,
            right: 8,
            bottom: 12,
            child: i == null
                ? layers.isEmpty
                      ? const SizedBox.shrink()
                      : const Center(
                          child: Text(
                            'Drag to move · Pinch to resize and rotate',
                            style: TextStyle(color: Colors.white70, fontSize: 13, shadows: shadow),
                          ),
                        )
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (i.kind == 'text')
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              tool(
                                'Text style',
                                Icons.format_bold,
                                () => setState(() => i.style = (i.style + 1) % 3 + i.style ~/ 3 * 3),
                              ),
                              const SizedBox(width: 6),
                              tool(
                                'Text background',
                                Icons.format_color_fill,
                                () => setState(() => i.style = (i.style + 3) % 6),
                              ),
                              for (var c = 0; c < _palette.length; c++)
                                IconButton(
                                  tooltip: 'Color ${c + 1}',
                                  onPressed: () => setState(() => i.color = c),
                                  icon: Container(
                                    width: 26,
                                    height: 26,
                                    decoration: BoxDecoration(
                                      color: _palette[c],
                                      shape: BoxShape.circle,
                                      border: Border.all(color: i.color == c ? accent : Colors.white, width: 2),
                                    ),
                                    child: i.color == c
                                        ? Icon(Icons.check, size: 15, color: c == 1 ? Colors.white : Colors.black)
                                        : null,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      const SizedBox(height: 6),
                      // Wraps onto a second line on narrow screens, so every tool stays in reach.
                      Wrap(
                        alignment: WrapAlignment.center,
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final (name, icon, action) in <(String, IconData, VoidCallback)>[
                            ('Edit element', Icons.edit_outlined, () => edit(i.kind, i)),
                            ('Smaller', Icons.remove, () => setState(() => i.scale = (i.scale - .15).clamp(.4, 3.0))),
                            ('Larger', Icons.add, () => setState(() => i.scale = (i.scale + .15).clamp(.4, 3.0))),
                            (
                              'Rotate left',
                              Icons.rotate_left,
                              () => setState(() => i.angle = (i.angle - math.pi / 12).remainder(2 * math.pi)),
                            ),
                            (
                              'Rotate right',
                              Icons.rotate_right,
                              () => setState(() => i.angle = (i.angle + math.pi / 12).remainder(2 * math.pi)),
                            ),
                            (
                              'Bring to front',
                              Icons.flip_to_front,
                              () => setState(() {
                                layers.remove(i);
                                layers.add(i);
                              }),
                            ),
                            (
                              'Delete element',
                              Icons.delete_outline,
                              () => setState(() {
                                layers.remove(i);
                                selected = null;
                              }),
                            ),
                          ])
                            tool(name, icon, action),
                        ],
                      ),
                    ],
                  ),
          ),
      ],
    );

    final me = widget.username;
    final bottom = Padding(
      padding: const EdgeInsets.fromLTRB(4, 10, 4, 6),
      child: Row(
        children: [
          Expanded(
            child: FilledButton(
              onPressed: share,
              style: FilledButton.styleFrom(
                backgroundColor: Colors.white.withValues(alpha: .14),
                foregroundColor: Colors.white,
                minimumSize: const Size.fromHeight(46),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                shape: const StadiumBorder(),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (me != null) ...[Avatar(me, size: 30), const SizedBox(width: 6)],
                  const Flexible(
                    child: Text(
                      'Your story',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 10),
          // Share, bottom right as in other story apps: one tap from a fresh picture to your story.
          Tooltip(
            message: 'Share story',
            child: FilledButton.icon(
              onPressed: share,
              style: FilledButton.styleFrom(
                backgroundColor: accent,
                foregroundColor: accentInk,
                minimumSize: const Size(46, 46),
                padding: const EdgeInsets.symmetric(horizontal: 16),
                shape: const StadiumBorder(),
              ),
              iconAlignment: IconAlignment.end,
              icon: const Icon(Icons.arrow_forward),
              label: const Text('Share', style: TextStyle(fontWeight: FontWeight.w800)),
            ),
          ),
        ],
      ),
    );

    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(6, 6, 6, 0),
              child: Column(
                children: [
                  Expanded(
                    child: Center(
                      child: AspectRatio(aspectRatio: 9 / 16, child: canvas),
                    ),
                  ),
                  if (widget.canPostOfficial)
                    TextButton.icon(
                      onPressed: shareOfficial,
                      style: TextButton.styleFrom(foregroundColor: Colors.white),
                      icon: Image.asset('assets/icon/icon_rounded.png', width: 24, height: 24, cacheWidth: 512),
                      label: const Text('Share as Destinova'),
                    ),
                  bottom,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
