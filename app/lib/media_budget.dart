import 'dart:typed_data';

/// Split 10 decimal MB between encoded downloads and Flutter's reusable
/// decoded images. These are cache limits. They exclude live images, codec
/// buffers, player sources, graphics surfaces and the rest of the process.
const decodedImageBytes = 4000000;
const downloadBytes = 10000000 - decodedImageBytes;
final retainedMedia = MediaBudget(downloadBytes);

class MediaBudget {
  MediaBudget(int limit) : assert(limit >= 0), _limit = limit;
  int _limit;
  int get limit => _limit;

  void resize(int limit) {
    if (limit < 0) throw ArgumentError.value(limit, 'limit');
    _limit = limit;
    _trim();
  }

  final _entries = <(Object, Object), ({int size, void Function() discard})>{};

  int _bytes = 0;
  int get bytes => _bytes;

  /// Call only after a download has settled. The owner checks that it is still
  /// the current request. A view may hold a much larger buffer than its length.
  void keep(Object owner, Object id, Uint8List data, void Function() discard) =>
      keepBytes(owner, id, data.buffer.lengthInBytes, discard);

  /// Browser object URLs hold a separate blob after the Dart buffer is gone.
  void keepBytes(Object owner, Object id, int size, void Function() discard) {
    if (size < 0) throw ArgumentError.value(size, 'size');
    final key = (owner, id);
    _bytes -= _entries.remove(key)?.size ?? 0;
    if (size > limit) {
      // Return the file to the caller without flushing every other download.
      discard();
      return;
    }
    _entries[key] = (size: size, discard: discard);
    _bytes += size;
    _trim();
  }

  void _trim() {
    while (_bytes > limit) {
      final oldest = _entries.remove(_entries.keys.first)!;
      _bytes -= oldest.size;
      oldest.discard();
    }
  }

  void touch(Object owner, Object id) {
    final key = (owner, id);
    final entry = _entries.remove(key);
    if (entry != null) _entries[key] = entry;
  }

  void remove(Object owner, Object id) {
    _bytes -= _entries.remove((owner, id))?.size ?? 0;
  }

  void clear(Object owner) {
    _entries.removeWhere((key, entry) {
      if (!identical(key.$1, owner)) return false;
      _bytes -= entry.size;
      return true;
    });
  }
}
