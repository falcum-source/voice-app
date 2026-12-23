// The glows behind the app in frosted glass, kept as one picture on Android phones.
import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// The background's [base] colour and the soft [glows] over it (where, colour, how far each reaches). An Android phone
/// draws the whole screen again for every frame, whatever changed in it, and working out three gradients for every
/// pixel took most of the time the glass look costs. So they're drawn once, at the screen's own size, and that picture
/// is what every frame shows: the same pixels, with the fine pattern that hides the steps between their shades.
class GlowPicture extends StatefulWidget {
  const GlowPicture({super.key, required this.base, required this.glows, required this.main});
  final Color base;
  final List<(Alignment, Color, double)> glows;

  /// The app's own background, which has the picture made and lets go of it. Another one (under a page as it slides
  /// in) shows the same picture while there is one.
  final bool main;

  @override
  State<GlowPicture> createState() => _GlowPictureState();
}

class _GlowPictureState extends State<GlowPicture> {
  AppLifecycleListener? _life;

  @override
  void initState() {
    super.initState();
    if (!widget.main) return;
    _kept.users++;
    _life = AppLifecycleListener(onShow: _kept.back);
  }

  @override
  void dispose() {
    _life?.dispose();
    if (widget.main && --_kept.users == 0) _kept.letGo();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _GlowPainter(widget.base, widget.glows, MediaQuery.devicePixelRatioOf(context), widget.main),
    size: Size.infinite,
  );
}

class _GlowPainter extends CustomPainter {
  _GlowPainter(this.base, this.glows, this.ratio, this.main) : super(repaint: _kept);
  final Color base;
  final List<(Alignment, Color, double)> glows;
  final double ratio;
  final bool main;

  @override
  void paint(Canvas canvas, Size size) {
    final width = size.width * ratio, height = size.height * ratio;
    final w = width.round(), h = height.round();
    // Only where a pixel of the picture is a pixel of the screen: stretched, its fine pattern would show.
    final fits = w > 0 && h > 0 && (width - w).abs() <= .05 && (height - h).abs() <= .05;
    final look = fits ? (w, h, base, glows[0], glows[1], glows[2]) : null;
    if (main) _kept.want(look, () => _picture(size, w, h));
    final picture = _kept.of(look);
    if (picture == null) return _draw(canvas, size);
    canvas.drawImageRect(
      picture,
      Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
      Offset.zero & size,
      Paint()
        ..filterQuality = FilterQuality.none
        // Nothing lies under the app's own background, so there's nothing to blend with. The other one fades.
        ..blendMode = main ? BlendMode.src : BlendMode.srcOver,
    );
  }

  void _draw(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(rect, Paint()..color = base);
    for (final (at, color, radius) in glows) {
      final gradient = RadialGradient(center: at, radius: radius, colors: [color, color.withValues(alpha: 0)]);
      canvas.drawRect(rect, Paint()..shader = gradient.createShader(rect));
    }
  }

  Future<ui.Image> _picture(Size size, int width, int height) {
    final recorder = ui.PictureRecorder();
    _draw(Canvas(recorder)..scale(width / size.width, height / size.height), size);
    final drawn = recorder.endRecording();
    return drawn.toImage(width, height).whenComplete(drawn.dispose);
  }

  @override
  bool shouldRepaint(_GlowPainter old) =>
      old.ratio != ratio || old.main != main || old.base != base || !listEquals(old.glows, glows);
}

/// The one picture: 4 bytes a pixel, 10 MB on a 1080 x 2340 screen. There's only ever the one for the size and colours
/// in use, none in the solid look, and it goes when the app is left (see [trimGlowPicture]).
class _KeptGlows extends ChangeNotifier {
  int users = 0;
  Object? _look;
  ui.Image? _picture;
  Timer? _steady;

  /// The picture of [look], once there is one. Until then (or if it can't be made) the glows are drawn one by one.
  ui.Image? of(Object? look) => look != null && look == _look ? _picture : null;

  void want(Object? look, Future<ui.Image> Function() make) {
    if (look == _look) return;
    letGo();
    // Out of sight it's not needed: [back] has it asked for again.
    if (look == null || !SchedulerBinding.instance.framesEnabled) return;
    _look = look;
    // Not in the middle of the app opening or coming back (that would hold up its first frames), the screen turning, a
    // split screen being resized or a colour being picked: once it stands still.
    _steady = Timer(const Duration(milliseconds: 200), () => _make(look, make));
  }

  Future<void> _make(Object look, Future<ui.Image> Function() make) async {
    if (_picture != null) return;
    if (!SchedulerBinding.instance.framesEnabled) return letGo(); // left meanwhile: [back] has it asked for again
    try {
      final picture = await make();
      if (look != _look || _picture != null) return picture.dispose();
      _picture = picture;
      notifyListeners();
    } catch (e) {
      debugPrint('Glow picture: $e');
      if (look == _look && _picture == null) _look = null; // tried again when the app next comes back
    }
  }

  void letGo() {
    _steady?.cancel();
    _steady = null;
    _look = null;
    _picture?.dispose();
    _picture = null;
  }

  /// The app can be seen again: the background is drawn once more, which asks for the picture if it was let go of.
  void back() {
    if (_look == null) notifyListeners();
  }
}

final _kept = _KeptGlows();

/// Lets go of the kept picture while the app is out of sight (it's made again when the app comes back). In sight it
/// stays: it's on the screen.
void trimGlowPicture() {
  if (_kept._picture == null || SchedulerBinding.instance.framesEnabled) return;
  _kept
    ..letGo()
    ..back();
  // The screen as it was last drawn still holds the picture, and nothing is drawn while the app is out of sight: one
  // frame without it frees its memory.
  SchedulerBinding.instance.scheduleForcedFrame();
}

@visibleForTesting
ui.Image? get keptGlowPicture => _kept._picture;
