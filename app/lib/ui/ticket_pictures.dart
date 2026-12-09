// Pictures with tickets and their replies (screenshots of a bug, a sketch of an idea): picked, pasted or dropped while
// writing, uploaded to the tickets channel when it's sent, and shown with the ticket. Tap one to see it big.
import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pasteboard/pasteboard.dart';

import '../api.dart';
import '../browser_pictures.dart';
import '../pictures.dart';
import 'chat_view.dart' show showPictureFull;
import 'theme.dart';

/// The most pictures a ticket, or a reply, can have (as the server allows).
const maxTicketPictures = 6;

final _pictureFile = RegExp(r'\.(png|jpe?g|gif|webp|bmp)$', caseSensitive: false);

/// The pictures of a ticket or reply being written: those it has already (when editing it) and new ones, uploaded
/// only when it's sent.
class TicketPictureDraft extends ChangeNotifier {
  TicketPictureDraft([List<ChatPicture> had = const []]) : kept = [...had];

  final List<ChatPicture> kept;
  final List<OutgoingPicture> added = [];

  /// New pictures already uploaded (by a send that then failed), so sending again doesn't upload them twice.
  final _uploaded = <OutgoingPicture, String>{};

  /// Pictures are being got ready.
  bool adding = false;

  int get count => kept.length + added.length;
  bool get isEmpty => count == 0;

  void removeKept(ChatPicture picture) {
    kept.remove(picture);
    notifyListeners();
  }

  void removeAdded(OutgoingPicture picture) {
    added.remove(picture);
    notifyListeners();
  }

  void clear() {
    kept.clear();
    added.clear();
    _uploaded.clear();
    notifyListeners();
  }

  /// Picked, pasted or dropped pictures, made ready to send (big photos smaller), up to [maxTicketPictures].
  Future<void> add(BuildContext context, List<Future<Uint8List>> pictures, {int others = 0}) async {
    if (pictures.isEmpty) {
      if (others > 0) showMessage(context, 'Only pictures can be added here (PNG, JPEG, WebP, GIF or BMP).');
      return;
    }
    adding = true;
    notifyListeners();
    var tooMany = false;
    for (final bytes in pictures) {
      if (count >= maxTicketPictures) {
        tooMany = true;
        break;
      }
      try {
        final read = await bytes;
        if (videoTypeOf(read) != null) throw ApiException(400, 'Only pictures can be added here, not videos.');
        added.add(await preparePicture(read));
        notifyListeners();
      } catch (e) {
        if (context.mounted) showError(context, e is ApiException ? e : 'That picture couldn’t be opened.');
      }
    }
    adding = false;
    notifyListeners();
    if (!context.mounted) return;
    if (tooMany) {
      showMessage(context, 'Add up to $maxTicketPictures pictures.');
    } else if (others > 0) {
      showMessage(context, 'Only the pictures were added.');
    }
  }

  /// Pictures from the phone's gallery or the computer's files.
  Future<void> pick(BuildContext context) async {
    final room = maxTicketPictures - count;
    if (room <= 0) return showMessage(context, 'Add up to $maxTicketPictures pictures.');
    List<XFile> files;
    try {
      final picker = ImagePicker();
      files = room == 1
          ? [?await picker.pickImage(source: ImageSource.gallery, maxWidth: 2560, maxHeight: 2560, imageQuality: 90)]
          : await picker.pickMultiImage(limit: room, maxWidth: 2560, maxHeight: 2560, imageQuality: 90);
    } catch (_) {
      if (context.mounted) showError(context, 'Couldn’t open your pictures.');
      return;
    }
    if (files.isEmpty || !context.mounted) return;
    await add(context, [for (final file in files) file.readAsBytes()]);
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
        if (context.mounted) await add(context, [for (final path in pictureFiles) XFile(path).readAsBytes()]);
        return;
      }
      final words = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
      if (words.trim().isNotEmpty) return;
      final image = await Pasteboard.image;
      if (image != null && image.isNotEmpty && context.mounted) await add(context, [Future.value(image)]);
    } catch (_) {
      // Nothing that can be read as a picture: the paste stays what it was.
    }
  }

  /// Uploads the new pictures to the tickets channel; the ids of all of them, in order, to send with it.
  Future<List<String>> upload(Api api, String channelId) async => [
    for (final p in kept) p.id,
    for (final p in added) _uploaded[p] ??= (await api.uploadPicture(channelId, p)).id,
  ];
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

/// The pictures being added, each with ✕ to take it off. With [button], an "Add pictures" button after them.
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
          for (final p in draft.kept) _removable(_Thumb(api: api, sent: p, size: 72), () => draft.removeKept(p)),
          for (final p in draft.added)
            _removable(_Thumb(api: api, bytes: p.bytes, size: 72), () => draft.removeAdded(p)),
          if (draft.adding) const SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2)),
          if (button && draft.count < maxTicketPictures)
            OutlinedButton.icon(
              onPressed: draft.adding ? null : () => draft.pick(context),
              icon: const Icon(Icons.add_photo_alternate_outlined, size: 18),
              label: Text(draft.isEmpty ? 'Add pictures' : 'Add more'),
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

/// A ticket's or reply's pictures, side by side (wrapping), each kept in its own shape. Tap one to see it big.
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
        _Thumb(
          api: api,
          sent: p,
          size: height,
          width: (height * p.width / (p.height == 0 ? 1 : p.height)).clamp(height * .5, height * 2).toDouble(),
        ),
    ],
  );
}

/// One picture: a sent one (loaded, and kept, as chat pictures are) or one not sent yet ([bytes]).
class _Thumb extends StatefulWidget {
  const _Thumb({required this.api, this.sent, this.bytes, required this.size, this.width});
  final Api api;
  final ChatPicture? sent;
  final Uint8List? bytes;
  final double size;
  final double? width;

  @override
  State<_Thumb> createState() => _ThumbState();
}

class _ThumbState extends State<_Thumb> {
  late Future<Uint8List?> _bytes = _load();

  Future<Uint8List?> _load() =>
      widget.bytes != null ? Future.value(widget.bytes) : Pictures.instance.load(widget.api, widget.sent!);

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
              // Decoded about as big as it's shown, not at the screenshot's full size.
              child: Image.memory(
                bytes,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                cacheHeight: (widget.size * 2 * MediaQuery.devicePixelRatioOf(context)).ceil(),
              ),
            ),
          );
        },
      ),
    ),
  );
}
