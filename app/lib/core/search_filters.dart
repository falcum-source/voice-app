import 'dart:typed_data';

import 'core.dart';

/// A panel-local cache of lowercased strings. Weak keys release replaced
/// messages. The Rust filters contain only hashed pairs of UTF-16 units.
class SearchFilters<T extends Object> {
  SearchFilters(this._text);
  final String Function(T) _text;
  final _cached = Expando<_Row>();
  final _prepared = Expando<bool>();
  int _budget = 1 << 20;
  int _remaining = 8192;
  bool _enabled = coreAvailable;

  _Row _row(T item) {
    final original = _text(item);
    final old = _cached[item];
    if (old != null && old.original == original) return old;
    final row = _Row(original, original.toLowerCase());
    if (row.lower.isNotEmpty && row.lower.length <= _budget) {
      _budget -= row.lower.length;
      _cached[item] = row;
    } else {
      _cached[item] = null;
    }
    return row;
  }

  /// Work in small batches while the server is looking up the rest of the
  /// results. A query may run at any point, including before the first batch.
  Future<void> prepare(List<T> items, bool Function() active) async {
    if (!_enabled || items.length < 256 || _remaining == 0 || _prepared[items] == true) return;
    var at = items.length;
    while (at > 0 && _remaining > 0 && _budget > 0) {
      await Future<void>.delayed(Duration.zero);
      if (!active()) return;
      if (at > items.length) at = items.length;
      final rows = <_Row>[];
      var units = 0;
      for (var i = 0; i < 256 && at > 0 && units < 32768 && rows.length < _remaining; i++) {
        final row = _row(items[--at]);
        if (row.bits != null || row.lower.length < 32 || row.lower.length > 65535) continue;
        rows.add(row);
        units += row.lower.length + 1;
      }
      if (rows.isEmpty) continue;
      final input = Uint16List(units);
      var offset = 0;
      for (final row in rows) {
        input[offset++] = row.lower.length;
        input.setAll(offset, row.lower.codeUnits);
        offset += row.lower.length;
      }
      final bits = CoreOp.searchFilters.bytes(Uint8List.sublistView(input));
      if (bits == null || bits.length != rows.length * 8) {
        _enabled = false;
        return;
      }
      for (var i = 0; i < rows.length; i++) {
        rows[i]
          ..bits = bits
          ..offset = i * 8;
      }
      _remaining -= rows.length;
    }
    _prepared[items] = true;
  }

  /// Test a cheap necessary condition before running the exact contains
  /// checks. Hash collisions, surrogate pairs and combining marks are safe.
  bool Function(T) query(List<String> lowerWords) {
    if (lowerWords.isEmpty) return (_) => true;
    final hashes = <int>[];
    for (final word in lowerWords) {
      for (var i = word.length - 1; i > 0 && hashes.length < 6; i--) {
        hashes.add((word.codeUnitAt(i - 1) * 131 + word.codeUnitAt(i)) & 255);
      }
    }
    return (item) {
      final row = _row(item);
      final bits = row.bits;
      if (bits != null) {
        for (final hash in hashes) {
          if (bits[row.offset + (hash >> 5)] & (1 << (hash & 31)) == 0) return false;
        }
      }
      for (final word in lowerWords) {
        if (!row.lower.contains(word)) return false;
      }
      return true;
    };
  }
}

class _Row {
  _Row(this.original, this.lower);
  final String original, lower;
  Uint32List? bits;
  int offset = 0;
}
