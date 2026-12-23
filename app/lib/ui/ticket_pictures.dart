// Pictures and videos with tickets and their replies (screenshots or a recording of a bug, a sketch of an idea): picked,
// pasted or dropped while writing, uploaded to the tickets channel when it's sent, and shown with the ticket. Tap a
// picture to see it big, a video to play it.
import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pasteboard/pasteboard.dart';

import '../api.dart';
import '../browser_pictures.dart';
import '../picked_files.dart';
import '../pictures.dart';
import 'picture_full.dart';
import 'small_picture.dart';
import 'theme.dart';
import 'video_view.dart';

/// The most pictures, and videos, a ticket or a reply can have (as the server allows).
const maxTicketPictures = 6;
const maxTicketVideos = 2;

final _pictureFile = RegExp(r'\.(png|jpe?g|gif|webp|bmp|mp4|m4v|mov|webm)$', caseSensitive: false);

/// The pictures and videos of a ticket or reply being written: those it has already (when editing it) and new ones,
/// uploaded only when it's sent.
class TicketPictureDraft extends ChangeNotifier {
  TicketPictureDraft([List<ChatPicture> had = const []]) : kept = [...had];

  final List<ChatPicture> kept;
  final List<OutgoingPicture> added = [];

  /// New pictures already uploaded (by a send that then failed), so sending again doesn't upload them twice.
  final _uploaded = <OutgoingPicture, String>{};

  /// Pictures are being got ready.
  bool get adding => _pending > 0;
  int _pending = 0;
  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  int get count => kept.length + added.length;
  int get videoCount => kept.where((p) => p.video).length + added.where((p) => p.video).length;
  int get pictureCount => count - videoCount;
  bool get isEmpty => count == 0;

  /// No more pictures nor videos can be added.
  bool get full => pictureCount >= maxTicketPictures && videoCount >= maxTicketVideos;

  void removeKept(ChatPicture picture) {
    kept.remove(picture);
    notifyListeners();
  }

  void removeAdded(OutgoingPicture picture) {
    added.remove(picture);
    _uploaded.remove(picture);
    notifyListeners();
  }

  void clear() {
    kept.clear();
    added.clear();
    _uploaded.clear();
    notifyListeners();
  }

  /// Takes off the new ones that went with a reply.
  void sent(List<OutgoingPicture> pictures) {
    for (final p in pictures) {
      added.remove(p);
      _uploaded.remove(p);
    }
    notifyListeners();
  }

  /// Picked, pasted or dropped pictures (big photos made smaller) and videos (as they are), made ready to send, up to
  /// [maxTicketPictures] pictures and [maxTicketVideos] videos.
  Future<void> add(BuildContext context, List<Future<Uint8List> Function()> pictures, {int others = 0}) async {
    if (pictures.isEmpty) {
      if (others > 0) {
        showMessage(
          context,
          'Only pictures and videos can be added here (PNG, JPEG, WebP, GIF, BMP, MP4, MOV or WebM).',
        );
      }
      return;
    }
    if (_disposed) return;
    _pending++;
    notifyListeners();
    var tooMany = false;
    for (final bytes in pictures) {
      if (full) {
        tooMany = true;
        break;
      }
      try {
        final read = await bytes();
        if (_disposed) return;
        final videoType = videoTypeOf(read);
        if (videoType != null) {
          if (videoCount >= maxTicketVideos) {
            tooMany = true;
            continue;
          }
          if (read.length > maxVideoBytes) throw ApiException(413, 'Videos can be up to 250 MB.');
          // Its size from its own header (else wide, as most are).
          final (width, height) = videoSizeOf(read) ?? (1280, 720);
          added.add(OutgoingPicture(read, videoType, width, height));
        } else {
          if (pictureCount >= maxTicketPictures) {
            tooMany = true;
            continue;
          }
          final picture = await preparePicture(read);
          if (_disposed) return;
          if (pictureCount >= maxTicketPictures) {
            tooMany = true;
            continue;
          }
          added.add(picture);
        }
        notifyListeners();
      } catch (e) {
        if (_disposed) return;
        if (context.mounted) showError(context, e is ApiException ? e : 'That picture or video couldn’t be opened.');
      }
    }
    _pending--;
    notifyListeners();
    if (!context.mounted) return;
    if (tooMany) {
      showMessage(context, 'Add up to $maxTicketPictures pictures and $maxTicketVideos videos.');
    } else if (others > 0) {
      showMessage(context, 'Only the pictures and videos were added.');
    }
  }

  /// Pictures and videos from the phone's gallery or the computer's files.
  Future<void> pick(BuildContext context) async {
    if (full) return showMessage(context, 'Add up to $maxTicketPictures pictures and $maxTicketVideos videos.');
    final room =
        (maxTicketPictures - pictureCount).clamp(0, maxTicketPictures) +
        (maxTicketVideos - videoCount).clamp(0, maxTicketVideos);
    List<XFile> files;
    try {
      // Phones and browsers make big photos smaller here already; preparePicture does the rest. Videos go as they are.
      final picker = ImagePicker();
      files = room == 1
          ? [?await picker.pickMedia(maxWidth: 2560, maxHeight: 2560, imageQuality: 90)]
          : await picker.pickMultipleMedia(limit: room, maxWidth: 2560, maxHeight: 2560, imageQuality: 90);
    } catch (_) {
      if (context.mounted) showError(context, 'Couldn’t open your pictures and videos.');
      return;
    }
    try {
      if (files.isEmpty || !context.mounted) return;
      await add(context, [for (final file in files) () => _read(file)]);
    } finally {
      unawaited(dropPicked([for (final file in files) file.path]));
    }
  }

  /// A picked or pasted file's bytes; refused straight away when it's bigger than any video can be (so a long video
  /// isn't read into memory first).
  static Future<Uint8List> _read(XFile file) async {
    if (await file.length() > maxVideoBytes) throw ApiException(413, 'Videos can be up to 250 MB.');
    return file.readAsBytes();
  }

  /// Ctrl+V in the apps: a copied picture (a screenshot), or copied picture files on a computer. Copied words win:
  /// they paste into the text box as always. (The website gets its pastes from the browser: [TicketPictureListener].)
  Future<void> paste(BuildContext context) async {
    if (kIsWeb) return;
    try {
      final desktop =
          defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.linux;
      final files = desktop ? await Pasteboard.files() : const <String>[];
      final pictureFiles = files.where(_pictureFile.hasMatch).toList();
      if (pictureFiles.isNotEmpty) {
        if (context.mounted) await add(context, [for (final path in pictureFiles) () => _read(XFile(path))]);
        return;
      }
      final words = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
      if (words.trim().isNotEmpty) return;
      final image = await Pasteboard.image;
      if (image != null && image.isNotEmpty && context.mounted) await add(context, [() async => image]);
    } catch (_) {
      // Nothing that can be read as a picture: the paste stays what it was.
    }
  }

  /// Uploads the new pictures and videos to the tickets channel; the ids of all of them, in order, to send with it:
  /// the pictures' and the videos' apart. One can be added or taken off while another uploads: what's there in the end
  /// is sent, or of it only [only].
  Future<({List<String> pictures, List<String> videos})> upload(
    Api api,
    String channelId, {
    List<OutgoingPicture>? only,
  }) async {
    Iterable<OutgoingPicture> wanted() => added.where((p) => only == null || only.contains(p));
    OutgoingPicture? next() => wanted().where((p) => !_uploaded.containsKey(p)).firstOrNull;
    for (var p = next(); p != null; p = next()) {
      _uploaded[p] = (await api.uploadPicture(channelId, p)).id;
    }
    final pictures = <String>[], videos = <String>[];
    for (final p in kept) {
      (p.video ? videos : pictures).add(p.id);
    }
    for (final p in wanted()) {
      (p.video ? videos : pictures).add(_uploaded[p]!);
    }
    return (pictures: pictures, videos: videos);
  }
}

/// Around a text box (or a whole form): Ctrl+V with a copied picture adds it to [draft], and on the website pictures
/// pasted or dropped while this is the top screen do too.
class TicketPictureListener extends StatefulWidget {
  const TicketPictureListener({super.key, required this.draft, required this.child});
  final TicketPictureDraft draft;
  final Widget child;

  @override
  State<TicketPictureListener> createState() => _TicketPictureListenerState();
}

class _TicketPictureListenerState extends State<TicketPictureListener> {
  void Function()? _stop;

  @override
  void initState() {
    super.initState();
    _stop = listenForBrowserPictures(
      wanted: () => mounted && (ModalRoute.of(context)?.isCurrent ?? true),
      onPictures: (pictures, others) => unawaited(widget.draft.add(context, pictures, others: others)),
      onDrop: () {},
    );
  }

  @override
  void dispose() {
    _stop?.call();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    onKeyEvent: (node, event) {
      final keys = HardwareKeyboard.instance;
      if (event is KeyDownEvent &&
          event.logicalKey == LogicalKeyboardKey.keyV &&
          (keys.isControlPressed || keys.isMetaPressed) &&
          !keys.isAltPressed) {
        unawaited(widget.draft.paste(context));
      }
      // The text box still gets the paste (words paste as always).
      return KeyEventResult.ignored;
    },
    child: widget.child,
  );
}

/// The pictures and videos being added, each with ✕ to take it off. With [button], an "Add pictures or videos" button
/// after them.
class TicketPictureDraftView extends StatelessWidget {
  const TicketPictureDraftView(this.draft, {super.key, required this.api, this.button = true});
  final TicketPictureDraft draft;
  final Api api;
  final bool button;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: draft,
    builder: (context, _) {
      if (!button && draft.isEmpty && !draft.adding) return const SizedBox.shrink();
      return Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final p in draft.kept)
            _removable(_Thumb(api: api, sent: p, size: 72, video: p.video), () => draft.removeKept(p)),
          for (final p in draft.added)
            _removable(
              _Thumb(api: api, bytes: p.video ? null : p.bytes, size: 72, video: p.video),
              () => draft.removeAdded(p),
            ),
          if (draft.adding) const SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2)),
          if (button && !draft.full)
            OutlinedButton.icon(
              onPressed: draft.adding ? null : () => draft.pick(context),
              icon: const Icon(Icons.add_photo_alternate_outlined, size: 18),
              label: Text(draft.isEmpty ? 'Add pictures or videos' : 'Add more'),
            ),
        ],
      );
    },
  );

  Widget _removable(Widget child, VoidCallback onRemove) => Stack(
    clipBehavior: Clip.none,
    children: [
      child,
      Positioned(
        top: -6,
        right: -6,
        child: Material(
          color: Colors.black87,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onRemove,
            child: const Padding(
              padding: EdgeInsets.all(3),
              child: Tooltip(
                message: 'Remove',
                child: Icon(Icons.close, size: 14, color: Colors.white),
              ),
            ),
          ),
        ),
      ),
    ],
  );
}

/// A ticket's or reply's pictures and videos, side by side (wrapping), each kept in its own shape. Tap a picture to see
/// it big, a video to play it (in its own player, as in chats).
class TicketPictures extends StatelessWidget {
  const TicketPictures(this.pictures, {super.key, required this.api, this.height = 140});
  final List<ChatPicture> pictures;
  final Api api;
  final double height;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final p in pictures)
        if (p.video)
          ChatVideo.sent(
            p,
            api: api,
            key: ValueKey('video:${p.id}'),
            tile: Size(
              (height * 1.4 * p.width / (p.height == 0 ? 1 : p.height)).clamp(height * .8, height * 2.4).toDouble(),
              height * 1.4,
            ),
          )
        else
          _Thumb(
            api: api,
            sent: p,
            size: height,
            width: (height * p.width / (p.height == 0 ? 1 : p.height)).clamp(height * .5, height * 2).toDouble(),
          ),
    ],
  );
}

/// One picture: a sent one (loaded, and kept, as chat pictures are) or one not sent yet ([bytes]). A [video] being
/// added shows its first frame (a sent one's, from the server), or a dark card when there's none yet, with a play
/// sign on it.
class _Thumb extends StatefulWidget {
  const _Thumb({required this.api, this.sent, this.bytes, required this.size, this.width, this.video = false});
  final Api api;
  final ChatPicture? sent;
  final Uint8List? bytes;
  final double size;
  final double? width;
  final bool video;

  @override
  State<_Thumb> createState() => _ThumbState();
}

class _ThumbState extends State<_Thumb> {
  late Future<Uint8List?> _bytes = _load();

  Future<Uint8List?> _load() {
    if (widget.bytes != null) return Future.value(widget.bytes);
    final sent = widget.video ? widget.sent?.posterPicture : widget.sent;
    return sent == null ? Future.value(null) : Pictures.instance.load(widget.api, sent);
  }

  @override
  void didUpdateWidget(_Thumb old) {
    super.didUpdateWidget(old);
    if (old.sent?.id != widget.sent?.id || old.bytes != widget.bytes) _bytes = _load();
  }

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(8),
    child: SizedBox(
      width: widget.width ?? widget.size,
      height: widget.size,
      child: FutureBuilder<Uint8List?>(
        future: _bytes,
        builder: (context, snapshot) {
          final bytes = snapshot.data;
          Widget preview(Uint8List data) {
            final scale = MediaQuery.devicePixelRatioOf(context) * 2;
            return Image(
              image: sizedPreview(
                data,
                width: ((widget.width ?? widget.size) * scale).ceil(),
                height: (widget.size * scale).ceil(),
              ),
              fit: BoxFit.cover,
              gaplessPlayback: true,
            );
          }

          if (widget.video) {
            return Stack(
              fit: StackFit.expand,
              children: [
                if (bytes != null) preview(bytes) else const ColoredBox(color: Colors.black54),
                const Center(child: Icon(Icons.play_circle_outline_rounded, color: Colors.white, size: 30)),
              ],
            );
          }
          if (bytes == null) {
            return ColoredBox(
              color: Colors.black26,
              child: Center(
                child: snapshot.connectionState == ConnectionState.done
                    ? const Icon(Icons.broken_image_outlined, color: mutedText)
                    : const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)),
              ),
            );
          }
          return GestureDetector(
            onTap: () => showPictureFull(context, bytes),
            child: MouseRegion(
              cursor: SystemMouseCursors.zoomIn,
              child: preview(bytes),
            ),
          );
        },
      ),
    ),
  );
}
