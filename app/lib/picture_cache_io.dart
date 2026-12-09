import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

/// How much is kept: past this, the pictures used longest ago go when the app starts.
const _keepBytes = 150 << 20;

Future<Directory?>? _folder;
var _writes = 0;

Future<Directory?> _open() => _folder ??= () async {
  try {
    final folder = Directory('${(await getApplicationCacheDirectory()).path}${Platform.pathSeparator}pictures');
    await folder.create(recursive: true);
    _tidy(folder); // (not waited for)
    return folder;
  } catch (_) {
    return null;
  }
}();

/// Forgets the pictures used longest ago once there are more than [_keepBytes].
Future<void> _tidy(Directory folder) async {
  try {
    final files = <(File, FileStat)>[];
    await for (final entry in folder.list()) {
      if (entry is File) files.add((entry, await entry.stat()));
    }
    var total = files.fold(0, (sum, f) => sum + f.$2.size);
    if (total <= _keepBytes) return;
    files.sort((a, b) => a.$2.modified.compareTo(b.$2.modified));
    for (final (file, stat) in files) {
      if (total <= _keepBytes) break;
      total -= stat.size;
      await file.delete().catchError((Object _) => file);
    }
  } catch (_) {}
}

String _name(String server, String key) => sha1.convert(utf8.encode('$server\n$key')).toString();

/// A picture kept for [key] on [server]: (its bytes, the version it was kept with).
Future<(Uint8List, String?)?> cachedPicture(String server, String key) async {
  try {
    final folder = await _open();
    if (folder == null) return null;
    final file = File('${folder.path}${Platform.pathSeparator}${_name(server, key)}');
    final bytes = await file.readAsBytes();
    // The first line is its version (empty without).
    final end = bytes.indexOf(10);
    if (end < 0 || end + 1 >= bytes.length) return null;
    final version = utf8.decode(bytes.sublist(0, end));
    // Touched, so it counts as just used when tidying.
    file.setLastModified(DateTime.now()).catchError((Object _) {});
    return (Uint8List.sublistView(bytes, end + 1), version.isEmpty ? null : version);
  } catch (_) {
    return null;
  }
}

Future<void> cachePicture(String server, String key, Uint8List bytes, {String? version}) async {
  try {
    final folder = await _open();
    if (folder == null) return;
    final name = _name(server, key);
    // Written to a new file, then moved over the old one, so a half-written picture is never read.
    final part = File('${folder.path}${Platform.pathSeparator}$name.${_writes++}.part');
    final head = utf8.encode('${(version ?? '').replaceAll('\n', '')}\n');
    await part.writeAsBytes(Uint8List(head.length + bytes.length)
      ..setRange(0, head.length, head)
      ..setRange(head.length, head.length + bytes.length, bytes));
    await part.rename('${folder.path}${Platform.pathSeparator}$name');
  } catch (_) {}
}

Future<void> uncachePicture(String server, String key) async {
  try {
    final folder = await _open();
    if (folder == null) return;
    final file = File('${folder.path}${Platform.pathSeparator}${_name(server, key)}');
    if (await file.exists()) await file.delete();
  } catch (_) {}
}
