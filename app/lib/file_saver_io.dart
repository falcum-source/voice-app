import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

/// What came of saving a file: where it went (null when you cancelled), and what to tell you.
typedef SavedFile = ({String? path, String? message, bool canOpen});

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
    final file = File('${folder.path}/$name');
    await file.writeAsBytes(bytes, flush: true);
    final opened = await _files
        .invokeMethod<bool>('open', {'path': file.path, 'type': type})
        .catchError((Object _) => false);
    final message = opened == true ? null : 'No app on this phone opens this kind of file.';
    return (path: file.path, message: message, canOpen: false);
  }
  // iPhone and iPad: the app's own folder, which the Files app shows (UIFileSharingEnabled in Info.plist).
  final folder = await getApplicationDocumentsDirectory();
  final file = File('${folder.path}/$name');
  await file.writeAsBytes(bytes, flush: true);
  const where = 'Saved. Find it in the Files app, under On My iPhone › Destinova.';
  return (path: file.path, message: where, canOpen: false);
}

/// Opens a file saved on a computer, with whatever opens files of its kind there.
Future<void> openSavedFile(String path) async {
  await launchUrl(Uri.file(path));
}
