// The Windows app draws its whole window again for anything that moves in it (a GIF, a speaking ring, a stream, the
// caret), and lists that stand still meanwhile, such as the members, were drawn again row by row each time. A
// StillPanel in which nothing has changed for a few frames is drawn into one picture on the graphics card, and shown
// from that until something in it does change.
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// For a part of the window made of many small things that mostly stand still. Nothing in it may blur what is behind
/// the panel (BackdropFilter) or be blended with it in another way than on top of it (BlendMode.plus): in the picture
/// there is nothing behind it. Only on Windows: Skia, which it draws with, can keep such a picture; the others can't.
class StillPanel extends SingleChildRenderObjectWidget {
  const StillPanel._(Widget child) : super(child: child);

  static Widget around(Widget child) =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows ? StillPanel._(child) : child;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderStillPanel();
}

class _RenderStillPanel extends RenderProxyBox {
  @override
  bool get isRepaintBoundary => true;

  @override
  OffsetLayer updateCompositedLayer({required covariant StillLayer? oldLayer}) => (oldLayer ?? StillLayer())
    ..size = size
    ..window = (owner!.rootNode! as RenderView).flutterView;
}

@visibleForTesting
class StillLayer extends OffsetLayer {
  /// Frames without a change before it's kept. So something that changes in nearly every frame (a sliding role name)
  /// is drawn as it was, not into a new picture each time.
  static const wait = 3;

  /// How big the panel is.
  Size size = Size.zero;

  /// What it's shown in.
  late ui.FlutterView window;

  bool _kept = false, _keep = false, _added = false;
  int _still = 0;
  (double, double, double, double)? _at;
  double _nudge = 0;
  ui.EngineLayer? _whole, _inner;

  /// Whether it's shown from its picture.
  bool get kept => _kept;

  /// The scale it's drawn at, and where it starts on the screen. Null when it can't be kept: turned, or hidden.
  (double, double, double, double)? _place() {
    if (size.isEmpty) return null;
    var sx = 1.0, sy = 1.0, x = 0.0, y = 0.0, straight = true;
    final m = Matrix4.identity();
    void to(Layer layer) {
      final parent = layer.parent;
      if (parent == null) return;
      to(parent);
      parent.applyTransform(layer, m..setIdentity());
      final s = m.storage;
      if (s[1] != 0 || s[4] != 0 || s[3] != 0 || s[7] != 0 || s[15] != 1 || s[0] <= 0 || s[5] <= 0) straight = false;
      x = _moved(x, s[12], sx);
      y = _moved(y, s[13], sy);
      sx = _short(sx * s[0]);
      sy = _short(sy * s[5]);
    }
    to(this);
    return straight ? (sx, sy, _moved(x, offset.dx, sx), _moved(y, offset.dy, sy)) : null;
  }

  // Places are summed up in 32 bits, as it's done where they are drawn: the little these are off by decides which way
  // one goes that comes out at half a pixel.
  static final _bits = Float32List(1);
  static double _short(double value) => (_bits..[0] = value)[0];
  static double _moved(double from, double by, double scale) => _short(from + _short(_short(by) * scale));

  /// How far into its picture the panel starts: the picture starts at an even pixel ([addToScene]).
  Offset get _part {
    final (sx, sy, left, top) = _at!;
    return Offset(left % 2 / sx, (top % 2 + _nudge) / sy);
  }

  /// Whether everything in it lands on the same pixels in the picture as on the screen.
  ///
  /// Each part of the window (what has its own RepaintBoundary) is put on the nearest whole pixel, and one exactly
  /// halfway goes away from the top of what it's drawn on. That's the window's top on the screen, but the panel's in its
  /// picture: a list item that starts between the two, scrolled partly out of the panel, goes up there instead of down.
  bool _fits() {
    final (sx, sy, left, top) = _at!;
    bool same(double at, double inside, double start, double scale) =>
        at.roundToDouble() == start - start % 2 + inside.roundToDouble() &&
        // (at 110%, say, the sums are never exact, so about halfway can go either way)
        (scale * 4 % 1 == 0 || (at - at.floorToDouble() - .5).abs() > .001);
    bool look(Layer? part, double x, double y, double insideX, double insideY) {
      for (; part != null; part = part.nextSibling) {
        if (part is ContainerLayer) {
          final by = part is OffsetLayer ? part.offset : Offset.zero;
          if (!look(part.firstChild, _moved(x, by.dx, sx), _moved(y, by.dy, sy), _moved(insideX, by.dx, sx),
              _moved(insideY, by.dy, sy))) {
            return false;
          }
        } else if (part is PictureLayer &&
            y + part.canvasBounds.bottom * sy > top && // (else it's scrolled away)
            !(same(x, insideX, left, sx) && same(y, insideY, top, sy))) {
          return false;
        }
      }
      return true;
    }
    return look(firstChild, left, top, _moved(0, _part.dx, sx), _moved(0, _part.dy, sy));
  }

  // For every layer in every frame, before the window is put together.
  @override
  void updateSubtreeNeedsAddToScene() {
    super.updateSubtreeNeedsAddToScene();
    // Moved without being painted again (the window was made wider), or zoomed.
    final at = _place(), moved = at != _at;
    _at = at;
    _still = _added || moved ? 0 : _still + 1;
    _added = false;
    if (_kept) {
      if (moved) markNeedsAddToScene(); // its picture isn't right there
    } else if (_still >= wait && at != null) {
      _nudge = 0;
      if (!_fits()) _nudge = 1 / 8192; // (then those go down there too)
      if (_nudge == 0 || _fits()) {
        _keep = true;
        markNeedsAddToScene();
      } else {
        _still = 0;
      }
    }
  }

  @override
  void addToScene(ui.SceneBuilder builder) {
    // Not asked for above: something in it changed.
    _kept = _keep;
    _keep = false;
    _added = true;
    _drop();
    if (!_kept) return super.addToScene(builder);
    // The picture starts at a whole pixel and what's in it is moved by the rest, so everything lands on the pixels it
    // is on without the picture ([_fits]).
    // Round edges are smoothed per two by two pixels, counted from the left and the bottom of what is drawn on. So it
    // starts at an even pixel, and ends at one as even or odd as the window does.
    final (sx, sy, _, top) = _at!;
    final part = _part;
    engineLayer = builder.pushOffset(offset.dx - part.dx, offset.dy - part.dy);
    // Fully opaque, so it changes nothing by itself, but Skia keeps what is in such a layer as one picture from the
    // first frame it's the same (and draws it as it is where it can't).
    _whole = builder.pushOpacity(255);
    var high = (top % 2 + sy * size.height + 1).ceil();
    if ((high - window.physicalSize.height.round()).isOdd) high++;
    final corners = _corners(part.dx + size.width + 1 / sx, (high - .5) / sy);
    builder.addPicture(Offset.zero, corners);
    corners.dispose();
    _inner = builder.pushOffset(part.dx, part.dy);
    addChildrenToScene(builder);
    builder
      ..pop()
      ..pop()
      ..pop();
  }

  /// Nothing to see, in two corners: the picture is as big as what is drawn in it, and without these the last pixels of
  /// a row that goes up to the edge could fall off when it's put on a whole one. (A plain transparent colour isn't
  /// drawn at all.)
  static ui.Picture _corners(double width, double height) {
    final recorder = ui.PictureRecorder();
    final none = Paint()
      ..shader = ui.Gradient.linear(Offset.zero, Offset(width, height), const [Color(0x00000000), Color(0x00000000)]);
    Canvas(recorder)
      ..drawRect(const Rect.fromLTWH(0, 0, 1, 1), none)
      ..drawRect(Rect.fromLTWH(width - 1, height - 1, 1, 1), none);
    return recorder.endRecording();
  }

  void _drop() {
    _whole?.dispose();
    _inner?.dispose();
    _whole = _inner = null;
  }

  @override
  void dispose() {
    _drop();
    super.dispose();
  }
}
