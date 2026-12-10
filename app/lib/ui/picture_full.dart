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

/// The picture over everything, as big as fits; pinch or scroll to zoom, or (with a mouse) click it to zoom in there
/// and click again to zoom out. Tap outside it, or ✕, to close; on a touch
/// screen, swiping it away in any direction (while not zoomed in) closes it too. The buttons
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
            child: _SwipeToClose(
              builder: (controller) =>
                  _ZoomablePicture(bytes: bytes, controller: controller, onClose: () => Navigator.pop(context)),
            ),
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

/// Lets one finger drag the picture (only while it isn't zoomed in) and closes it when let go far enough or flung,
/// in any direction; otherwise it springs back. Raw pointer events, so the zoom's own gestures and the taps still work;
/// a second finger (a pinch) cancels the drag. Touch only: a mouse drag doesn't close it.
class _SwipeToClose extends StatefulWidget {
  const _SwipeToClose({required this.builder});

  final Widget Function(TransformationController controller) builder;

  @override
  State<_SwipeToClose> createState() => _SwipeToCloseState();
}

class _SwipeToCloseState extends State<_SwipeToClose> with SingleTickerProviderStateMixin {
  final _zoom = TransformationController();
  late final AnimationController _back = AnimationController(vsync: this, duration: const Duration(milliseconds: 200))
    ..addListener(
      () => setState(() => _offset = Offset.lerp(_from, Offset.zero, Curves.easeOut.transform(_back.value))!),
    );
  final _pointers = <int>{};
  VelocityTracker? _tracker;
  Offset _offset = Offset.zero, _from = Offset.zero;
  bool _closing = false;

  bool get _zoomedIn => _zoom.value.getMaxScaleOnAxis() > 1.01;

  @override
  void dispose() {
    _zoom.dispose();
    _back.dispose();
    super.dispose();
  }

  void _springBack() {
    _tracker = null;
    if (_offset == Offset.zero) return;
    _from = _offset;
    _back.forward(from: 0);
  }

  void _down(PointerDownEvent e) {
    if (e.kind != PointerDeviceKind.touch || _closing) return;
    _pointers.add(e.pointer);
    if (_pointers.length == 1 && !_zoomedIn) {
      _back.stop();
      _tracker = VelocityTracker.withKind(e.kind)..addPosition(e.timeStamp, e.position);
    } else {
      _springBack();
    }
  }

  void _move(PointerMoveEvent e) {
    final tracker = _tracker;
    if (tracker == null || !_pointers.contains(e.pointer)) return;
    if (_zoomedIn) {
      _springBack();
      return;
    }
    tracker.addPosition(e.timeStamp, e.position);
    setState(() => _offset += e.delta);
  }

  void _up(PointerEvent e) {
    if (!_pointers.remove(e.pointer)) return;
    final tracker = _tracker;
    if (tracker == null) return;
    _tracker = null;
    final speed = tracker.getVelocity().pixelsPerSecond.distance;
    final size = MediaQuery.sizeOf(context);
    final far = _offset.distance > size.shortestSide * .2;
    if (e is PointerUpEvent && (far || (speed > 900 && _offset.distance > 24))) {
      _closing = true;
      Navigator.pop(context);
    } else {
      _springBack();
    }
  }

  @override
  Widget build(BuildContext context) {
    final fade = (1 - _offset.distance / (MediaQuery.sizeOf(context).shortestSide * .8)).clamp(.3, 1.0);
    return Listener(
      onPointerDown: _down,
      onPointerMove: _move,
      onPointerUp: _up,
      onPointerCancel: _up,
      child: Opacity(
        opacity: fade,
        child: Transform.translate(offset: _offset, child: widget.builder(_zoom)),
      ),
    );
  }
}

/// The picture, zoomable. A mouse click on it zooms in to 2.5x at that spot; a click while zoomed (anywhere) zooms
/// back out. A tap with a finger, or a click beside the picture when not zoomed, closes it ([onClose]).
class _ZoomablePicture extends StatefulWidget {
  const _ZoomablePicture({required this.bytes, required this.controller, required this.onClose});
  final Uint8List bytes;
  final TransformationController controller;
  final VoidCallback onClose;

  @override
  State<_ZoomablePicture> createState() => _ZoomablePictureState();
}

class _ZoomablePictureState extends State<_ZoomablePicture> with SingleTickerProviderStateMixin {
  static const _clickZoom = 2.5;
  final _viewer = GlobalKey();
  late final AnimationController _animation = AnimationController(vsync: this, duration: const Duration(milliseconds: 220))
    ..addListener(() => widget.controller.value = _tween.evaluate(_curve));
  late final CurvedAnimation _curve = CurvedAnimation(parent: _animation, curve: Curves.easeOutCubic);
  Matrix4Tween _tween = Matrix4Tween();

  final _image = GlobalKey();

  bool get _zoomed => widget.controller.value.getMaxScaleOnAxis() > 1.01;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_keepInView);
  }

  // Whatever moved it (scroll, pinch, drag, a click): the picture never leaves the screen. Along a side where it's
  // smaller than the screen it stays centred; where it's bigger, its edges can't come inside the screen's edges.
  void _keepInView() {
    final fixed = _inView(widget.controller.value);
    if (fixed != null) widget.controller.value = fixed;
  }

  /// [m] moved so the picture stays on screen, or null if it already does (or isn't laid out yet).
  Matrix4? _inView(Matrix4 m) {
    final viewer = _viewer.currentContext?.findRenderObject() as RenderBox?;
    final image = _image.currentContext?.findRenderObject() as RenderBox?;
    if (viewer == null || image == null || !viewer.hasSize || !image.hasSize) return null;
    final view = viewer.size, size = image.size;
    if (size.isEmpty) return null;
    final scale = m.getMaxScaleOnAxis();
    final t = m.getTranslation();
    double fit(double translation, double screen, double picture) {
      final start = (screen - picture) / 2 * scale, length = picture * scale; // the picture's edge and size, zoomed
      if (length <= screen) return (screen - length) / 2 - start;
      return translation.clamp(screen - length - start, -start).toDouble();
    }

    final x = fit(t.x, view.width, size.width), y = fit(t.y, view.height, size.height);
    if ((x - t.x).abs() < .01 && (y - t.y).abs() < .01) return null;
    return m.clone()..setTranslationRaw(x, y, t.z);
  }

  void _animateTo(Matrix4 to) {
    _tween = Matrix4Tween(begin: widget.controller.value.clone(), end: _inView(to) ?? to);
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
    widget.controller.removeListener(_keepInView);
    _curve.dispose();
    _animation.dispose();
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
        transformationController: widget.controller,
        minScale: 1,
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
              listenable: widget.controller,
              builder: (context, child) => MouseRegion(
                cursor: _zoomed ? SystemMouseCursors.zoomOut : SystemMouseCursors.zoomIn,
                child: child,
              ),
              child: Image(
                key: _image,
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
