import 'dart:io';

import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;
import 'package:path_provider/path_provider.dart';

const _uuid = r'[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}';
final _pickedFolder = RegExp('^$_uuid\$');

// A picture made smaller by the picker, and one or a video from the camera.
final _pickedFile = RegExp('^(scaled_.*|$_uuid\\d*\\.(jpg|mp4))\$');

// A video whose first frame was being made (video_poster_io.dart).
final _firstFrame = RegExp(r'^first-frame-\d{16}\.(mp4|mov|webm)$');

bool get _android => defaultTargetPlatform == TargetPlatform.android;
bool get _phone => _android || defaultTargetPlatform == TargetPlatform.iOS;

String _nameOf(FileSystemEntity entry) => entry.path.split(Platform.pathSeparator).last;

/// Deletes the copies the phone's picker or camera made ([paths]), once they've been read. On a computer they're the
/// files you chose themselves: never touched.
Future<void> dropPicked(Iterable<String> paths) async {
  if (!_phone) return;
  final own = <String>[];
  // An iPhone's are in its other temporary folder.
  for (final folder in [getTemporaryDirectory, if (!_android) () async => Directory.systemTemp]) {
    try {
      own.add('${await (await folder()).resolveSymbolicLinks()}${Platform.pathSeparator}');
    } catch (_) {}
  }
  for (final path in paths) {
    try {
      final file = File(await File(path).resolveSymbolicLinks());
      if (!own.any(file.path.startsWith)) continue;
      await file.delete();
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
  } catch (_) {
    // Tried again the next time the app runs.
  }
}
