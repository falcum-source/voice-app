// A picture (or GIF) shown big, over everything: from a chat, a GIF or picture link in a chat, or a ticket. Right-click
// it (or press and hold on a phone) for a menu to save or copy it, and the link's address when it came from one.
// Several pictures sent together go one to the next there (arrows, arrow keys, or a sideways swipe).
// Left-click it (double-tap it on a phone) to zoom in there, and again to zoom out.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api.dart';
import '../device_heat.dart';
import 'window_active.dart' show windowShown;
import '../picture_clipboard.dart';
import '../pictures.dart';
import 'gif_picker.dart' show favouriteGifFrom, favouriteGifPicture, isLoneGifLink;
import 'media_download.dart';
import 'small_picture.dart';
import 'theme.dart';

/// One picture of several sent together (an album), for [showPictureFull]'s `gallery`: loaded when it's shown.
class PictureFullItem {
  const PictureFullItem(this.load, {this.pictureId, this.small, this.size});
  final Future<Uint8List?> Function() load;

  /// A smaller copy of it that's here already, shown until it's loaded (as big as the picture itself, whose [size] this is).
  final Uint8List? Function()? small;
  final Size? size;

  /// The sent picture's id (a GIF can then be favourited).
  final String? pictureId;
}

/// The picture over everything, as big as fits; pinch or scroll to zoom, or click it with a mouse (double-tap it with
/// a finger) to zoom in there, and again to zoom out. Tap outside it, or ✕, to close; on a touch
/// screen, swiping it away in any direction (while not zoomed in) closes it too. The buttons
/// (and the right-click menu) save it (on a phone, into its photos) and copy it. A GIF sent in a chat ([api] and
/// [pictureId] given) or a GIF's [link] also has a star, to favourite it (phones have no hover star); a [link] also
/// has a button to open it.
///
/// [gallery]: all the pictures sent with it (it's the one at [index]). Arrows at the sides, the arrow keys, or a
/// sideways swipe on a touch screen go to the next or previous one; up or down still closes it.
///
/// [whole] given: [bytes] are only a copy of the picture, shown until this has the picture itself ([size] big). Saving and
/// copying wait for that.
void showPictureFull(
  BuildContext context,
  Uint8List bytes, {
  Api? api,
  String? pictureId,
  String? link,
  Future<Uint8List?> Function()? whole,
  Size? size,
  List<PictureFullItem>? gallery,
  int index = 0,
}) {
  final items = gallery != null && gallery.length > 1 && index >= 0 && index < gallery.length
      ? gallery
      : [PictureFullItem(whole ?? () async => bytes, pictureId: pictureId, size: size)];
  showAppDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: .92),
    builder: (context) => _PictureFull(
      items: items,
      start: items.length > 1 ? index : 0,
      first: bytes,
      copy: whole != null,
      api: api,
      link: items.length > 1 ? null : link,
    ),
  );
}

class _PictureFull extends StatefulWidget {
  const _PictureFull({required this.items, required this.start, required this.first, required this.copy, this.api, this.link});
  final List<PictureFullItem> items;
  final int start;
  final Uint8List first;
  final bool copy; // [first] is only a copy of the one it starts with
  final Api? api;
  final String? link;

  @override
  State<_PictureFull> createState() => _PictureFullState();
}

class _PictureFullState extends State<_PictureFull> {
  late int _index = widget.start;
  late final Map<int, Future<Uint8List?>> _loads = {if (!widget.copy) widget.start: Future.value(widget.first)};
  late final Map<int, Uint8List> _ready = {if (!widget.copy) widget.start: widget.first}; // those loaded, shown at once
  final _focus = FocusNode();

  bool get _many => widget.items.length > 1;

  Timer? _preload;

  Uint8List? _small(int i) => widget.copy && i == widget.start ? widget.first : widget.items[i].small?.call();

  Future<Uint8List?> _load(int i) {
    if (i == widget.start && !widget.copy) return _loads[i]!;
    return _loads[i] ??= Future.sync(widget.items[i].load)
        .catchError((Object _) => null)
        .then((bytes) {
          if (bytes != null && (_index - i).abs() <= 1) {
            _ready[i] = bytes;
          } else {
            // Let the shared cache own older images and allow a failed
            // speculative request to retry when the user opens that image.
            _loads.remove(i);
          }
          return bytes;
        });
  }

  /// Keep navigation responsive when holding an arrow key. Give the
  /// displayed photo priority and skip speculative requests while hidden.
  void _schedulePreload(int step) {
    _preload?.cancel();
    final index = _index;
    bool wanted() => mounted && index == _index && windowShown.value && !DeviceHeat.hot;
    _preload = Timer(const Duration(milliseconds: 150), () async {
      if (!wanted()) return;
      await _load(index);
      for (final next in step == 0 ? [index + 1, index - 1] : [index + step]) {
        if (!wanted()) return;
        if (next >= 0 && next < widget.items.length) await _load(next);
      }
    });
  }

  void _go(int step) {
    if (!_many) return;
    final next = _index + step;
    if (next < 0 || next >= widget.items.length) return;
    setState(() => _index = next);
    _ready.removeWhere((i, _) {
      if (i == widget.start || (_index - i).abs() <= 1) return false;
      _loads.remove(i);
      return true;
    });
    _schedulePreload(step);
  }

  @override
  void initState() {
    super.initState();
    if (_many) _schedulePreload(0);
  }

  @override
  void dispose() {
    _preload?.cancel();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.arrowRight): () => _go(1),
      const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _go(-1),
    },
    child: Focus(
      focusNode: _focus,
      autofocus: true,
      child: FutureBuilder<Uint8List?>(
        key: ValueKey(_index),
        future: _load(_index),
        initialData: _ready[_index],
        builder: (context, snapshot) {
          final item = widget.items[_index], whole = snapshot.data;
          final bytes = whole ?? _small(_index);
          return Stack(
            children: [
              Positioned.fill(
                child: bytes == null
                    ? GestureDetector(
                        onTap: () => Navigator.pop(context),
                        child: Center(
                          child: snapshot.connectionState == ConnectionState.done
                              ? const Icon(Icons.broken_image_outlined, color: mutedText, size: 48)
                              : const SizedBox.square(dimension: 32, child: CircularProgressIndicator(strokeWidth: 2)),
                        ),
                      )
                    : _OnePicture(
                        key: ValueKey(_index),
                        bytes: bytes,
                        whole: whole == null ? () => _load(_index) : null,
                        size: item.size,
                        api: widget.api,
                        pictureId: item.pictureId,
                        link: widget.link,
                        onSide: _many ? _go : null,
                      ),
              ),
              if (_many) ...[
                if (_index > 0)
                  Positioned(
                    left: 12,
                    top: 0,
                    bottom: 0,
                    child: Center(
                      child: IconButton.filledTonal(
                        tooltip: 'Previous',
                        onPressed: () => _go(-1),
                        icon: const Icon(Icons.chevron_left_rounded),
                      ),
                    ),
                  ),
                if (_index < widget.items.length - 1)
                  Positioned(
                    right: 12,
                    top: 0,
                    bottom: 0,
                    child: Center(
                      child: IconButton.filledTonal(
                        tooltip: 'Next',
                        onPressed: () => _go(1),
                        icon: const Icon(Icons.chevron_right_rounded),
                      ),
                    ),
                  ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 16,
                  child: SafeArea(
                    child: Center(
                      child: DecoratedBox(
                        decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(12)),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          child: Text(
                            '${_index + 1} / ${widget.items.length}',
                            style: const TextStyle(color: Colors.white),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
              if (bytes == null)
                Positioned(
                  top: 12,
                  right: 12,
                  child: SafeArea(
                    child: IconButton.filledTonal(
                      tooltip: 'Close',
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    ),
  );
}

/// One picture, big, with its buttons and right-click menu (see [showPictureFull]). [onSide]: a sideways swipe on a
/// touch screen goes to the next (1) or previous (-1) picture instead of closing it.
class _OnePicture extends StatelessWidget {
  const _OnePicture({super.key, required this.bytes, this.whole, this.size, this.api, this.pictureId, this.link, this.onSide});
  final Uint8List bytes;
  final Future<Uint8List?> Function()? whole; // [bytes] are only a copy: the picture itself, once it's here
  final Size? size;
  final Api? api;
  final String? pictureId;
  final String? link;
  final void Function(int step)? onSide;

  @override
  Widget build(BuildContext context) {
    final api = this.api, link = this.link, pictureId = this.pictureId;
    final gif = pictureType(bytes) == 'image/gif';
    final favourite = api != null && gif && (pictureId != null || (link != null && isLoneGifLink(link)));

    Future<Uint8List> picture() async =>
        whole == null ? bytes : await whole!() ?? (throw ApiException(0, 'That picture couldn’t be loaded.'));

    Future<void> save(BuildContext context) async {
      try {
        final all = await picture();
        if (context.mounted) await downloadPicture(context, all);
      } catch (e) {
        if (context.mounted) showError(context, e);
      }
    }

    Future<void> copy(BuildContext context) async {
      try {
        await copyPicture(await picture());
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
        popUpAnimationStyle: popupMotion(context),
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
          await save(context);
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

    return Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            onTap: () => Navigator.pop(context),
            onSecondaryTapUp: (d) => menu(context, d.globalPosition),
            onLongPressStart: (d) => menu(context, d.globalPosition),
            child: _SwipeToClose(
              onSide: onSide,
              builder: (controller) =>
                  _ZoomablePicture(bytes: bytes, size: size, controller: controller, onClose: () => Navigator.pop(context)),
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
                  onPressed: () => save(context),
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
    );
  }
}

/// Lets one finger drag the picture (only while it isn't zoomed in) and closes it when let go far enough or flung,
/// in any direction; otherwise it springs back. Raw pointer events, so the zoom's own gestures and the taps still work;
/// a second finger (a pinch) cancels the drag. Touch only: a mouse drag doesn't close it. With [onSide], a mostly
/// sideways swipe goes to the next (left) or previous (right) picture instead.
class _SwipeToClose extends StatefulWidget {
  const _SwipeToClose({required this.builder, this.onSide});

  final Widget Function(TransformationController controller) builder;
  final void Function(int step)? onSide;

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
    final onSide = widget.onSide;
    if (e is PointerUpEvent && (far || (speed > 900 && _offset.distance > 24))) {
      if (onSide != null && _offset.dx.abs() > _offset.dy.abs() * 1.5) {
        final step = _offset.dx < 0 ? 1 : -1;
        setState(() => _offset = Offset.zero);
        onSide(step);
        return;
      }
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
/// back out. A finger's double tap on it does the same (so it doesn't close and reopen it). A single tap with a
/// finger, or a click beside the picture when not zoomed, closes it ([onClose]).
class _ZoomablePicture extends StatefulWidget {
  const _ZoomablePicture({required this.bytes, this.size, required this.controller, required this.onClose});
  final Uint8List bytes;
  final Size? size; // the picture's own, given when [bytes] may be a smaller copy of it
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
  Offset? _doubleTapAt;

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
    // At most twice the screen's size (sharp when zoomed in a little), not a big photo's full size.
    final most = MediaQuery.sizeOf(context) * 2 * MediaQuery.devicePixelRatioOf(context);
    Widget image = Image(
      key: _image,
      image: sizedPreview(widget.bytes, width: most.width.ceil(), height: most.height.ceil()),
      fit: BoxFit.contain,
      gaplessPlayback: true, // the copy, until the picture itself is ready to be drawn
    );
    // A copy takes the place the picture itself has, so nothing moves when that comes.
    if (widget.size case final size? when !size.isEmpty) {
      final own = Pictures.isCopy(widget.bytes) ? null : pictureSizeOf(widget.bytes);
      final (w, h) = own == null ? (size.width, size.height) : (own.$1.toDouble(), own.$2.toDouble());
      final scale = math.min(1.0, math.min(most.width / w, most.height / h));
      image = ConstrainedBox(
        constraints: BoxConstraints(maxWidth: w * scale, maxHeight: h * scale),
        child: AspectRatio(aspectRatio: w / h, child: image),
      );
    }
    return GestureDetector(
      // Beside the picture: zoom out if zoomed, else close.
      onTap: () => _zoomed ? _zoomOut() : widget.onClose(),
      child: InteractiveViewer(
        key: _viewer,
        transformationController: widget.controller,
        minScale: 1,
        maxScale: 5,
        child: Center(
          child: RawGestureDetector(
            gestures: {
              TapGestureRecognizer: GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
                TapGestureRecognizer.new,
                (r) => r.onTapUp = (d) {
                  if (d.kind != PointerDeviceKind.mouse) {
                    _zoomed ? _zoomOut() : widget.onClose();
                  } else if (_zoomed) {
                    _zoomOut();
                  } else {
                    _zoomIn(d.globalPosition);
                  }
                },
              ),
              // A finger's double tap zooms in there (and out again), like a photo viewer. Touch only, so a mouse
              // click still zooms at once instead of waiting to see if a second click follows.
              DoubleTapGestureRecognizer: GestureRecognizerFactoryWithHandlers<DoubleTapGestureRecognizer>(
                () => DoubleTapGestureRecognizer(
                  supportedDevices: {PointerDeviceKind.touch, PointerDeviceKind.stylus, PointerDeviceKind.invertedStylus},
                ),
                (r) => r
                  ..onDoubleTapDown = ((d) => _doubleTapAt = d.globalPosition)
                  ..onDoubleTap = () {
                    final at = _doubleTapAt;
                    if (_zoomed || at == null) {
                      _zoomOut();
                    } else {
                      _zoomIn(at);
                    }
                  },
              ),
            },
            child: ListenableBuilder(
              listenable: widget.controller,
              builder: (context, child) => MouseRegion(
                cursor: _zoomed ? SystemMouseCursors.zoomOut : SystemMouseCursors.zoomIn,
                child: child,
              ),
              child: image,
            ),
          ),
        ),
      ),
    );
  }
}
