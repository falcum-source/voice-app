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
  await file.writeAsBytes(bytes, flush: true);
  return file;
}

/// Whether video [id] is kept on this device (one you sent, or played before it could stream).
Future<bool> hasKeptVideo(String id) async {
  final folder = await _folder();
  for (final extension in _extensions) {
    final kept = File('${folder.path}${Platform.pathSeparator}${_name(id)}.$extension');
    if (await kept.exists() && await kept.length() > 0) return true;
  }
  return false;
}

/// A player for video [id]: from the copy kept on this device, else [load]ed (null when it couldn't be).
Future<VideoPlayerController?> videoController(String id, Future<Uint8List?> Function() load) async {
  final folder = await _folder();
  for (final extension in _extensions) {
    final kept = File('${folder.path}${Platform.pathSeparator}${_name(id)}.$extension');
    if (await kept.exists() && await kept.length() > 0) return VideoPlayerController.file(kept);
  }
  final bytes = await load();
  if (bytes == null) return null;
  return VideoPlayerController.file(await _write(id, bytes));
}

/// Keeps a video you just sent, so it plays without downloading it again.
Future<void> keepVideo(String id, Uint8List bytes) async {
  try {
    await _write(id, bytes);
  } catch (_) {}
}
