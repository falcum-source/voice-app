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
  _latest = _name(id);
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
  final folder = await _folder();
  final file = File('${folder.path}${Platform.pathSeparator}${_name(id)}.$extension');
  if (!await file.exists() || await file.length() != bytes.length) {
    await file.writeAsBytes(bytes, flush: true);
    await _trim(folder, file.path);
  }
  return DeviceFileSource(file.path);
}

// The one asked for last, from the moment it is: another may still be being written. (Playing a file again doesn't make
// it any newer.)
String? _latest;

const _most = 20, _mostBytes = 32 << 20; // as many as VoicePlayer keeps in memory

/// Deletes all but the newest voice messages, once [written] has been added: one played again later is written again.
Future<void> _trim(Directory folder, String written) async {
  try {
    final kept = <(File, FileStat)>[];
    await for (final entry in folder.list(followLinks: false)) {
      if (entry is File && _playback.generated.hasMatch(_nameOf(entry))) kept.add((entry, await entry.stat()));
    }
    kept.sort((a, b) => b.$2.modified.compareTo(a.$2.modified));
    var bytes = 0;
    for (final (i, (file, stat)) in kept.indexed) {
      bytes += stat.size;
      if (i == 0 || (i < _most && bytes <= _mostBytes) || file.path == written) continue;
      if (_nameOf(file).split('.').first == _latest) continue;
      await file.delete().catchError((Object _) => file); // still playing, perhaps
    }
  } catch (_) {
    // Tried again with the next one.
  }
}

String _nameOf(File file) => file.path.split(Platform.pathSeparator).last;

/// Deletes the recordings that were cut off when the app was closed, once nothing has been added to them since [before].
Future<void> sweepRecordings(DateTime before) async {
  final folder = await _folder();
  await for (final entry in folder.list(followLinks: false)) {
    if (entry is! File || !_recording.hasMatch(_nameOf(entry))) continue;
    if ((await entry.stat()).modified.isBefore(before)) await entry.delete().catchError((Object _) => entry);
  }
}

final _recording = RegExp(r'^recording-\d+\.(m4a|wav)$');
