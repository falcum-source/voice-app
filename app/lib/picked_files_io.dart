import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:path_provider/path_provider.dart';

import 'sending_video_io.dart' show sweepSendingVideos;
import 'sound_files_io.dart' show sweepSoundFiles;
import 'voice_files_io.dart' show sweepRecordings;

const _uuid = r'[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}';
final _pickedFolder = RegExp('^$_uuid\$');

// A picture made smaller by the picker, and one or a video from the camera.
final _pickedFile = RegExp('^(scaled_.*|$_uuid\\d*\\.(jpg|mp4))\$');

// A video whose first frame was being made (video_poster_io.dart).
final _firstFrame = RegExp(r'^first-frame-\d{16}\.(mp4|mov|webm)$');

bool get _android => defaultTargetPlatform == TargetPlatform.android;
bool get _phone => _android || defaultTargetPlatform == TargetPlatform.iOS;

String _nameOf(FileSystemEntity entry) => entry.path.split(Platform.pathSeparator).last;

/// How [file] starts: enough to see what it is.
Future<Uint8List> startOf(XFile file) async =>
    (await file.openRead(0, 12).fold(BytesBuilder(), (all, part) => all..add(part))).takeBytes();

/// Whether [path] is a copy the phone's picker or camera made for the app, in its own temporary files. On a computer
/// it's the file you chose yourself: never.
Future<bool> isPickedCopy(String path) async {
  if (!_phone) return false;
  final folder = '${await File(path).parent.resolveSymbolicLinks()}${Platform.pathSeparator}';
  // An iPhone's are in its other temporary folder.
  for (final own in [getTemporaryDirectory, if (!_android) () async => Directory.systemTemp]) {
    try {
      if (folder.startsWith('${await (await own()).resolveSymbolicLinks()}${Platform.pathSeparator}')) return true;
    } catch (_) {}
  }
  return false;
}

/// Deletes the copies the phone's picker or camera made ([paths]), once they've been read. A file of your own is never
/// touched.
Future<void> dropPicked(Iterable<String> paths) async {
  for (final path in paths) {
    try {
      if (!await isPickedCopy(path)) continue;
      final file = File(path);
      await file.delete().catchError((Object _) => file); // a video being sent has been moved already
      // Android's are each in a folder of their own.
      if (_pickedFolder.hasMatch(_nameOf(file.parent))) await file.parent.delete();
    } catch (_) {
      // It goes with the others (below).
    }
  }
}

/// Deletes what has been left among the app's temporary files for more than a day: by an app that was closed in the
/// middle of something, and by Android's pickers, which never take their copies away.
Future<void> sweepTemporaryFiles() async {
  try {
    final before = DateTime.now().subtract(const Duration(days: 1));
    Future<void> sweep(Directory folder, bool Function(FileSystemEntity entry, String name) ours) async {
      await for (final entry in folder.list(followLinks: false)) {
        if (!ours(entry, _nameOf(entry))) continue;
        try {
          if ((await entry.stat()).modified.isBefore(before)) await entry.delete(recursive: true);
        } catch (_) {}
      }
    }

    final folder = await getTemporaryDirectory();
    await sweep(
      folder,
      (entry, name) => entry is File
          ? _firstFrame.hasMatch(name) || (_android && _pickedFile.hasMatch(name))
          : _android && entry is Directory && _pickedFolder.hasMatch(name),
    );
    // On their way to the phone's photos (file_saver_io.dart).
    final saving = Directory('${folder.path}${Platform.pathSeparator}saving');
    if (_phone && await saving.exists()) await sweep(saving, (entry, _) => entry is File);
    await sweepSendingVideos();
    await sweepSoundFiles(before);
    await sweepRecordings(before);
  } catch (_) {
    // Tried again the next time the app runs.
  }
}
