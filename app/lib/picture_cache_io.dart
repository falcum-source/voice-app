import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import 'core/core.dart';

/// How much is kept, and for how long: a picture not shown for [_unusedFor] is deleted, and past the store's limit
/// the ones shown longest ago go too, so the app doesn't grow big on the device. Checked when the app starts and
/// every [_tidyEvery] pictures or [_tidyBytes] kept (a few GIFs can be more than many pictures).
const _unusedFor = Duration(days: 7);
const _tidyEvery = 50;
const _tidyBytes = 16 << 20;

final _session = '$pid.${DateTime.now().microsecondsSinceEpoch}';
var _nextPart = 0;

/// One folder of kept pictures with its own size limit: profile pictures, banners and icons in one, pictures sent
/// in chats in another (bigger, and emptied when you sign out).
class _Store {
  _Store(this.name, this.keepBytes);
  final String name;
  final int keepBytes;

  Future<Directory?>? _folder;
  var _saved = 0;
  var _savedBytes = 0;
  var emptied = 0; // how many times (you signed out)
  Future<void>? _cleanup;
  bool _again = false;

  Future<Directory?> open() => _folder ??= () async {
    try {
      final folder = Directory('${(await getApplicationCacheDirectory()).path}${Platform.pathSeparator}$name');
      await folder.create(recursive: true);
      tidy(folder); // (not waited for)
      return folder;
    } catch (_) {
      return null;
    }
  }();

  // A burst of downloads can cross several thresholds while the first scan is still running.
  // One follow-up pass picks up files saved after the directory listing started.
  Future<void> tidy(Directory folder) {
    _again = true;
    return _cleanup ??= () async {
      try {
        do {
          _again = false;
          await _scan(folder);
        } while (_again);
      } finally {
        _cleanup = null;
      }
    }();
  }

  Future<void> saved(Directory folder, int bytes) async {
    _savedBytes += bytes;
    if (++_saved < _tidyEvery && _savedBytes < _tidyBytes) return;
    _saved = _savedBytes = 0;
    await tidy(folder);
  }

  /// Deletes pictures not shown for a while, half-written ones, and the ones shown longest ago past [keepBytes].
  Future<void> _scan(Directory folder) async {
    try {
      final old = DateTime.now().subtract(_unusedFor);
      final files = <(File, FileStat)>[];
      await for (final entry in folder.list()) {
        if (entry is! File) continue;
        final stat = await entry.stat();
        // Recent temporary files may still be open, including in another app window.
        if (entry.path.endsWith('.part') && !stat.modified.isBefore(old)) continue;
        if (stat.modified.isBefore(old)) {
          await entry.delete().catchError((Object _) => entry);
        } else {
          files.add((entry, stat));
        }
      }
      var total = files.fold(0, (sum, f) => sum + f.$2.size);
      if (total <= keepBytes) return;
      final evict = CoreOp.evict.numbers([
        keepBytes,
        for (final (_, stat) in files) ...[stat.modified.microsecondsSinceEpoch, stat.size],
      ]);
      if (evict != null) {
        for (final index in evict) {
          final file = files[index].$1;
          await file.delete().catchError((Object _) => file);
        }
        return;
      }
      files.sort((a, b) => a.$2.modified.compareTo(b.$2.modified));
      for (final (file, stat) in files) {
        if (total <= keepBytes) break;
        total -= stat.size;
        await file.delete().catchError((Object _) => file);
      }
    } catch (_) {}
  }
}

final _pictures = _Store('pictures', 40 << 20);
// Pictures sent in chats: more room on a computer than on a phone.
final _chat = _Store('chat-pictures', (Platform.isAndroid || Platform.isIOS ? 80 : 150) << 20);

_Store _store(bool chat) => chat ? _chat : _pictures;

String _name(String server, String key) => sha1.convert(utf8.encode('$server\n$key')).toString();

/// A picture kept for [key] on [server]: (its bytes, the version it was kept with).
/// [chat]: from the store for pictures sent in chats.
Future<(Uint8List, String?)?> cachedPicture(String server, String key, {bool chat = false}) async {
  try {
    final folder = await _store(chat).open();
    if (folder == null) return null;
    final file = File('${folder.path}${Platform.pathSeparator}${_name(server, key)}');
    final bytes = await file.readAsBytes();
    // The first line is its version (empty without).
    final end = bytes.indexOf(10);
    if (end < 0 || end + 1 >= bytes.length) return null;
    final version = utf8.decoder.convert(bytes, 0, end);
    // Touched, so it counts as just used when tidying.
    file.setLastModified(DateTime.now()).catchError((Object _) {});
    return (Uint8List.sublistView(bytes, end + 1), version.isEmpty ? null : version);
  } catch (_) {
    return null;
  }
}

Future<void> cachePicture(String server, String key, Uint8List bytes, {String? version, bool chat = false}) async {
  try {
    final store = _store(chat), emptied = store.emptied;
    final folder = await store.open();
    if (folder == null) return;
    final name = _name(server, key);
    // Written to a new file, then moved over the old one, so a half-written picture is never read.
    final part = File('${folder.path}${Platform.pathSeparator}$name.${_nextPart++}.$_session.part');
    final head = utf8.encode('${(version ?? '').replaceAll('\n', '')}\n');
    try {
      // Write the header separately so a large GIF doesn't need a second full-size buffer.
      final file = await part.open(mode: FileMode.write);
      try {
        await file.writeFrom(head);
        await file.writeFrom(bytes);
      } finally {
        await file.close();
      }
      final kept = await part.rename('${folder.path}${Platform.pathSeparator}$name');
      if (store.emptied != emptied) return await _gone(kept); // signed out while it was written
    } on FileSystemException {
      await part.delete().catchError((Object _) => part);
      return;
    }
    await store.saved(folder, bytes.length);
  } catch (_) {}
}

Future<void> _gone(File file) async {
  if (await file.exists()) await file.delete();
}

Future<void> uncachePicture(String server, String key, {bool chat = false}) async {
  try {
    final folder = await _store(chat).open();
    if (folder == null) return;
    await _gone(File('${folder.path}${Platform.pathSeparator}${_name(server, key)}'));
  } catch (_) {}
}

/// Deletes every picture kept from chats (you signed out: the next person here mustn't find them).
Future<void> clearChatPictures() async {
  _chat.emptied++;
  try {
    final folder = await _chat.open();
    if (folder == null) return;
    await for (final entry in folder.list()) {
      if (entry is File) await entry.delete().catchError((Object _) => entry);
    }
  } catch (_) {}
}
