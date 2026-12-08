import 'dart:js_interop';
import 'dart:typed_data';

import 'package:video_player/video_player.dart';
import 'package:web/web.dart' as web;

import 'api.dart' show videoTypeOf;

// The page's blobs of the videos played lately, by id.
final _urls = <String, String>{};

String _blobUrl(String id, Uint8List bytes) {
  final blob = web.Blob([bytes.toJS].toJS, web.BlobPropertyBag(type: videoTypeOf(bytes) ?? 'video/mp4'));
  final url = web.URL.createObjectURL(blob);
  _urls[id] = url;
  while (_urls.length > 6) {
    web.URL.revokeObjectURL(_urls.remove(_urls.keys.first)!);
  }
  return url;
}

/// Whether video [id] is already in the page (one you sent, or played before it could stream).
Future<bool> hasKeptVideo(String id) async => _urls.containsKey(id);

/// A player for video [id]: from a blob made before, else [load]ed (null when it couldn't be).
Future<VideoPlayerController?> videoController(String id, Future<Uint8List?> Function() load) async {
  var url = _urls[id];
  if (url == null) {
    final bytes = await load();
    if (bytes == null) return null;
    url = _blobUrl(id, bytes);
  }
  return VideoPlayerController.networkUrl(Uri.parse(url));
}

/// Keeps a video you just sent, so it plays without downloading it again.
Future<void> keepVideo(String id, Uint8List bytes) async => _blobUrl(id, bytes);
