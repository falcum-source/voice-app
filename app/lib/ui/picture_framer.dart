// Framing a new profile picture or banner before it goes up: drag it to move it, pinch, scroll or use the slider to
// zoom. For a profile picture the circle shows what people will see and the square around it is what's kept; for a
// banner ([aspect] 16:9) the whole wide frame is kept. A moving picture (a GIF) plays while
// it's framed, so you see the animation you're cutting; "Use this" waits until it has loaded.
import 'dart:async';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import 'framing_animation.dart';
import 'theme.dart';
import 'window_active.dart';

/// Asks how to frame [bytes]. Gives the part to keep (a square, or [aspect] times as wide as it's tall), as fractions
/// of the picture's width and height (for squarePicture or widePicture), or null when cancelled.
///
/// With [emoji], the frame is a square (no circle) on a checked background, so see-through parts show.
Future<Rect?> framePicture(BuildContext context, Uint8List bytes, {double aspect = 1, bool emoji = false}) async {
  final ratio = MediaQuery.devicePixelRatioOf(context);
  final view = _viewFor(context, aspect);
  // Throws when it isn't a picture the app can read. A big photo is decoded sharp enough for twice the zoom it opens at
  // and at most 8192 pixels long: in full, one from a 50 megapixel camera took 200 MB, and a picture longer than the
  // graphics chip can hold comes out squashed.
  final codec = await ui.instantiateImageCodecWithSize(
    await ui.ImmutableBuffer.fromUint8List(bytes),
    getTargetSize: (w, h) {
      final scale = min(8192 / max(w, h), max(view.width / w, view.height / h) * ratio * 2);
      if (scale >= 1) return ui.TargetImageSize(width: w, height: h);
      return ui.TargetImageSize(width: max(1, (w * scale).round()), height: max(1, (h * scale).round()));
    },
  );
  late final ui.Image image;
  final animated = codec.frameCount > 1;
  try {
    image = (await codec.getNextFrame()).image;
  } finally {
    codec.dispose();
  }
  if (!context.mounted) {
    image.dispose();
    return null;
  }
  try {
    return await showAppDialog<Rect>(
      context: context,
      builder: (context) =>
          _Framer(
            image,
            view,
            title: emoji
                ? 'Frame your emoji'
                : aspect == 1
                ? 'Frame your picture'
                : 'Frame your banner',
            emoji: emoji,
            animation: animated ? bytes : null,
          ),
    );
  } finally {
    image.dispose();
  }
}

/// How big the frame is: as big as the dialog has room for (140 across for its margins and padding; 240 down for those,
/// the slider and the buttons), up to 280 for a square one and 420 for a wide one. A frame wider than the dialog is
/// squeezed: the part kept is then further to the right than the part shown, and zooming aims beside the fingers.
Size _viewFor(BuildContext context, double aspect) {
  final room = _room(context);
  final width = min(aspect == 1 ? 280.0 : 420.0, min(room.width - 140, max(100.0, room.height - 240) * aspect));
  return Size(width, width / aspect);
}

Size _room(BuildContext context) => MediaQuery.paddingOf(context).deflateSize(MediaQuery.sizeOf(context));

class _Framer extends StatefulWidget {
  const _Framer(this.image, this.view, {required this.title, this.emoji = false, this.animation});
  final ui.Image image;
  final Uint8List? animation; // a moving picture's bytes: its frames are loaded and played
  final bool emoji;
  final Size view; // the frame, in pixels on screen
  final String title;

  @override
  State<_Framer> createState() => _FramerState();
}

class _FramerState extends State<_Framer> {
  static const maxZoom = 5.0;
  double zoom = 1; // 1: the picture just covers the frame
  Offset offset = Offset.zero; // where the picture's top left corner is, from the frame's
  double _zoomAtStart = 1;

  double get _w => widget.image.width.toDouble();
  double get _h => widget.image.height.toDouble();
  Size get _view => widget.view;
  // A phone held sideways: only the frame, the slider and the buttons fit.
  bool get _short => _room(context).height < _view.height + 330;
  bool get _round => _view.width == _view.height && !widget.emoji;
  // Screen pixels per picture pixel: at zoom 1 the picture just covers the frame.
  double get _scale => max(_view.width / _w, _view.height / _h) * zoom;

  FramingAnimation? _animation;
  bool _loading = false;
  double _loaded = 0;

  @override
  void initState() {
    super.initState();
    // Centred to start with.
    offset = Offset((_view.width - _w * _scale) / 2, (_view.height - _h * _scale) / 2);
    if (widget.animation != null) {
      _loading = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _load());
    }
  }

  Future<void> _load() async {
    if (!mounted) return;
    // Sharp enough at twice the zoom it opens at, never upscaled.
    final ratio = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1;
    final wanted = (_w * max(_view.width / _w, _view.height / _h) * ratio * 2).ceil();
    final bytes = widget.animation!;
    final width = wanted < widget.image.width ? wanted : null;
    final animation = _animation = FramingAnimation(
      () => ui.instantiateImageCodec(bytes, targetWidth: width),
      windowShown,
    );
    await animation.load((fraction) => setState(() => _loaded = fraction));
    if (mounted) setState(() => _loading = false);
  }

  @override
  void dispose() {
    _animation?.dispose();
    super.dispose();
  }

  Widget _preview(ui.Image? image) => RawImage(
    image: image ?? widget.image,
    fit: BoxFit.fill,
    filterQuality: FilterQuality.medium,
  );

  // Keeps the picture covering the whole frame. (With some sizes the rounding makes it a hair smaller than the frame at
  // zoom 1; clamp refuses limits that way round, so nothing could be dragged or pinched.)
  Offset _clamp(Offset o) => Offset(
    o.dx.clamp(min(0, _view.width - _w * _scale), 0).toDouble(),
    o.dy.clamp(min(0, _view.height - _h * _scale), 0).toDouble(),
  );

  // Zooms to [next], keeping the point [focus] (in the frame) where it is.
  void _zoomTo(double next, Offset focus) {
    final before = _scale;
    zoom = next.clamp(1, maxZoom);
    offset = _clamp(focus - (focus - offset) * (_scale / before));
  }

  Rect get _area {
    final s = _scale;
    return Rect.fromLTWH(-offset.dx / s / _w, -offset.dy / s / _h, _view.width / s / _w, _view.height / s / _h);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    insetPadding: _short ? const EdgeInsets.symmetric(horizontal: 40, vertical: 8) : null,
    title: Text(widget.title),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!_short) ...const [
          Text('Drag to move it. Pinch, scroll or use the slider to zoom.', style: TextStyle(color: mutedText)),
          SizedBox(height: 16),
        ],
        Listener(
          onPointerSignal: (event) {
            if (event is PointerScrollEvent) {
              // 10% a wheel notch (about 60 pixels). By how far it scrolled, since the Windows app glides a notch
              // through in many small steps.
              final notches = (-event.scrollDelta.dy / 60).clamp(-3.0, 3.0);
              setState(() => _zoomTo(zoom * pow(1.1, notches).toDouble(), event.localPosition));
            }
          },
          child: GestureDetector(
            onScaleStart: (_) => _zoomAtStart = zoom,
            onScaleUpdate: (d) => setState(() {
              offset = _clamp(offset + d.focalPointDelta);
              if (d.pointerCount > 1) _zoomTo(_zoomAtStart * d.scale, d.localFocalPoint);
            }),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: SizedBox.fromSize(
                size: _view,
                child: Stack(
                  children: [
                    if (widget.emoji)
                      const Positioned.fill(child: CustomPaint(painter: _Checks())),
                    Positioned(
                      left: offset.dx,
                      top: offset.dy,
                      width: _w * _scale,
                      height: _h * _scale,
                      child: _animation == null
                          ? _preview(null)
                          : ValueListenableBuilder<ui.Image?>(
                              valueListenable: _animation!,
                              builder: (_, image, _) => _preview(image),
                            ),
                    ),
                    // A moving picture loading: how far along, over its first picture.
                    if (_loading)
                      Positioned.fill(
                        child: IgnorePointer(
                          child: ColoredBox(
                            color: const Color(0x66000000),
                            child: Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  SizedBox(
                                    width: min(160.0, _view.width - 40),
                                    child: LinearProgressIndicator(value: _loaded == 0 ? null : _loaded),
                                  ),
                                  const SizedBox(height: 8),
                                  const Text('Loading the animation…', style: TextStyle(color: Colors.white)),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    // Darkens what's outside the circle people will see.
                    if (_round)
                      const Positioned.fill(
                        child: IgnorePointer(child: CustomPaint(painter: _CircleMask())),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        SizedBox(
          width: _view.width,
          child: Row(
            children: [
              const Icon(Icons.zoom_out, size: 18, color: mutedText),
              Expanded(
                child: Slider(
                  value: zoom,
                  min: 1,
                  max: maxZoom,
                  onChanged: (v) => setState(() => _zoomTo(v, _view.center(Offset.zero))),
                ),
              ),
              const Icon(Icons.zoom_in, size: 18, color: mutedText),
            ],
          ),
        ),
      ],
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(onPressed: _loading ? null : () => Navigator.pop(context, _area), child: const Text('Use this')),
    ],
  );
}

class _CircleMask extends CustomPainter {
  const _CircleMask();

  @override
  void paint(Canvas canvas, Size size) {
    final circle = Path()..addOval(Offset.zero & size);
    final outside = Path.combine(PathOperation.difference, Path()..addRect(Offset.zero & size), circle);
    canvas.drawPath(outside, Paint()..color = const Color(0x99000000));
    canvas.drawPath(
      circle,
      Paint()
        ..color = const Color(0x66FFFFFF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
  }

  @override
  bool shouldRepaint(_CircleMask oldDelegate) => false;
}

/// Grey checks behind an emoji being framed, so its see-through parts show.
class _Checks extends CustomPainter {
  const _Checks();

  @override
  void paint(Canvas canvas, Size size) {
    const cell = 14.0;
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF3A3D44));
    final dark = Paint()..color = const Color(0xFF2C2E34);
    for (var y = 0; y * cell < size.height; y++) {
      for (var x = y.isEven ? 0 : 1; x * cell < size.width; x += 2) {
        canvas.drawRect(Rect.fromLTWH(x * cell, y * cell, cell, cell), dark);
      }
    }
  }

  @override
  bool shouldRepaint(_Checks old) => false;
}
