import 'dart:io';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:path_provider/path_provider.dart';

Future<Directory> _folder() async {
  final folder = Directory('${(await getTemporaryDirectory()).path}${Platform.pathSeparator}destinova-voice');
  await folder.create(recursive: true);
  return folder;
}

String _name(String id) => id.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');

/// Where a new recording goes (an M4A file; see VoiceRecorder).
Future<String> recordingPath() async =>
    '${(await _folder()).path}${Platform.pathSeparator}recording-${DateTime.now().millisecondsSinceEpoch}.m4a';

/// A finished recording's bytes; its file goes once they're read (null when there's none).
Future<Uint8List?> readRecording(String? path) async {
  if (path == null || path.isEmpty) return null;
  final file = File(path);
  if (!await file.exists()) return null;
  final bytes = await file.readAsBytes();
  try {
    await file.delete();
  } catch (_) {}
  return bytes;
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
