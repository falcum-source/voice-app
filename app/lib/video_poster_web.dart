import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:web/web.dart' as web;

/// The longest side of a video's first frame.
const posterSide = 640;

/// The browser plays the video (muted, unseen) to its first frame and draws it.
Future<Uint8List?> videoPoster(Uint8List video, String type) async {
  final url = web.URL.createObjectURL(web.Blob([video.toJS].toJS, web.BlobPropertyBag(type: type)));
  final player = web.HTMLVideoElement()
    ..muted = true
    ..playsInline = true
    ..preload = 'auto';
  try {
    final loaded = Future.any([player.onLoadedData.first, player.onError.first.then((_) => throw StateError('error'))]);
    player.src = url;
    await loaded.timeout(const Duration(seconds: 15));
    // A moment in, as the very first frame is black in some videos.
    final seeked = player.onSeeked.first;
    player.currentTime = math.min(0.1, player.duration.isFinite ? player.duration / 2 : 0.1);
    await seeked.timeout(const Duration(seconds: 10));
    final (w, h) = (player.videoWidth, player.videoHeight);
    if (w <= 0 || h <= 0) return null;
    final scale = math.min(1.0, posterSide / math.max(w, h));
    final canvas = web.HTMLCanvasElement()
      ..width = (w * scale).round()
      ..height = (h * scale).round();
    canvas.context2D.drawImage(player, 0, 0, canvas.width, canvas.height);
    final data = canvas.toDataURL('image/jpeg', 0.8.toJS);
    final comma = data.indexOf(',');
    return comma < 0 || !data.startsWith('data:image/jpeg') ? null : base64Decode(data.substring(comma + 1));
  } catch (_) {
    return null;
  } finally {
    player.removeAttribute('src');
    player.load();
    web.URL.revokeObjectURL(url);
  }
}
