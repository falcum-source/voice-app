import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import 'settled.dart';
import 'small_picture.dart';
import 'window_active.dart';

/// Flutter delays image decoding during a fast fling. Apply the same decision
/// before downloading or decrypting a preview. Cache hits and uploads stay
/// immediate. The parent reserves the same space while waiting.
class PreviewBytes extends StatefulWidget {
  const PreviewBytes({required super.key, required this.available, required this.load, required this.builder});

  final bool available;
  final Future<Uint8List?> Function() load;
  final AsyncWidgetBuilder<Uint8List?> builder;

  @override
  State<PreviewBytes> createState() => _PreviewBytesState();
}

class _PreviewBytesState extends State<PreviewBytes> {
  Timer? _retry;
  Future<Uint8List?>? _future;
  Uint8List? _initial;

  bool get _wait => !widget.available && Scrollable.recommendDeferredLoadingForContext(context);

  void _check() {
    if (_wait) {
      _retry = Timer(const Duration(milliseconds: 48), _check);
    } else {
      setState(() => _retry = null);
    }
  }

  @override
  void dispose() {
    _retry?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_future == null) {
      if (_wait) {
        _retry ??= Timer(const Duration(milliseconds: 48), _check);
        return widget.builder(context, const AsyncSnapshot<Uint8List?>.nothing());
      }
      _retry?.cancel();
      _future = widget.load();
      _initial = settledValue<Uint8List?>(_future!);
    }
    // A settled hit needs neither a subscription nor another frame.
    if (_initial != null) {
      return widget.builder(context, AsyncSnapshot.withData(ConnectionState.done, _initial));
    }
    return FutureBuilder<Uint8List?>(future: _future, builder: widget.builder);
  }
}

/// Clamp both dimensions even for very tall images and panoramas. Round
/// larger widths up to reuse decodes across window and sidebar adjustments.
/// Keep thumbnails exact so rounding never adds more than 10% to the width.
ResizeImage previewProvider(Uint8List bytes, int width, {required bool animated}) {
  final limit = animated ? 1024 : 1600;
  final pixels = width.clamp(1, limit);
  return sizedPreview(
    bytes,
    width: pixels <= 320 ? pixels : ((pixels + 31) ~/ 32) * 32,
    height: limit,
    animated: animated,
  );
}

/// How wide a copy to ask the server for, to draw a picture [width] pixels across: just what [previewProvider] decodes it at,
/// or it would be made smaller twice and look softer. The small ones it decodes exactly come from one at least twice as
/// wide, which leaves as much to choose from as the picture itself.
int previewCopy(int width) => (((width <= 320 ? width * 2 : width) + 31) ~/ 32 * 32).clamp(192, 1600);

/// Static pictures don't need scroll listeners or animation timers.
Widget chatPreviewImage(Uint8List bytes, int width, {required BoxFit fit, ImageErrorWidgetBuilder? errorBuilder}) {
  final animated = mayAnimate(bytes);
  final image = Image(
    image: previewProvider(bytes, width, animated: animated),
    fit: fit,
    gaplessPlayback: true,
    filterQuality: FilterQuality.low,
    errorBuilder: errorBuilder,
  );
  return animated ? RepaintBoundary(child: WhileActive(stillWhileScrolling: true, child: image)) : image;
}
