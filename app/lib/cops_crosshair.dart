// Critical Ops crosshair codes (Settings > Crosshair > Copy code in the game), for /crosshair and for any message
// that is only such a code: the chat draws the crosshair.
//
// A code is a number written in base 62 (0-9, A-Z, a-z), whose bytes are raw deflate, which inflates to MessagePack:
// [[about 30 settings...], [hit marker: on, seconds, ?, colour, headshot colour]]. Colours are 0xRRGGBBAA.
// Critical Force doesn't publish what each setting is: [CopsCrosshair.fromSettings] says which is which, as found by
// changing one setting at a time in the game.
import 'dart:typed_data';

import 'package:archive/archive.dart' show Inflate;

/// A decoded crosshair: the game's slider values (as Settings > Crosshair shows them) and its colours.
class CopsCrosshair {
  const CopsCrosshair({
    required this.size,
    required this.arms,
    required this.gap,
    required this.length,
    required this.thickness,
    required this.outline,
    required this.dot,
    required this.roundDot,
    required this.dotSize,
    required this.dotOutline,
    required this.color,
    required this.outlineColor,
    required this.dotColor,
    required this.dotOutlineColor,
    required this.settings,
  });

  /// Crosshair size (0.27 is 27%): every length below is multiplied by it.
  final double size;
  final bool arms, dot, roundDot;
  final double gap, length, thickness, outline, dotSize, dotOutline;

  /// 0xAARRGGBB, ready for Flutter's Color.
  final int color, outlineColor, dotColor, dotOutlineColor;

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

  /// The crosshair from the game's list of settings. Worked out by changing one slider at a time in the game
  /// (1.90): 4 crosshair size, 5 arms on, 6 gap (between two facing arms, not from the centre), 7 length,
  /// 8 thickness, 9 arms' outline, 10 dot on, 11 dot type (false: square, true: round), 12 dot size, 13 dot's outline, 22 custom colour on, then colours as 0xRRGGBBAA
  /// (the last byte is the opacity slider; some slots empty): 23 arms, 25 arms' outline, 27 dot, 29 dot's outline.
  static CopsCrosshair? fromSettings(List<Object?> s) {
    if (s.length < 24 || s[4] is! num || s[6] is! num || s[7] is! num || s[8] is! num) return null;
    Object? at(int i) => i < s.length ? s[i] : null;
    bool flag(int i) => at(i) == true;
    double number(int i, double most) => at(i) is num ? (at(i) as num).toDouble().clamp(0, most) : 0;
    int colour(int i, int otherwise) => at(i) is int ? _argb(at(i) as int) : otherwise;
    const white = 0xFFFFFFFF, black = 0xFF000000;
    final custom = flag(22);
    return CopsCrosshair(
      size: number(4, 4),
      arms: flag(5),
      gap: number(6, 500),
      length: number(7, 500),
      thickness: number(8, 500),
      outline: number(9, 100),
      dot: flag(10),
      roundDot: flag(11),
      dotSize: number(12, 500),
      dotOutline: number(13, 100),
      color: custom ? colour(23, white) : white,
      outlineColor: colour(25, black),
      dotColor: custom ? colour(27, white) : white,
      dotOutlineColor: colour(29, black),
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
