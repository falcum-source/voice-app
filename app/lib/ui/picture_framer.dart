// Framing a new profile picture or banner before it goes up: drag it to move it, pinch, scroll or use the slider to
// zoom. For a profile picture the circle shows what people will see and the square around it is what's kept; for a
// banner ([aspect] 16:9) the whole wide frame is kept. A moving picture (a GIF) is loaded whole first and plays while
// it's framed, so you see the animation you're cutting; "Use this" waits until it has loaded.
import 'dart:async';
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
  final animated = codec.frameCount > 1;
  codec.dispose();
  if (!context.mounted) {
    image.dispose();
    return null;
  }
  // A square frame 280 wide; a wide one as wide as fits on the screen, up to 420.
  final width = aspect == 1 ? 280.0 : min(420.0, MediaQuery.sizeOf(context).width - 140);
  try {
    return await showAppDialog<Rect>(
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
            animation: animated ? bytes : null,
          ),
    );
  } finally {
    image.dispose();
  }
}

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
  bool get _round => _view.width == _view.height && !widget.emoji;
  // Screen pixels per picture pixel: at zoom 1 the picture just covers the frame.
  double get _scale => max(_view.width / _w, _view.height / _h) * zoom;

  // A moving picture's frames, once loaded (made only as big as the frame needs, so a long GIF fits in memory; at most
  // [maxFrames] of them, which is plenty to see it move).
  static const maxFrames = 150;
  final _frames = <(ui.Image, Duration)>[];
  bool _loading = false;
  double _loaded = 0; // 0 to 1
  int _shown = 0;
  Timer? _next;
  bool _gone = false;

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
    ui.Codec? codec;
    try {
      // Sharp enough at twice the zoom it opens at; never bigger than the picture itself.
      final ratio = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1;
      final wanted = (_w * max(_view.width / _w, _view.height / _h) * ratio * 2).ceil(); // its width at zoom 1, x2
      codec = await ui.instantiateImageCodec(
        widget.animation!,
        targetWidth: wanted < widget.image.width ? wanted : null,
      );
      final count = min(codec.frameCount, maxFrames);
      for (var i = 0; i < count; i++) {
        final frame = await codec.getNextFrame();
        if (_gone) {
          frame.image.dispose();
          return;
        }
        // Some GIFs give no delay: shown as browsers do, at 10 frames a second.
        final delay = frame.duration.inMilliseconds < 20 ? const Duration(milliseconds: 100) : frame.duration;
        _frames.add((frame.image, delay));
        setState(() => _loaded = (i + 1) / count);
      }
    } catch (_) {
      // Can't be played here: it's framed from its first picture, which is what was shown.
    } finally {
      codec?.dispose();
    }
    if (_gone) return;
    setState(() => _loading = false);
    if (_frames.length > 1) _play();
  }

  void _play() {
    _next = Timer(_frames[_shown].$2, () {
      if (_gone) return;
      setState(() => _shown = (_shown + 1) % _frames.length);
      _play();
    });
  }

  @override
  void dispose() {
    _gone = true;
    _next?.cancel();
    for (final (image, _) in _frames) {
      image.dispose();
    }
    super.dispose();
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
                      child: RawImage(
                        image: _frames.isEmpty ? widget.image : _frames[_shown].$1,
                        fit: BoxFit.fill,
                        filterQuality: FilterQuality.medium,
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
