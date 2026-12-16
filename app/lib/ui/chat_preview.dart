import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../pictures.dart' show pictureType;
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

// An animated PNG must declare acTL before the first image data chunk.
bool _mayAnimate(Uint8List bytes) {
  switch (pictureType(bytes)) {
    case 'image/jpeg':
      return false;
    case 'image/webp':
      return bytes.length > 20 && bytes[12] == 0x56 && bytes[15] == 0x58 && (bytes[20] & 2) != 0;
    case 'image/png':
      final data = ByteData.sublistView(bytes);
      for (var i = 8; i + 8 <= bytes.length && i < 4096; i += data.getUint32(i) + 12) {
        final type = data.getUint32(i + 4);
        if (type == 0x49444154) return false; // IDAT
        if (type == 0x6163544c) return true; // acTL
      }
      return true;
    default:
      return true;
  }
}

/// Static pictures don't need scroll listeners or animation timers.
Widget chatPreviewImage(Uint8List bytes, int width, {required BoxFit fit, ImageErrorWidgetBuilder? errorBuilder}) {
  final animated = _mayAnimate(bytes);
  final image = Image(
    image: previewProvider(bytes, width, animated: animated),
    fit: fit,
    gaplessPlayback: true,
    filterQuality: FilterQuality.low,
    errorBuilder: errorBuilder,
  );
  return animated ? RepaintBoundary(child: WhileActive(stillWhileScrolling: true, child: image)) : image;
}
