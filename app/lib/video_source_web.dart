import 'dart:js_interop';
import 'dart:typed_data';

import 'package:video_player/video_player.dart';
import 'package:web/web.dart' as web;

import 'api.dart' show videoTypeOf;
import 'browser_videos.dart';
import 'media_budget.dart';

final _videos = BrowserVideos(
  retainedMedia,
  create: (bytes) {
    final blob = web.Blob([bytes.toJS].toJS, web.BlobPropertyBag(type: videoTypeOf(bytes) ?? 'video/mp4'));
    return web.URL.createObjectURL(blob);
  },
  revoke: (url) => web.URL.revokeObjectURL(url),
);

Future<void> clearPlaybackVideos() async => _videos.clear();

/// Whether video [id] is already in the page (one you sent, or played before it could stream).
Future<bool> hasKeptVideo(String id) async => _videos.has(id);

/// Browsers stream videos well: they aren't downloaded first.
Future<VideoPlayerController?> downloadedVideo(String id, String link, {void Function(double?)? progress}) async =>
    null;
bool get downloadsBeforePlaying => false;

/// A player for video [id]: from a blob made before, else [load]ed (null when it couldn't be).
Future<VideoPlayerController?> videoController(String id, Future<Uint8List?> Function() load) =>
    _videos.open(id, load);

/// Keeps a small video you just sent, so it plays without downloading it again.
Future<void> keepVideo(String id, Uint8List bytes) async {
  try {
    _videos.keepSent(id, bytes);
  } catch (_) {
    // A browser can refuse a blob. Playback can still use the server.
  }
}

/// The website doesn't download videos ahead (each would be held in the page's memory).
void prefetchVideo(String id, Future<Uint8List?> Function() load, {required bool Function() stillWanted}) {}
