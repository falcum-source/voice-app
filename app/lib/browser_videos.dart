import 'dart:typed_data';

import 'package:video_player/video_player.dart';

import 'media_budget.dart';

/// Object URLs keep their entire blob alive in the browser until revoked.
/// Players can share a URL. Only idle URLs count against the replay cache.
class BrowserVideos {
  BrowserVideos(this.budget, {required this.create, required this.revoke});
  final MediaBudget budget;
  final String Function(Uint8List) create;
  final void Function(String) revoke;

  final _videos = <String, _Video>{};
  final _idle = <String>{};
  final _pending = <String, Future<Uint8List?>>{};
  int _session = 0;

  bool has(String id) => _videos.containsKey(id);

  void clear() {
    _session++;
    _pending.clear();
    budget.clear(this);
    for (final video in _videos.values) {
      revoke(video.url);
    }
    _videos.clear();
    _idle.clear();
  }

  /// Avoid making a copy of a large upload just to immediately discard it.
  void keepSent(String id, Uint8List bytes) {
    if (has(id) || bytes.length > budget.limit) return;
    final video = _videos[id] = _Video(create(bytes), bytes.length);
    _keep(id, video);
  }

  Future<VideoPlayerController?> open(String id, Future<Uint8List?> Function() load) async {
    var video = _videos[id];
    if (video == null) {
      final session = _session;
      final bytes = await (_pending[id] ??= Future<Uint8List?>.sync(load).whenComplete(() {
        if (session == _session) _pending.remove(id);
      }));
      if (session != _session) return null;
      // The upload or another controller might have supplied this URL.
      video = _videos[id];
      if (video == null) {
        if (bytes == null) return null;
        video = _videos[id] = _Video(create(bytes), bytes.length);
      }
    }
    final active = video;
    if (_idle.remove(id)) budget.remove(this, id);
    active.players++;
    return _BlobPlayer(active.url, () {
      if (!identical(_videos[id], active)) return;
      if (--active.players == 0) _keep(id, active);
    });
  }

  void _keep(String id, _Video video) {
    _idle.add(id);
    budget.keepBytes(this, id, video.size, () => _discard(id));
    if (_idle.length > 6) {
      final oldest = _idle.first;
      budget.remove(this, oldest);
      _discard(oldest);
    }
  }

  void _discard(String id) {
    _idle.remove(id);
    revoke(_videos.remove(id)!.url);
  }
}

class _Video {
  _Video(this.url, this.size);
  final String url;
  final int size;
  int players = 0;
}

class _BlobPlayer extends VideoPlayerController {
  _BlobPlayer(String url, this._release) : super.networkUrl(Uri.parse(url));
  final void Function() _release;
  Future<void>? _closing;

  // A paused or expanded player can still seek. Let the browser finish
  // disposing the media element before its last URL becomes evictable.
  @override
  Future<void> dispose() => _closing ??= super.dispose().whenComplete(_release);
}
