import 'dart:typed_data';

import 'native.dart' if (dart.library.js_interop) 'web.dart' as bridge;

bool get coreAvailable => bridge.available;

// Order is part of the v1 ABI in native/core/mod.rs. Null selects the
// existing Dart implementation, including in unsupported development builds.
enum CoreOp {
  picture,
  video,
  inline,
  waveform,
  evict,
  page,
  unread,
  poll,
  stream,
  folders,
  refresh,
  trim,
  loss,
  bounds,
  blocks,
  delivered,
  gifIndices,
  gifResize,
  bgra,
  fontRanks,
  gifComposite,
  gifLzw,
  searchFilters;

  Uint32List? bytes(Uint8List input) => bridge.run(index + 2, input);
  Uint32List? numbers(List<num> input) {
    if (!coreAvailable) return null;
    if (input is Float64List) return bytes(Uint8List.sublistView(input));
    final values = Float64List(input.length);
    for (var i = 0; i < input.length; i++) {
      final value = input[i];
      if (value is int && value.abs() > 9007199254740991) return null;
      values[i] = value.toDouble();
    }
    return bytes(Uint8List.view(values.buffer));
  }
}

/// Snapshot the cache before removing entries. Pinned entries have size -1.
/// The fast path doesn't allocate or cross the bridge when within budget.
List<String> evictionKeys<T extends Object>(
  Map<String, T> cache,
  int total,
  int maxCount,
  int maxBytes,
  int Function(String, T) size,
) {
  if (cache.length <= maxCount && total <= maxBytes) return const [];
  final keys = cache.keys.toList();
  final sizes = [for (final key in keys) size(key, cache[key]!)];
  final remove = CoreOp.trim.numbers([maxCount, maxBytes, total, ...sizes]);
  if (remove != null) return [for (final i in remove) keys[i]];
  final out = <String>[];
  for (var i = 0; i < keys.length; i++) {
    if (keys.length - out.length <= maxCount && total <= maxBytes) break;
    if (sizes[i] < 0) continue;
    total -= sizes[i];
    out.add(keys[i]);
  }
  return out;
}
