// Critical Ops crosshair codes (Settings > Crosshair > Copy code in the game), for /crosshair and for any message
// that is only such a code: the chat draws the crosshair.
//
// A code is a number written in base 62 (0-9, A-Z, a-z), whose bytes are raw deflate, which inflates to MessagePack:
// [[31 settings...], [hit marker: on, seconds, ?, colour, headshot colour]]. Colours are 0xRRGGBBAA.
// Critical Force doesn't publish what each setting is: the places below were worked out from shared codes, and
// [CopsCrosshair.fromSettings] is the only place that says which is which.
import 'dart:typed_data';

import 'package:archive/archive.dart' show Inflate;

/// A decoded crosshair, in the game's own units (about a screen pixel each).
class CopsCrosshair {
  const CopsCrosshair({
    required this.color,
    required this.outlineColor,
    required this.dotColor,
    required this.dotOutlineColor,
    required this.length,
    required this.gap,
    required this.thickness,
    required this.outline,
    required this.outlineOpacity,
    required this.dot,
    required this.dotSize,
    required this.tStyle,
    required this.settings,
  });

  /// 0xAARRGGBB, ready for Flutter's Color.
  final int color, outlineColor, dotColor, dotOutlineColor;
  final double length, gap, thickness, outlineOpacity, dotSize;
  final bool outline, dot, tStyle;

  /// Every setting as the code has it (for working out the rest).
  final List<Object?> settings;

  /// The crosshair in [code], or null if it isn't a Critical Ops crosshair code.
  static CopsCrosshair? parse(String code) {
    final c = code.trim();
    if (_cache.containsKey(c)) return _cache[c];
    CopsCrosshair? found;
    if (looksLikeCode(c)) {
      try {
        final data = _MsgPack(Inflate(_base62(c)).getBytes()).read();
        if (data is List && data.isNotEmpty && data.first is List) {
          found = fromSettings((data.first as List).cast<Object?>());
        }
      } catch (_) {
        // Not a code after all.
      }
    }
    if (_cache.length > 200) _cache.clear();
    return _cache[c] = found;
  }

  static final _cache = <String, CopsCrosshair?>{};

  /// Only letters and digits, and long enough: worth trying to decode.
  static bool looksLikeCode(String text) => _shape.hasMatch(text.trim());
  static final _shape = RegExp(r'^[0-9A-Za-z]{40,600}$');

  /// The crosshair from the game's list of settings.
  static CopsCrosshair? fromSettings(List<Object?> s) {
    if (s.length < 31) return null;
    bool flag(int i) => s[i] == true;
    double number(int i) => s[i] is num ? (s[i] as num).toDouble() : 0;
    int? colour(int i) => s[i] is int ? _argb(s[i] as int) : null;
    final colours = [for (var i = 23; i <= 30; i++) colour(i)];
    if (colours.contains(null)) return null;
    return CopsCrosshair(
      tStyle: flag(1),
      outline: flag(2),
      outlineOpacity: number(4).clamp(0, 1),
      dot: flag(5),
      length: number(7).clamp(0, 200),
      gap: number(8).clamp(-50, 200),
      dotSize: number(13).clamp(0, 50),
      thickness: number(17).clamp(.5, 50),
      color: colours[0]!,
      outlineColor: colours[2]!,
      dotColor: colours[4]!,
      dotOutlineColor: colours[6]!,
      settings: List.unmodifiable(s),
    );
  }

  /// 0xRRGGBBAA to 0xAARRGGBB.
  static int _argb(int rgba) => ((rgba & 0xff) << 24) | ((rgba >> 8) & 0xffffff);
}

/// The bytes of a base-62 number (0-9, A-Z, a-z).
Uint8List _base62(String code) {
  var n = BigInt.zero;
  final base = BigInt.from(62);
  for (final unit in code.codeUnits) {
    final digit = switch (unit) {
      >= 48 && <= 57 => unit - 48,
      >= 65 && <= 90 => unit - 55,
      >= 97 && <= 122 => unit - 61,
      _ => throw const FormatException('not base 62'),
    };
    n = n * base + BigInt.from(digit);
  }
  final bytes = <int>[];
  final byte = BigInt.from(255);
  while (n > BigInt.zero) {
    bytes.add((n & byte).toInt());
    n = n >> 8;
  }
  return Uint8List.fromList(bytes.reversed.toList());
}

/// Just enough MessagePack for a crosshair: numbers, true/false/nil, text, lists and maps.
class _MsgPack {
  _MsgPack(this.bytes) : view = ByteData.sublistView(bytes);
  final Uint8List bytes;
  final ByteData view;
  int at = 0;

  int _u8() => bytes[at++];
  T _take<T>(int size, T Function(int) read) {
    if (at + size > bytes.length) throw const FormatException('short');
    final value = read(at);
    at += size;
    return value;
  }

  List<Object?> _list(int n) {
    if (n > 4096) throw const FormatException('too big');
    return [for (var i = 0; i < n; i++) read()];
  }

  Map<Object?, Object?> _map(int n) {
    if (n > 4096) throw const FormatException('too big');
    return {for (var i = 0; i < n; i++) read(): read()};
  }

  String _text(int n) => String.fromCharCodes(_take(n, (i) => bytes.sublist(i, i + n)));

  Object? read() {
    if (at >= bytes.length) throw const FormatException('short');
    final b = _u8();
    if (b <= 0x7f) return b;
    if (b >= 0xe0) return b - 256;
    if (b & 0xf0 == 0x90) return _list(b & 0x0f);
    if (b & 0xf0 == 0x80) return _map(b & 0x0f);
    if (b & 0xe0 == 0xa0) return _text(b & 0x1f);
    return switch (b) {
      0xc0 => null,
      0xc2 => false,
      0xc3 => true,
      0xca => _take(4, view.getFloat32),
      0xcb => _take(8, view.getFloat64),
      0xcc => _take(1, view.getUint8),
      0xcd => _take(2, view.getUint16),
      0xce => _take(4, view.getUint32),
      0xcf => _take(8, view.getUint64),
      0xd0 => _take(1, view.getInt8),
      0xd1 => _take(2, view.getInt16),
      0xd2 => _take(4, view.getInt32),
      0xd3 => _take(8, view.getInt64),
      0xd9 => _text(_u8()),
      0xda => _text(_take(2, view.getUint16)),
      0xdc => _list(_take(2, view.getUint16)),
      0xdd => _list(_take(4, view.getUint32)),
      0xde => _map(_take(2, view.getUint16)),
      _ => throw const FormatException('unknown'),
    };
  }
}
