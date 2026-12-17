import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:url_launcher/url_launcher.dart';

/// What came of saving a file: where it went (null when you cancelled), and what to tell you.
typedef SavedFile = ({String? path, String? message, bool canOpen});

/// A picture or video to save: its file name, its type and its bytes.
typedef MediaFile = ({String name, String type, Uint8List bytes});

const _files = MethodChannel('destinova/files');

bool get _computer => Platform.isWindows || Platform.isMacOS || Platform.isLinux;

/// Saves [bytes] as [name] (already made safe by the server), as suits this device.
Future<SavedFile> saveFile(String name, String type, Uint8List bytes) async {
  if (_computer) {
    final downloads = await getDownloadsDirectory().catchError((Object _) => null);
    final place = await getSaveLocation(suggestedName: name, initialDirectory: downloads?.path);
    if (place == null) return (path: null, message: null, canOpen: false);
    await File(place.path).writeAsBytes(bytes, flush: true);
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
  if (_computer) {
    final downloads = await getDownloadsDirectory().catchError((Object _) => null);
    if (count == 1) {
      final file = await load(0);
      final place = await getSaveLocation(suggestedName: file.name, initialDirectory: downloads?.path);
      if (place == null) return null;
      await File(place.path).writeAsBytes(file.bytes, flush: true);
      return 'Saved to ${place.path}';
    }
    final folder = await getDirectoryPath(initialDirectory: downloads?.path, confirmButtonText: 'Save here');
    if (folder == null) return null;
    for (var i = 0; i < count; i++) {
      final file = await load(i);
      await saveUniqueFile(Directory(folder), file.name, file.bytes);
    }
    return 'Saved $count to $folder';
  }
  // A phone: written to a temporary file first, which the phone's own code copies into its photos.
  final temporary = Directory('${(await getTemporaryDirectory()).path}/saving');
  await temporary.create(recursive: true);
  for (var i = 0; i < count; i++) {
    final file = await load(i);
    final kept = File('${temporary.path}/${file.name}');
    await kept.writeAsBytes(file.bytes, flush: true);
    try {
      final args = {'path': kept.path, 'name': file.name, 'type': file.type};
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
    } finally {
      await kept.delete().catchError((Object _) => kept);
    }
  }
  final what = count == 1 ? 'Saved' : 'Saved $count';
  return Platform.isIOS ? '$what to Photos' : '$what to your gallery';
}

/// Reserve atomically so concurrent downloads cannot truncate one another.
/// Keep a byte budget even for names from older servers and encrypted DMs.
Future<File> saveUniqueFile(Directory folder, String name, Uint8List bytes) async {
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
      return await file.writeAsBytes(bytes, flush: true);
    } catch (_) {
      await file.delete().catchError((Object _) => file);
      rethrow;
    }
  }
}
