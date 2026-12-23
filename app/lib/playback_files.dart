import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

/// Keep the next session out of a playback directory until the old files are
/// gone. Wait only for active file operations, never an app download callback.
class PlaybackFiles {
  PlaybackFiles(this.folder, this.generated);
  final Future<Directory> Function() folder;
  final RegExp generated;

  int _session = 0;
  int get session => _session;
  final _active = <Future<void>>{};
  Future<void>? _clearing;

  Future<T?> access<T>(int session, Future<T?> Function() work) async {
    if (_clearing != null) await _clearing;
    if (session != _session) return null;
    final done = Completer<void>();
    _active.add(done.future);
    try {
      final result = await work();
      return session == _session ? result : null;
    } finally {
      _active.remove(done.future);
      done.complete();
    }
  }

  Future<void> clear() {
    _session++;
    final previous = _clearing;
    if (previous != null) return previous;
    return _clearing = _removeFiles().whenComplete(() => _clearing = null);
  }

  Future<void> _removeFiles() async {
    try {
      await Future.wait(_active.toList());
      final directory = await folder();
      if (await FileSystemEntity.isLink(directory.path)) return;
      await for (final entry in directory.list(followLinks: false)) {
        if (entry is! File || !generated.hasMatch(entry.uri.pathSegments.last)) continue;
        await entry.delete().catchError((Object _) => entry);
      }
    } catch (_) {
      // The OS may already have reclaimed the temporary folder.
    }
  }
}

/// Writes [bytes] a part at a time: in one go a big video is first copied whole in memory, while the screen waits.
Future<File> writeInParts(File file, Uint8List bytes, {bool flush = false}) async {
  if (bytes.length <= _part) return file.writeAsBytes(bytes, flush: flush);
  final out = await file.open(mode: FileMode.write);
  try {
    for (var at = 0; at < bytes.length; at += _part) {
      // A view of each part: given a range of [bytes], dart:io would still copy all of it, every time.
      await out.writeFrom(Uint8List.sublistView(bytes, at, math.min(at + _part, bytes.length)));
    }
    if (flush) await out.flush();
  } finally {
    await out.close();
  }
  return file;
}

/// Copies [from] into [to] a part at a time. Not File.copy: on Windows a copy of a read-only file is read-only too, so it
/// could never be deleted, and it has another name until it's whole, by which nothing finds it if the app is closed then.
Future<void> copyInParts(File from, File to) async {
  final input = await from.open();
  try {
    final out = await to.open(mode: FileMode.write);
    try {
      final part = Uint8List(_part);
      for (var got = await input.readInto(part); got > 0; got = await input.readInto(part)) {
        await out.writeFrom(Uint8List.sublistView(part, 0, got));
      }
    } finally {
      await out.close();
    }
  } finally {
    await input.close();
  }
}

const _part = 1 << 20;
