// Around a watched stream shown small on its own: the mini player and picture in picture. The Windows app is told how
// wide it's shown, and then makes pictures of half the size of a stream at least three times as wide (a quarter of the
// work for the graphics card and of the memory), which looks the same that small (.github/lighter-video-drawing.ps1).
// Never around a video that can be zoomed or that fills its box by cutting parts off, and only where it's drawn with
// FilterQuality.medium, as LiveKit's view is: with low, Flutter doesn't draw from smaller copies and it would look different.
import 'dart:async';

import 'package:flutter/widgets.dart';

import '../desktop.dart';

class SmallVideo extends StatefulWidget {
  const SmallVideo({super.key, required this.child});
  final Widget child;

  @override
  State<SmallVideo> createState() => _SmallVideoState();
}

class _SmallVideoState extends State<SmallVideo> {
  // Picture in picture takes over from the mini player, whichever of the two comes or goes first.
  static _SmallVideoState? _shown;
  double _width = 0, _ratio = 0;

  void _tell(double width, double ratio) {
    if (_shown == this && width == _width && ratio == _ratio) return;
    _shown = this;
    _width = width;
    _ratio = ratio;
    unawaited(Desktop.smallVideo(width, ratio));
  }

  @override
  void dispose() {
    if (_shown == this) {
      _shown = null;
      unawaited(Desktop.smallVideo(0, 1));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!Desktop.available) return widget.child;
    final ratio = MediaQuery.devicePixelRatioOf(context);
    return LayoutBuilder(
      builder: (_, space) {
        _tell(space.maxWidth, ratio);
        return widget.child;
      },
    );
  }
}
