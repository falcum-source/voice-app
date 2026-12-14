import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';
import 'package:video_player/video_player.dart';

import 'api.dart' show videoTypeOf;

const _extensions = ['mp4', 'mov', 'webm'];

Future<Directory> _folder() async {
  final folder = Directory('${(await getTemporaryDirectory()).path}${Platform.pathSeparator}destinova-videos');
  await folder.create(recursive: true);
  return folder;
}

String _name(String id) => id.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');

Future<File> _write(String id, Uint8List bytes) async {
  final extension = switch (videoTypeOf(bytes)) {
    'video/quicktime' => 'mov',
    'video/webm' => 'webm',
    _ => 'mp4',
  };
  final file = File('${(await _folder()).path}${Platform.pathSeparator}${_name(id)}.$extension');
  // Publish only a complete file. A tap during a send waits for the same
  // write instead of opening a truncated MP4 or downloading another copy.
  final partial = File('${file.path}.part');
  try {
    await partial.writeAsBytes(bytes);
    return await partial.rename(file.path);
  } catch (_) {
    await partial.delete().catchError((Object _) => partial);
    rethrow;
  }
}

final _pending = <String, Future<File?>>{};

Future<File?> _cached(String id) async {
  final folder = await _folder();
  for (final extension in _extensions) {
    final kept = File('${folder.path}${Platform.pathSeparator}${_name(id)}.$extension');
    final stat = await kept.stat();
    if (stat.type == FileSystemEntityType.file && stat.size > 0) return kept;
  }
  return null;
}

Future<File?> _obtain(String id, Future<Uint8List?> Function() load) => _pending[id] ??= () async {
  try {
    final file = await _cached(id);
    if (file != null) return file;
    final bytes = await load();
    return bytes == null ? null : await _write(id, bytes);
  } finally {
    _pending.remove(id);
  }
}();

Future<bool> hasKeptVideo(String id) async {
  try {
    return await (_pending[id] ?? _cached(id)) != null;
  } catch (_) {
    return false;
  }
}

/// Players share file preparation, never a playback controller.
Future<VideoPlayerController?> videoController(String id, Future<Uint8List?> Function() load) async {
  final file = await _obtain(id, load);
  return file == null ? null : VideoPlayerController.file(file);
}

Future<void> keepVideo(String id, Uint8List bytes) async {
  try {
    await _obtain(id, () async => bytes);
  } catch (_) {}
}
