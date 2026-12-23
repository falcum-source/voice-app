import 'dart:js_interop';
import 'dart:typed_data';

import 'package:video_player/video_player.dart';
import 'package:web/web.dart' as web;

import 'api.dart' show SealedVideo, videoTypeOf;
import 'sending_video.dart';

// The page's blobs of the videos played lately, by id.
final _urls = <String, String>{};
final _pending = <String, Future<String?>>{};

int _session = 0;

Future<void> clearPlaybackVideos() async {
  _session++;
  _pending.clear();
  for (final url in _urls.values) {
    web.URL.revokeObjectURL(url);
  }
  _urls.clear();
}

String? _cached(String id) {
  final url = _urls.remove(id);
  if (url != null) _urls[id] = url;
  return url;
}

String _blobUrl(String id, Uint8List bytes) {
  final kept = _cached(id);
  if (kept != null) return kept;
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

/// A browser has no files of the app's own to save or send again from.
Future<bool> withKeptVideo(String id, Future<void> Function(String path, String type) use) async => false;
Future<SendingVideo?> keptToSend(String id) async => null;
Future<void> keepSent(String id, SendingVideo video) async {}
VideoPlayerController? sendingController(SendingVideo video) => null;
Future<bool> fetchVideo(String id, String link) async => false;
Future<void> fetchSealed(String id, Future<Uint8List?> Function() load, SealedVideo sealed) async {}

/// Browsers stream videos well: they aren't downloaded first.
Future<VideoPlayerController?> downloadedVideo(String id, String link, {void Function(double?)? progress}) async =>
    null;
bool get downloadsBeforePlaying => false;

/// A player for video [id]: from a blob made before, else [load]ed (null when it couldn't be).
Future<VideoPlayerController?> videoController(
  String id,
  Future<Uint8List?> Function() load, {
  SealedVideo? sealed,
}) async {
  final session = _session;
  final url =
      _cached(id) ??
      await (_pending[id] ??= () async {
        try {
          final bytes = await load();
          return session != _session || bytes == null ? null : _blobUrl(id, bytes);
        } finally {
          if (session == _session) _pending.remove(id);
        }
      }());
  if (url == null || session != _session) return null;
  return VideoPlayerController.networkUrl(Uri.parse(url));
}

/// Keeps a video you just sent, so it plays without downloading it again.
Future<void> keepVideo(String id, Uint8List bytes) async {
  try {
    _blobUrl(id, bytes);
  } catch (_) {
    // A browser can refuse a large blob. Playback can still use the server.
  }
}

/// The website doesn't download videos ahead (each would be held in the page's memory).
void prefetchVideo(
  String id,
  Future<Uint8List?> Function() load, {
  SealedVideo? sealed,
  required bool Function() stillWanted,
}) {}
