import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path_provider/path_provider.dart';
import 'package:video_player/video_player.dart';

import 'api.dart' show ApiException, SealedVideo, videoTypeOf;
import 'playback_files.dart';
import 'sending_video.dart';

final _cache = PlaybackFiles(_folder, RegExp(r'^[A-Za-z0-9_-]+\.(mp4|mov|webm|sealed)(\.part)?$'));
final _clients = <HttpClient>{};
final _stops = <Completer<void>>{};

Future<void> clearPlaybackVideos() {
  _pending.clear();
  _ahead.clear();
  for (final client in _clients) {
    client.close(force: true);
  }
  for (final stop in _stops) {
    stop.complete();
  }
  _stops.clear();
  return _cache.clear().whenComplete(() => _kept = 0);
}

const _types = {'mp4': 'video/mp4', 'mov': 'video/quicktime', 'webm': 'video/webm'};

/// Videos played or downloaded ahead are kept here; past this, the ones not played for longest are let go.
@visibleForTesting
int keepBytes = 1500 << 20;

// How much is kept, about.
var _kept = 0;

Future<Directory>? _made;
Future<Directory> _folder() => _made ??= () async {
  try {
    final folder = Directory('${(await getTemporaryDirectory()).path}${Platform.pathSeparator}destinova-videos');
    if (await FileSystemEntity.isLink(folder.path)) throw const FileSystemException('Invalid playback directory');
    await folder.create(recursive: true);
    await _trim(folder).catchError((Object _) {});
    return folder;
  } catch (_) {
    _made = null; // tried again next time
    rethrow;
  }
}();

Future<void> _trim(Directory folder, {String? justWritten}) async {
  _kept = 0; // what's written meanwhile is added to this, and at most counted twice
  final files = <(File, FileStat)>[];
  await for (final entry in folder.list(followLinks: false)) {
    if (entry is File && _cache.generated.hasMatch(entry.uri.pathSegments.last)) files.add((entry, await entry.stat()));
  }
  files.sort((a, b) => b.$2.modified.compareTo(a.$2.modified)); // newest first
  final busy = {for (final id in _pending.keys) _name(id)};
  var room = keepBytes, kept = 0;
  for (final (file, stat) in files) {
    final name = file.uri.pathSegments.last;
    // What a story's editor played a video from (see _openClip): under a name nothing asks for again.
    final left = justWritten == null && name.startsWith('story-new-');
    if (!left) room -= stat.size;
    // What's being written or fetched now is left alone. The first time nothing is: a part was cut off by the app closing.
    final inUse =
        justWritten != null &&
        (file.path == justWritten ||
            file.path.endsWith('.part') ||
            busy.contains(name.split('.').first));
    if (inUse || (room >= 0 && !left && !file.path.endsWith('.part'))) {
      kept += stat.size;
      continue;
    }
    try {
      await file.delete();
    } catch (_) {
      kept += stat.size; // on Windows one that's playing can't be: another time
    }
  }
  _kept += kept;
}

/// Puts a complete [partial] in its place, and makes room for it.
Future<File> _publish(File partial, String path) async {
  final file = await partial.rename(path);
  try {
    _kept += await file.length();
    if (_kept > keepBytes) await _trim(file.parent, justWritten: file.path);
  } catch (_) {}
  return file;
}

/// About to be played: the last to be let go. Before the player opens it, as Windows can't do both at once.
Future<void> _played(File file) async {
  try {
    final now = DateTime.now();
    if (now.difference(await file.lastModified()) > const Duration(hours: 1)) await file.setLastModified(now);
  } catch (_) {}
}

String _name(String id) => id.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');

String _ending(Uint8List bytes) => switch (videoTypeOf(bytes)) {
  'video/quicktime' => 'mov',
  'video/webm' => 'webm',
  _ => 'mp4',
};

Future<File> _write(String id, Uint8List bytes) async {
  final extension = _ending(bytes);
  final file = File('${(await _folder()).path}${Platform.pathSeparator}${_name(id)}.$extension');
  // Publish only a complete file. A tap during a send waits for the same
  // write instead of opening a truncated MP4 or downloading another copy.
  final partial = File('${file.path}.part');
  try {
    await writeInParts(partial, bytes);
    return await _publish(partial, file.path);
  } catch (_) {
    await partial.delete().catchError((Object _) => partial);
    rethrow;
  }
}

final _pending = <String, Future<File?>>{};

Future<File?> _cached(String id) async {
  final folder = await _folder();
  for (final extension in _types.keys) {
    final kept = File('${folder.path}${Platform.pathSeparator}${_name(id)}.$extension');
    final stat = await kept.stat();
    if (stat.type == FileSystemEntityType.file && stat.size > 0) return kept;
  }
  return null;
}

Future<File?> _obtain(String id, Future<Uint8List?> Function() load, [SealedVideo? sealed]) => _pending[id] ??= () async {
  final session = _cache.session;
  try {
    final file = await _cache.access(session, () => _cached(id));
    if (file != null || session != _cache.session) return file;
    if (sealed != null) {
      final came = await _cache.access(session, () => _unseal(id, sealed));
      if (came == null || came.done) return came?.file;
    }
    final bytes = await load();
    return bytes == null ? null : await _cache.access(session, () => _write(id, bytes));
  } finally {
    if (session == _cache.session) _pending.remove(id);
  }
}();

/// Encrypted video [id] by way of a file with it still scrambled. Its file, null when it's gone or can't be opened; not
/// done when it has to go through memory: a network that cuts connections, or no room for both files.
Future<({bool done, File? file})> _unseal(String id, SealedVideo video) async {
  final stop = Completer<void>();
  _stops.add(stop);
  File? sealed, partial;
  var unwritten = false;
  try {
    final path = '${(await _folder()).path}${Platform.pathSeparator}${_name(id)}';
    sealed = File('$path.sealed.part');
    partial = File('$path.mp4.part');
    final out = await sealed.open(mode: FileMode.write);
    final bool? came;
    try {
      came = await video.download((part) async {
        try {
          await out.writeFrom(part);
        } catch (_) {
          unwritten = true;
          rethrow;
        }
      }, stop.future);
    } finally {
      await out.close();
    }
    if (came == null) return (done: false, file: null);
    if (!came || stop.isCompleted) return (done: true, file: null);
    // The plain file is only there once it has passed its check.
    final opened = await video.open(sealed.path, partial.path, stop.future);
    if (opened == null) return (done: false, file: null);
    if (!opened || stop.isCompleted) return (done: true, file: null);
    final head = await partial.openRead(0, 12).fold(BytesBuilder(), (all, part) => all..add(part));
    return (done: true, file: await _publish(partial, '$path.${_ending(head.takeBytes())}'));
  } catch (e) {
    if (e is ApiException && !unwritten) rethrow;
    return (done: false, file: null);
  } finally {
    _stops.remove(stop);
    for (final left in [?sealed, ?partial]) {
      await left.delete().catchError((Object _) => left);
    }
  }
}

Future<bool> hasKeptVideo(String id) async {
  try {
    return await (_pending[id] ?? _cache.access(_cache.session, () => _cached(id))) != null;
  } catch (_) {
    return false;
  }
}

/// Hands the file of video [id] to [use] when it's on this device already (played, downloaded ahead or sent from here):
/// its path and its type. Signing out waits for [use] before it takes the file away. False when there's no such file, or
/// it went meanwhile.
Future<bool> withKeptVideo(String id, Future<void> Function(String path, String type) use) async {
  final session = _cache.session;
  try {
    await _pending[id];
  } catch (_) {
    // It couldn't be fetched there either: whoever asked for it is told.
  }
  return await _cache.access(session, () async {
        final file = await _cached(id);
        if (file == null) return false;
        try {
          await use(file.path, _types[file.path.split('.').last]!);
          return true;
        } catch (_) {
          if (await file.exists()) rethrow;
          return false; // the phone made room meanwhile
        }
      }) ??
      false;
}

/// Downloads video [id] from its [link] to where the played ones are kept, unless it's there already. False when it
/// couldn't be.
Future<bool> fetchVideo(String id, String link) async => await _downloaded(id, link, null) != null;

/// Gets encrypted video [id] to where the played ones are kept, unless it's there already.
Future<void> fetchSealed(String id, Future<Uint8List?> Function() load, SealedVideo sealed) =>
    _obtain(id, load, sealed);

/// Players share file preparation, never a playback controller. An encrypted one comes by way of [sealed] where it can.
Future<VideoPlayerController?> videoController(
  String id,
  Future<Uint8List?> Function() load, {
  SealedVideo? sealed,
}) async {
  final file = await _obtain(id, load, sealed);
  if (file == null) return null;
  await _played(file);
  return VideoPlayerController.file(file);
}

/// Windows' own player streams poorly (it stalls and stutters), so there a video is downloaded from its [link] first
/// and played from the file: written as it comes in, not held in memory; [progress] hears how far it is (0 to 1, null
/// when the size isn't known). Kept like the others, so playing it again starts at once. Null when it couldn't be.
Future<VideoPlayerController?> downloadedVideo(String id, String link, {void Function(double?)? progress}) async {
  final file = await _downloaded(id, link, progress);
  if (file == null) return null;
  await _played(file);
  return VideoPlayerController.file(file);
}

Future<File?> _downloaded(String id, String link, void Function(double?)? progress) {
  final session = _cache.session;
  return _pending[id] ??= () async {
    try {
      final cached = await _cache.access(session, () => _cached(id));
      return cached ?? await _cache.access(session, () => _download(id, link, progress));
    } finally {
      if (session == _cache.session) _pending.remove(id);
    }
  }();
}

/// Whether videos are downloaded before they play here (Windows).
bool get downloadsBeforePlaying => Platform.isWindows;

Future<File?> _download(String id, String link, void Function(double?)? progress) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  _clients.add(client);
  File? partial;
  try {
    final response = await (await client.getUrl(Uri.parse(link))).close().timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) {
      await response.drain<void>().catchError((Object _) {});
      return null;
    }
    final type = response.headers.contentType?.mimeType ?? '';
    final extension = type == 'video/quicktime'
        ? 'mov'
        : type == 'video/webm'
        ? 'webm'
        : 'mp4';
    final file = File('${(await _folder()).path}${Platform.pathSeparator}${_name(id)}.$extension');
    partial = File('${file.path}.part');
    final total = response.contentLength;
    final sink = partial.openWrite();
    var got = 0;
    try {
      await for (final chunk in response.timeout(const Duration(seconds: 30))) {
        sink.add(chunk);
        got += chunk.length;
        progress?.call(total > 0 ? got / total : null);
      }
    } finally {
      await sink.close();
    }
    if (total > 0 && got != total) throw const HttpException('The download stopped part way.');
    return await _publish(partial, file.path);
  } catch (_) {
    await partial?.delete().catchError((Object _) => partial!);
    return null;
  } finally {
    _clients.remove(client);
    client.close(force: true);
  }
}

Future<void> keepVideo(String id, Uint8List bytes) async {
  try {
    await _obtain(id, () async => bytes);
  } catch (_) {}
}

/// Keeps a video you just sent from a file: the file itself, moved here.
Future<void> keepSent(String id, SendingVideo video) async {
  final session = _cache.session;
  try {
    await (_pending[id] ??= () async {
      try {
        return await _cache.access(session, () async {
          final ending = _types.entries.firstWhere((t) => t.value == video.type).key;
          final file = File('${(await _folder()).path}${Platform.pathSeparator}${_name(id)}.$ending');
          return await _cached(id) ?? await _publish(await video.moveTo('${file.path}.part'), file.path);
        });
      } finally {
        if (session == _cache.session) _pending.remove(id);
      }
    }());
  } catch (_) {
    // It's downloaded again if it's played.
  }
  video.discard();
}

/// A player for a video that isn't sent yet, from the file it's sent from.
VideoPlayerController? sendingController(SendingVideo video) => VideoPlayerController.file(File(video.path));

/// A video on this device already, to send again from its file; null when it isn't here.
Future<SendingVideo?> keptToSend(String id) async {
  SendingVideo? video;
  await withKeptVideo(id, (path, type) async {
    final file = File(path);
    await _played(file); // the last to be let go
    video = SendingVideo.kept(file, type, await file.length(), _cache);
  }).catchError((Object _) => false);
  return video;
}

// Downloads ahead, one at a time, newest asked first.
final _ahead = <(String, Future<Uint8List?> Function(), SealedVideo?, bool Function())>[];
var _aheadBusy = false;

/// Downloads video [id] ahead (an encrypted one, which can't stream), so it plays at once when it's tapped.
void prefetchVideo(
  String id,
  Future<Uint8List?> Function() load, {
  SealedVideo? sealed,
  required bool Function() stillWanted,
}) {
  if (_pending.containsKey(id)) return;
  _ahead.removeWhere((a) => a.$1 == id);
  _ahead.add((id, load, sealed, stillWanted));
  if (_ahead.length > 4) _ahead.removeAt(0); // scrolled past: the oldest asks are dropped
  if (!_aheadBusy) unawaited(_nextAhead());
}

Future<void> _nextAhead() async {
  _aheadBusy = true;
  try {
    while (_ahead.isNotEmpty) {
      final (id, load, sealed, stillWanted) = _ahead.removeLast();
      try {
        // Check before joining the shared file request. A tap can still
        // start its own download even when a queued preview is obsolete.
        if (!stillWanted()) continue;
        await _obtain(id, load, sealed);
      } catch (_) {}
    }
  } finally {
    _aheadBusy = false;
  }
}
