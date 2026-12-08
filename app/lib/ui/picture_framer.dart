// Framing a new profile picture or banner before it goes up: drag it to move it, pinch, scroll or use the slider to
// zoom. For a profile picture the circle shows what people will see and the square around it is what's kept; for a
// banner ([aspect] 3) the whole wide frame is kept.
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// Asks how to frame [bytes]. Gives the part to keep (a square, or [aspect] times as wide as it's tall), as fractions
/// of the picture's width and height (for squarePicture or widePicture), or null when cancelled.
///
/// With [emoji], the frame is a square (no circle) on a checked background, so see-through parts show.
Future<Rect?> framePicture(BuildContext context, Uint8List bytes, {double aspect = 1, bool emoji = false}) async {
  // Throws when it isn't a picture the app can read.
  final codec = await ui.instantiateImageCodec(bytes);
  final image = (await codec.getNextFrame()).image;
  codec.dispose();
  if (!context.mounted) {
    image.dispose();
    return null;
  }
  // A square frame 280 wide; a wide one as wide as fits on the screen, up to 420.
  final width = aspect == 1 ? 280.0 : min(420.0, MediaQuery.sizeOf(context).width - 140);
  try {
    return await showDialog<Rect>(
      context: context,
      builder: (context) =>
          _Framer(
            image,
            Size(width, width / aspect),
            title: emoji
                ? 'Frame your emoji'
                : aspect == 1
                ? 'Frame your picture'
                : 'Frame your banner',
            emoji: emoji,
          ),
    );
  } finally {
    image.dispose();
  }
}

class _Framer extends StatefulWidget {
  const _Framer(this.image, this.view, {required this.title, this.emoji = false});
  final ui.Image image;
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
  bool get _round => _view.width == _view.height && !widget.emoji;
  // Screen pixels per picture pixel: at zoom 1 the picture just covers the frame.
  double get _scale => max(_view.width / _w, _view.height / _h) * zoom;

  @override
  void initState() {
    super.initState();
    // Centred to start with.
    offset = Offset((_view.width - _w * _scale) / 2, (_view.height - _h * _scale) / 2);
  }

  // Keeps the picture covering the whole frame.
  Offset _clamp(Offset o) =>
      Offset(o.dx.clamp(_view.width - _w * _scale, 0).toDouble(), o.dy.clamp(_view.height - _h * _scale, 0).toDouble());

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
    title: Text(widget.title),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text('Drag to move it. Pinch, scroll or use the slider to zoom.', style: TextStyle(color: mutedText)),
        const SizedBox(height: 16),
        Listener(
          onPointerSignal: (event) {
            if (event is PointerScrollEvent) {
              setState(() => _zoomTo(zoom * (event.scrollDelta.dy > 0 ? 1 / 1.1 : 1.1), event.localPosition));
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
                      child: RawImage(image: widget.image, fit: BoxFit.fill, filterQuality: FilterQuality.medium),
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
      FilledButton(onPressed: () => Navigator.pop(context, _area), child: const Text('Use this')),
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
