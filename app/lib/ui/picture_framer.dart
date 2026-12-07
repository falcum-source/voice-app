// Framing a new profile picture before it goes up: drag it to move it, pinch, scroll or use the slider to zoom. The
// circle shows what people will see; the square around it is what's kept.
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// Asks how to frame [bytes]. Gives the square to keep, as fractions of the picture's width and height (for
/// squarePicture), or null when cancelled.
Future<Rect?> framePicture(BuildContext context, Uint8List bytes) async {
  // Throws when it isn't a picture the app can read.
  final codec = await ui.instantiateImageCodec(bytes);
  final image = (await codec.getNextFrame()).image;
  codec.dispose();
  if (!context.mounted) return null;
  try {
    return await showDialog<Rect>(context: context, builder: (context) => _Framer(image));
  } finally {
    image.dispose();
  }
}

class _Framer extends StatefulWidget {
  const _Framer(this.image);
  final ui.Image image;

  @override
  State<_Framer> createState() => _FramerState();
}

class _FramerState extends State<_Framer> {
  static const view = 280.0; // the frame, in pixels on screen
  static const maxZoom = 5.0;
  double zoom = 1; // 1: the picture just covers the frame
  Offset offset = Offset.zero; // where the picture's top left corner is, from the frame's
  double _zoomAtStart = 1;

  double get _w => widget.image.width.toDouble();
  double get _h => widget.image.height.toDouble();
  double get _scale => view / min(_w, _h) * zoom; // screen pixels per picture pixel

  @override
  void initState() {
    super.initState();
    // Centred to start with.
    offset = Offset((view - _w * _scale) / 2, (view - _h * _scale) / 2);
  }

  // Keeps the picture covering the whole frame.
  Offset _clamp(Offset o) =>
      Offset(o.dx.clamp(view - _w * _scale, 0).toDouble(), o.dy.clamp(view - _h * _scale, 0).toDouble());

  // Zooms to [next], keeping the point [focus] (in the frame) where it is.
  void _zoomTo(double next, Offset focus) {
    final before = _scale;
    zoom = next.clamp(1, maxZoom);
    offset = _clamp(focus - (focus - offset) * (_scale / before));
  }

  Rect get _area {
    final s = _scale;
    return Rect.fromLTWH(-offset.dx / s / _w, -offset.dy / s / _h, view / s / _w, view / s / _h);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Frame your picture'),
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
              child: SizedBox.square(
                dimension: view,
                child: Stack(
                  children: [
                    Positioned(
                      left: offset.dx,
                      top: offset.dy,
                      width: _w * _scale,
                      height: _h * _scale,
                      child: RawImage(image: widget.image, fit: BoxFit.fill, filterQuality: FilterQuality.medium),
                    ),
                    // Darkens what's outside the circle people will see.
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
          width: view,
          child: Row(
            children: [
              const Icon(Icons.zoom_out, size: 18, color: mutedText),
              Expanded(
                child: Slider(
                  value: zoom,
                  min: 1,
                  max: maxZoom,
                  onChanged: (v) => setState(() => _zoomTo(v, const Offset(view / 2, view / 2))),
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
