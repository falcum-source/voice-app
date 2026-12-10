// A picture (or GIF) shown big, over everything: from a chat, a GIF or picture link in a chat, or a ticket. Right-click
// it (or press and hold on a phone) for a menu to save or copy it, and the link's address when it came from one.
// Left-click it to zoom in there, and again to zoom out.
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api.dart';
import '../picture_clipboard.dart';
import '../pictures.dart';
import 'gif_picker.dart' show favouriteGifFrom, favouriteGifPicture, isLoneGifLink;
import 'media_download.dart';
import 'theme.dart';

/// The picture over everything, as big as fits; pinch or scroll to zoom, or (with a mouse) click the picture to zoom
/// in there and click again to zoom back out. Tap outside it, or ✕, to close. The buttons
/// (and the right-click menu) save it (on a phone, into its photos) and copy it. A GIF sent in a chat ([api] and
/// [pictureId] given) or a GIF's [link] also has a star, to favourite it (phones have no hover star); a [link] also
/// has a button to open it.
void showPictureFull(BuildContext context, Uint8List bytes, {Api? api, String? pictureId, String? link}) {
  final gif = pictureType(bytes) == 'image/gif';
  final favourite = api != null && gif && (pictureId != null || (link != null && isLoneGifLink(link)));

  Future<void> copy(BuildContext context) async {
    try {
      await copyPicture(bytes);
      if (context.mounted) showMessage(context, 'Copied');
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }

  void addFavourite(BuildContext context) => pictureId != null
      ? favouriteGifPicture(context, api!, bytes, pictureId: pictureId)
      : favouriteGifFrom(context, api!, link!);

  void openLink() => launchUrl(Uri.parse(link!), mode: LaunchMode.externalApplication);

  Future<void> menu(BuildContext context, Offset at) async {
    final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
    PopupMenuItem<String> item(String value, IconData icon, String label) => PopupMenuItem<String>(
      value: value,
      child: Row(children: [Icon(icon, size: 20), const SizedBox(width: 12), Text(label)]),
    );
    final picked = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(at & const Size(1, 1), Offset.zero & overlay.size),
      items: [
        item('save', Icons.download_rounded, '$saveMediaLabel ${gif ? 'GIF' : 'image'}'),
        item('copy', Icons.copy_rounded, 'Copy image'),
        if (link != null) item('copyLink', Icons.link_rounded, 'Copy link'),
        if (link != null) item('open', Icons.open_in_new_rounded, 'Open link'),
        if (favourite) item('favourite', Icons.star_border_rounded, 'Add to favourite GIFs'),
      ],
    );
    if (!context.mounted) return;
    switch (picked) {
      case 'save':
        await downloadPicture(context, bytes);
      case 'copy':
        await copy(context);
      case 'copyLink':
        await Clipboard.setData(ClipboardData(text: link!));
        if (context.mounted) showMessage(context, 'Copied');
      case 'open':
        openLink();
      case 'favourite':
        addFavourite(context);
    }
  }

  showAppDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: .92),
    builder: (context) => Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            onTap: () => Navigator.pop(context),
            onSecondaryTapUp: (d) => menu(context, d.globalPosition),
            onLongPressStart: (d) => menu(context, d.globalPosition),
            child: _ZoomablePicture(bytes: bytes, onClose: () => Navigator.pop(context)),
          ),
        ),
        Positioned(
          top: 12,
          right: 12,
          child: SafeArea(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 8,
              children: [
                if (favourite)
                  IconButton.filledTonal(
                    tooltip: 'Add to favourite GIFs',
                    onPressed: () => addFavourite(context),
                    icon: const Icon(Icons.star_border_rounded),
                  ),
                if (link != null)
                  IconButton.filledTonal(
                    tooltip: 'Open link',
                    onPressed: openLink,
                    icon: const Icon(Icons.open_in_new_rounded),
                  ),
                IconButton.filledTonal(
                  tooltip: saveMediaLabel,
                  onPressed: () => downloadPicture(context, bytes),
                  icon: const Icon(Icons.download_rounded),
                ),
                IconButton.filledTonal(
                  tooltip: 'Copy image',
                  onPressed: () => copy(context),
                  icon: const Icon(Icons.copy_rounded),
                ),
                IconButton.filledTonal(
                  tooltip: 'Close',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}

/// The picture, zoomable. A mouse click on it zooms in to 2.5x at that spot; a click while zoomed (anywhere) zooms
/// back out. A tap with a finger, or a click beside the picture when not zoomed, closes it ([onClose]).
class _ZoomablePicture extends StatefulWidget {
  const _ZoomablePicture({required this.bytes, required this.onClose});
  final Uint8List bytes;
  final VoidCallback onClose;

  @override
  State<_ZoomablePicture> createState() => _ZoomablePictureState();
}

class _ZoomablePictureState extends State<_ZoomablePicture> with SingleTickerProviderStateMixin {
  static const _clickZoom = 2.5;
  final _controller = TransformationController();
  final _viewer = GlobalKey();
  late final _animation = AnimationController(vsync: this, duration: const Duration(milliseconds: 220))
    ..addListener(() => _controller.value = _tween.evaluate(CurvedAnimation(parent: _animation, curve: Curves.easeOutCubic)));
  Matrix4Tween _tween = Matrix4Tween();

  bool get _zoomed => _controller.value.getMaxScaleOnAxis() > 1.01;

  void _animateTo(Matrix4 to) {
    _tween = Matrix4Tween(begin: _controller.value.clone(), end: to);
    _animation.forward(from: 0);
  }

  void _zoomOut() => _animateTo(Matrix4.identity());

  void _zoomIn(Offset global) {
    final box = _viewer.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    final at = box.globalToLocal(global);
    // Scale around the clicked spot, so it stays under the mouse.
    _animateTo(Matrix4.diagonal3Values(_clickZoom, _clickZoom, 1)
      ..setTranslationRaw(at.dx * (1 - _clickZoom), at.dy * (1 - _clickZoom), 0));
  }

  @override
  void dispose() {
    _animation.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final ratio = MediaQuery.devicePixelRatioOf(context);
    return GestureDetector(
      // Beside the picture: zoom out if zoomed, else close.
      onTap: () => _zoomed ? _zoomOut() : widget.onClose(),
      child: InteractiveViewer(
        key: _viewer,
        transformationController: _controller,
        maxScale: 5,
        child: Center(
          child: GestureDetector(
            onTapUp: (d) {
              if (d.kind != PointerDeviceKind.mouse) {
                _zoomed ? _zoomOut() : widget.onClose();
              } else if (_zoomed) {
                _zoomOut();
              } else {
                _zoomIn(d.globalPosition);
              }
            },
            child: ListenableBuilder(
              listenable: _controller,
              builder: (context, child) => MouseRegion(
                cursor: _zoomed ? SystemMouseCursors.zoomOut : SystemMouseCursors.zoomIn,
                child: child,
              ),
              child: Image(
                // At most twice the screen's size (sharp when zoomed in a little), not a big photo's full size.
                image: ResizeImage(
                  MemoryImage(widget.bytes),
                  width: (size.width * 2 * ratio).ceil(),
                  height: (size.height * 2 * ratio).ceil(),
                  policy: ResizeImagePolicy.fit,
                ),
                fit: BoxFit.contain,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
