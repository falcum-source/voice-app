import 'dart:io';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:path_provider/path_provider.dart';

import 'playback_files.dart';

final _playback = PlaybackFiles(
  _folder,
  RegExp(r'^(?!recording-)[A-Za-z0-9_-]+\.(wav|ogg|webm|m4a|mp3)$'),
);

Future<void> clearPlaybackVoice() => _playback.clear();

Future<Directory> _folder() async {
  final folder = Directory('${(await getTemporaryDirectory()).path}${Platform.pathSeparator}destinova-voice');
  if (await FileSystemEntity.isLink(folder.path)) throw const FileSystemException('Invalid voice directory');
  await folder.create(recursive: true);
  return folder;
}

String _name(String id) => id.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');

/// Where a new recording goes (M4A, or WAV on devices without the AAC encoder).
Future<String> recordingPath({bool wav = false}) async =>
    '${(await _folder()).path}${Platform.pathSeparator}recording-${DateTime.now().microsecondsSinceEpoch}.${wav ? 'wav' : 'm4a'}';

/// A finished recording's bytes; its file goes once they're read (null when there's none).
Future<Uint8List?> readRecording(String? path) async {
  if (path == null || path.isEmpty) return null;
  final file = File(path);
  if (!await file.exists()) return null;
  try {
    return await file.readAsBytes();
  } finally {
    await dropRecording(path);
  }
}

/// Throws away a recording that won't be sent.
Future<void> dropRecording(String? path) async {
  if (path == null || path.isEmpty) return;
  try {
    await File(path).delete();
  } catch (_) {}
}

/// Something the player can play voice message [id] from: a file written from its [bytes] (players on Windows and
/// Android play files more reliably than bytes in memory).
Future<Source> voiceSource(String id, Uint8List bytes) async {
  final result = await _playback.access(_playback.session, () => _writeVoice(id, bytes));
  if (result == null) throw StateError('Playback cancelled');
  return result;
}

Future<Source> _writeVoice(String id, Uint8List bytes) async {
  final extension = switch (bytes.length < 12 ? '' : String.fromCharCodes(bytes.sublist(0, 4))) {
    'RIFF' => 'wav',
    'OggS' => 'ogg',
    _ when bytes.length >= 12 && bytes[0] == 0x1a && bytes[1] == 0x45 => 'webm',
    _ when bytes.length >= 12 && String.fromCharCodes(bytes.sublist(4, 8)) == 'ftyp' => 'm4a',
    _ => 'mp3',
  };
  final file = File('${(await _folder()).path}${Platform.pathSeparator}${_name(id)}.$extension');
  if (!await file.exists() || await file.length() != bytes.length) await file.writeAsBytes(bytes, flush: true);
  return DeviceFileSource(file.path);
}
