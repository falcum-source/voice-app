import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:url_launcher/url_launcher.dart';

import 'playback_files.dart' show writeInParts;
import 'video_source.dart' show withKeptVideo;

/// What came of saving a file: where it went (null when you cancelled), and what to tell you.
typedef SavedFile = ({String? path, String? message, bool canOpen});

/// A picture or video to save: its file name, its type and its bytes. For a video this device has in a file, [kept] is
/// its id (video_source.dart): it's copied from there, and its bytes are only asked for if it's gone by then.
typedef MediaFile = ({String name, String type, String? kept, Future<Uint8List> Function() bytes});

const _files = MethodChannel('destinova/files');

/// Whether files are saved where you choose, as on a computer; tests save as a phone does too.
@visibleForTesting
bool savesAsComputer = Platform.isWindows || Platform.isMacOS || Platform.isLinux;

/// Saves [bytes] as [name] (already made safe by the server), as suits this device.
Future<SavedFile> saveFile(String name, String type, Uint8List bytes) async {
  if (savesAsComputer) {
    final downloads = await getDownloadsDirectory().catchError((Object _) => null);
    final place = await getSaveLocation(suggestedName: name, initialDirectory: downloads?.path);
    if (place == null) return (path: null, message: null, canOpen: false);
    await writeInParts(File(place.path), bytes, flush: true);
    return (path: place.path, message: 'Saved to ${place.path}', canOpen: true);
  }
  if (Platform.isAndroid) {
    // Kept with the app's temporary files, where Android's "Open with" may read it (res/xml/update_paths.xml).
    final folder = Directory('${(await getTemporaryDirectory()).path}/files');
    await folder.create(recursive: true);
    final file = await saveUniqueFile(folder, name, bytes);
    final opened = await _files
        .invokeMethod<bool>('open', {'path': file.path, 'type': type})
        .catchError((Object _) => false);
    final message = opened == true ? null : 'No app on this phone opens this kind of file.';
    return (path: file.path, message: message, canOpen: false);
  }
  // iPhone and iPad: the app's own folder, which the Files app shows (UIFileSharingEnabled in Info.plist).
  final folder = await getApplicationDocumentsDirectory();
  final file = await saveUniqueFile(folder, name, bytes);
  final where = 'Saved ${file.uri.pathSegments.last} in Files › Destinova.';
  return (path: file.path, message: where, canOpen: false);
}

/// Opens a file saved on a computer, with whatever opens files of its kind there.
Future<void> openSavedFile(String path) async {
  await launchUrl(Uri.file(path));
}

/// Saves pictures and videos from a chat, each fetched by [load] in turn: on a phone into its photos (on Android in
/// Pictures/Destinova or Movies/Destinova), on a computer where you choose (a folder, for several). Returns what to
/// tell you, or null when you cancelled.
Future<String?> saveMedia(int count, Future<MediaFile> Function(int index) load) async {
  if (savesAsComputer) {
    final downloads = await getDownloadsDirectory().catchError((Object _) => null);
    if (count == 1) {
      final file = await load(0);
      final place = await getSaveLocation(suggestedName: file.name, initialDirectory: downloads?.path);
      if (place == null) return null;
      await _put(file, File(place.path));
      return 'Saved to ${place.path}';
    }
    final folder = await getDirectoryPath(initialDirectory: downloads?.path, confirmButtonText: 'Save here');
    if (folder == null) return null;
    for (var i = 0; i < count; i++) {
      final file = await load(i);
      await _unique(Directory(folder), file.name, (place) => _put(file, place));
    }
    return 'Saved $count to $folder';
  }
  // A phone: its own code copies it into its photos, from the file it's in already or else a temporary one.
  Future<void> add(String path, MediaFile file) async {
    final args = {'path': path, 'name': file.name, 'type': file.type};
    var answer = await _files.invokeMethod<String>('saveMedia', args);
    // Android 9 and older need the storage permission to add to the photos.
    if (answer == 'permission' && await Permission.storage.request().isGranted) {
      answer = await _files.invokeMethod<String>('saveMedia', args);
    }
    if (answer == 'permission' || answer == 'denied') {
      throw Platform.isIOS
          ? 'Destinova can’t add to your photos. Allow it in Settings › Destinova › Photos.'
          : 'Destinova can’t save to this phone without the storage permission.';
    }
  }

  final temporary = Directory('${(await getTemporaryDirectory()).path}/saving');
  await temporary.create(recursive: true);
  for (var i = 0; i < count; i++) {
    final file = await load(i);
    if (file.kept != null && await withKeptVideo(file.kept!, (path, _) => add(path, file))) continue;
    final kept = File('${temporary.path}/${file.name}');
    try {
      await writeInParts(kept, await file.bytes(), flush: true);
      await add(kept.path, file);
    } finally {
      await kept.delete().catchError((Object _) => kept);
    }
  }
  final what = count == 1 ? 'Saved' : 'Saved $count';
  return Platform.isIOS ? '$what to Photos' : '$what to your gallery';
}

Future<void> _put(MediaFile file, File place) async {
  if (file.kept != null && await withKeptVideo(file.kept!, (path, _) => File(path).copy(place.path))) {
    // Windows gives a copy the date of the file it's from: it would be far down in a folder sorted by date.
    await place.setLastModified(DateTime.now()).catchError((Object _) {});
    return;
  }
  await writeInParts(place, await file.bytes(), flush: true);
}

Future<File> saveUniqueFile(Directory folder, String name, Uint8List bytes) =>
    _unique(folder, name, (file) => writeInParts(file, bytes, flush: true));

/// Reserve atomically so concurrent downloads cannot truncate one another.
/// Keep a byte budget even for names from older servers and encrypted DMs.
Future<File> _unique(Directory folder, String name, Future<void> Function(File file) write) async {
  name = name.split(RegExp(r'[/\\]')).last;
  if (name.isEmpty || name == '.' || name == '..') name = 'file';
  final dot = name.lastIndexOf('.');
  final extension = dot > 0 && name.length - dot <= 12 ? name.substring(dot) : '';
  final stem = name.substring(0, name.length - extension.length);
  for (var n = 1; ; n++) {
    final suffix = n == 1 ? extension : ' ($n)$extension';
    var budget = 255 - utf8.encode(suffix).length;
    final base = StringBuffer();
    for (final rune in stem.runes) {
      budget -= utf8.encode(String.fromCharCode(rune)).length;
      if (budget < 0) break;
      base.writeCharCode(rune);
    }
    final file = File('${folder.path}${Platform.pathSeparator}$base$suffix');
    try {
      await file.create(exclusive: true);
    } on PathExistsException {
      continue;
    }
    try {
      await write(file);
      return file;
    } catch (_) {
      await file.delete().catchError((Object _) => file);
      rethrow;
    }
  }
}
