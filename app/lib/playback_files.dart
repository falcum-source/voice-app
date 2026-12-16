import 'dart:async';
import 'dart:io';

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
