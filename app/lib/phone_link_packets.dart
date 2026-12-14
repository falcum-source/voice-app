import 'dart:math' show min, max;
import 'dart:typed_data';

/// Frames arriving over either phone transport. Socket chunks are owned by
/// the reader and must not be modified after delivery.
class LinkPackets {
  LinkPackets(this._emit);
  final void Function(int, Uint8List) _emit;
  final _header = Uint8List(5);
  late final _fields = ByteData.sublistView(_header);
  int _headerBytes = 0;
  int _length = 0;
  Uint8List? _body;
  int _filled = 0;

  /// False ends the connection on an invalid length.
  bool add(Uint8List data) {
    var at = 0;
    while (at < data.length) {
      if (_headerBytes < 5) {
        final n = min(5 - _headerBytes, data.length - at);
        _header.setRange(_headerBytes, _headerBytes + n, data, at);
        _headerBytes += n;
        at += n;
        if (_headerBytes < 5) break;
        _length = _fields.getUint32(1);
        if (_length > 16 * 1024 * 1024) return false;
        if (at == data.length && _length != 0) break;
      }

      final n = min(_length - _filled, data.length - at);
      final Uint8List message;
      if (_filled == 0 && n == _length) {
        // A small sound packet shouldn't keep a whole picture alive.
        message = n * 2 >= data.buffer.lengthInBytes
            ? Uint8List.sublistView(data, at, at + n)
            : data.sublist(at, at + n);
      } else {
        // Assemble directly in the delivered buffer. Grow unusually large
        // packets in stages so a truncated header can't reserve 16 MiB.
        final end = _filled + n;
        var body = _body;
        if (body == null || body.length < end) {
          final capacity = min(_length, max(512 * 1024, max(_filled * 2, end)));
          final larger = Uint8List(capacity);
          if (body != null) larger.setRange(0, _filled, body);
          body = _body = larger;
        }
        body.setRange(_filled, end, data, at);
        _filled = end;
        if (end < _length) break;
        message = body;
        _body = null;
        _filled = 0;
      }
      at += n;
      _headerBytes = 0;
      _emit(_header[0], message);
    }
    return true;
  }
}
