import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter/rendering.dart' show RendererBinding;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../visible_timer.dart';
import 'window_active.dart' show windowShown;
import 'cursor_page_stub.dart' if (dart.library.js_interop) 'cursor_page_web.dart';
import 'server_settings.dart' show pickColor;
import 'motion.dart';
import 'picture_pace.dart' show PicturePaceBinding;
import 'steady_starts.dart' show SteadyStarts;
import 'theme.dart' show Appearance, mutedText;
import 'wheel_glide.dart';

part 'cursor_art.dart';

// Pixel-art mouse cursors (Settings → Appearance → Cursor), for the Windows app and the website.
//
// Flutter asks for a cursor by kind ("basic", "click", "text"...) on the flutter/mousecursor channel. With a cursor
// set picked, [_CursorMessenger] catches those asks and shows the set's own picture instead: on Windows with
// Flutter's own custom-cursor calls (createCustomCursor/windows, setCustomCursor/windows), on the website as a CSS
// cursor on the page. Kinds a set has no picture for (none, precise, copy...) still go to the system's cursor. The
// art itself is in tool/cursors/sprites.py (made into cursor_art.dart).

class _Sprite {
  const _Sprite(this.hotX, this.hotY, this.frames, {this.ms = 0, this.seq = const [0]});
  final int hotX, hotY; // the point that clicks, in art pixels
  // Each frame: one letter a pixel ('.' none), coloured by the set's colours. A moving cursor shows its frames in
  // the order [seq], [ms] apart.
  final List<List<String>> frames;
  final int ms;
  final List<int> seq;
}

class _CursorArt {
  const _CursorArt(this.name, this.colors, this.sprites, this.tint);
  final String name;
  final Map<String, int> colors;
  final Map<String, _Sprite> sprites;
  // The letters that follow the colour picked for the set: 0 takes that colour, 1 lighter, -1 darker.
  final Map<String, double> tint;
}

/// Flutter's cursor kinds and the picture each one shows.
const _pictureFor = <String, String>{
  'basic': 'arrow',
  'help': 'arrow',
  'contextMenu': 'arrow',
  'click': 'hand',
  'grab': 'hand',
  // A picture that opens bigger. Windows has no zoom cursor of its own (it showed its plain arrow there, so the
  // set seemed to go away over pictures): the set's hand, as on anything else that can be clicked.
  'zoomIn': 'hand',
  'zoomOut': 'hand',
  'text': 'text',
  'wait': 'wait',
  'progress': 'wait',
  'forbidden': 'no',
  'noDrop': 'no',
  'move': 'move',
  'allScroll': 'move',
  'grabbing': 'move',
  'resizeLeftRight': 'ew',
  'resizeColumn': 'ew',
  'resizeLeft': 'ew',
  'resizeRight': 'ew',
  'resizeUpDown': 'ns',
  'resizeRow': 'ns',
  'resizeUp': 'ns',
  'resizeDown': 'ns',
  'resizeUpLeftDownRight': 'nwse',
  'resizeUpLeft': 'nwse',
  'resizeDownRight': 'nwse',
  'resizeUpRightDownLeft': 'nesw',
  'resizeUpRight': 'nesw',
  'resizeDownLeft': 'nesw',
};

/// The browser's own cursor for each picture, for a browser that won't show a picture.
const _cssFallback = <String, String>{
  'arrow': 'default',
  'hand': 'pointer',
  'text': 'text',
  'wait': 'wait',
  'no': 'not-allowed',
  'move': 'move',
  'ew': 'ew-resize',
  'ns': 'ns-resize',
  'nwse': 'nwse-resize',
  'nesw': 'nesw-resize',
};

/// The cursor sets to pick from: (id, name). 'system' is the computer's own cursor; 'minimal'
/// and 'classic' are drawn, not pixel art (see [_paintDrawn]).
List<(String, String)> get cursorSets => [
  ('system', 'System'),
  ('minimal', 'Minimal'),
  ('classic', 'Classic'),
  for (final MapEntry(:key, :value) in _art.entries) (key, value.name),
];

/// The colours offered for a set (null: the set's own), besides a colour of your own.
const cursorColors = <int?>[null, 0xF48FB1, 0xE5394B, 0xFF9F1C, 0x2FA36B, 0x3B82F6, 0x8B5CF6, 0x2A2A30, 0xF2F2F5];

/// The drawn sets, and their own colours: the minimal one's tip, the classic one's fill.
const _drawnColors = {'minimal': 0x8B6CFF, 'classic': 0x111114};

/// How a cursor moves: its frame for each step, and the time between steps (0: it doesn't move).
(List<int>, int) _timing(String set, String picture) {
  if (_drawnColors.containsKey(set)) {
    return picture == 'wait' ? (const [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11], 75) : (const [0], 0);
  }
  final sprite = _art[set]?.sprites[picture];
  return sprite == null ? (const [0], 0) : (sprite.seq, sprite.ms);
}

/// The cursor set in use, its colour and how big it is. Kept on this device.
class CursorStyle extends ChangeNotifier {
  CursorStyle._();
  static final instance = CursorStyle._();

  /// Whether this app can show its own cursors: the Windows app and the website.
  static bool get available => kIsWeb || defaultTargetPlatform == TargetPlatform.windows;

  String set = 'system';
  bool big = false;
  bool moving = true; // the moving cursors move (a blink, a twinkle, sand running down)
  // The colour picked for each set (0xRRGGBB); a set not in here has its own colours.
  final _colors = <String, int>{};
  SharedPreferences? _prefs;

  static const _codec = StandardMethodCodec();
  static const _channel = 'flutter/mousecursor';

  // The cursor kind Flutter last asked for, to change the cursor at once when the set changes.
  String? _lastKind;
  int _lastDevice = 0;
  // Windows: the cursors already made, by name. The website: the CSS for each cursor, by name.
  final _made = <String>{};
  final _css = <String, List<String>>{};
  final _making = <String>{};

  Future<void> load() async {
    if (!available) return;
    final prefs = _prefs = await SharedPreferences.getInstance();
    set = _known(prefs.getString('appearance.cursor'));
    big = prefs.getBool('appearance.cursorBig') ?? false;
    moving = prefs.getBool('appearance.cursorMoving') ?? true;
    // Windows: a moving cursor only moves while the mouse is over the app (Windows lets an app set the cursor
    // only there), so it stops when the mouse leaves.
    RendererBinding.instance.mouseTracker.addListener(() {
      if (!RendererBinding.instance.mouseTracker.mouseIsConnected) _stopMoving();
    });
    for (final (id, _) in cursorSets) {
      final color = prefs.getInt('appearance.cursorColor.$id');
      if (color != null) _colors[id] = color & 0xFFFFFF;
    }
    _prepare();
  }

  static String _known(String? id) => cursorSets.any((s) => s.$1 == id) ? id! : 'system';

  /// The colour picked for [id] (0xRRGGBB), or null for the set's own.
  int? colorOf(String id) => _colors[id];

  void pick(String id) {
    set = _known(id);
    unawaited(_prefs?.setString('appearance.cursor', set));
    _changed();
  }

  /// Colours the set in use: a colour (0xRRGGBB), or null for its own.
  void setColor(int? color) {
    if (color == null) {
      _colors.remove(set);
      unawaited(_prefs?.remove('appearance.cursorColor.$set'));
    } else {
      _colors[set] = color & 0xFFFFFF;
      unawaited(_prefs?.setInt('appearance.cursorColor.$set', color & 0xFFFFFF));
    }
    _changed();
  }

  void setMoving(bool on) {
    moving = on;
    unawaited(_prefs?.setBool('appearance.cursorMoving', on));
    _stopMoving(); // (the one showing starts again, moving or not)
    _changed();
  }

  void setBig(bool on) {
    big = on;
    unawaited(_prefs?.setBool('appearance.cursorBig', on));
    _changed();
  }

  void _changed() {
    notifyListeners();
    _prepare();
    _refresh();
  }

  /// Shows the cursor for the kind Flutter last asked for again, in the set now in use.
  void _refresh() {
    final kind = _lastKind;
    if (kind == null) return;
    if (_show(kind)) return;
    _send(MethodCall('activateSystemCursor', {'device': _lastDevice, 'kind': kind}));
  }

  /// How many screen pixels an art pixel takes: 2 on a screen at 100% (a 34-pixel cursor, about the size of
  /// Windows' own), more on screens scaled up, and half as much again when [big].
  int get _scale {
    final views = WidgetsBinding.instance.platformDispatcher.views;
    final ratio = views.isEmpty ? 1.0 : views.first.devicePixelRatio;
    return kIsWeb ? (big ? 3 : 2) : (2 * ratio * (big ? 1.5 : 1) + .25).floor().clamp(1, 8);
  }

  String _name(String set, String picture, int scale, [int frame = 0]) =>
      'destinova-$set-${_colors[set]?.toRadixString(16) ?? 'own'}-$picture-$scale-$frame';

  /// Makes the set's cursors ahead, so they show at once.
  void _prepare() {
    if (set == 'system' || _messenger == null) return;
    final scale = _scale;
    for (final picture in _cssFallback.keys) {
      unawaited(_make(set, picture, scale));
    }
  }

  Future<void> _make(String set, String picture, int scale) async {
    for (final frame in _timing(set, picture).$1.toSet()) {
      await _makeFrame(set, picture, scale, frame);
    }
  }

  Future<void> _makeFrame(String set, String picture, int scale, int frame) async {
    final name = _name(set, picture, scale, frame);
    if (_made.contains(name) || !_making.add(name)) return;
    try {
      final one = await _cursorPixels(set, picture, _colors[set], scale, frame);
      if (one == null) return;
      final (rgba, size, x, y) = one;
      if (kIsWeb) {
        final two = (await _cursorPixels(set, picture, _colors[set], scale * 2, frame))!;
        final png1 = await _png(rgba, size), png2 = await _png(two.$1, two.$2);
        final fallback = _cssFallback[picture]!;
        _css[name] = [
          'url("$png1") $x $y, $fallback',
          '-webkit-image-set(url("$png1") 1x, url("$png2") 2x) $x $y, $fallback',
          'image-set(url("$png1") 1x, url("$png2") 2x) $x $y, $fallback',
        ];
      } else {
        // Windows takes the pixels as BGRA, and pure black as see-through: nothing drawn may be pure black.
        for (var i = 0; i < rgba.length; i += 4) {
          final r = rgba[i];
          rgba[i] = rgba[i + 2];
          rgba[i + 2] = r;
          if (rgba[i + 3] != 0 && rgba[i] == 0 && rgba[i + 1] == 0 && rgba[i + 2] == 0) rgba[i + 1] = 1;
        }
        await _send(MethodCall('createCustomCursor/windows', {
          'name': name,
          'buffer': rgba,
          'width': size,
          'height': size,
          'hotX': x.toDouble(),
          'hotY': y.toDouble(),
        }));
      }
      _made.add(name);
      // The cursor showing now may be this one.
      if (frame == 0 && this.set == set && _lastKind != null && _pictureFor[_lastKind] == picture) _refresh();
    } catch (e) {
      debugPrint('Cursor $name: $e');
    } finally {
      _making.remove(name);
    }
  }

  static Future<String> _png(Uint8List rgba, int size) async {
    final done = Completer<ui.Image>();
    ui.decodeImageFromPixels(rgba, size, size, ui.PixelFormat.rgba8888, done.complete);
    final image = await done.future;
    try {
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      return 'data:image/png;base64,${base64Encode(png!.buffer.asUint8List())}';
    } finally {
      image.dispose();
    }
  }

  /// Shows the set's picture for a cursor [kind]. False if the system's cursor should show instead (no set, no
  /// picture for that kind, or not made yet).
  bool _show(String kind) {
    final picture = _pictureFor[kind];
    if (set == 'system' || picture == null) {
      _stopMoving();
      return false;
    }
    final scale = _scale;
    if (!_made.contains(_name(set, picture, scale))) {
      _stopMoving();
      unawaited(_make(set, picture, scale));
      return false;
    }
    final (seq, ms) = _timing(set, picture);
    final key = '$set/$picture/$scale/${_colors[set]}';
    if (key != _movingKey) {
      _stopMoving();
      _step = 0;
      _shownFrame = -1;
      _setFrame(set, picture, scale, seq[0]);
      if (moving && ms > 0 && seq.length > 1) {
        _movingKey = key;
        _mover = Timer.periodic(Duration(milliseconds: ms), (_) {
          _step = (_step + 1) % seq.length;
          _setFrame(set, picture, scale, seq[_step]);
        });
      }
    } else {
      _setFrame(set, picture, scale, seq[_step % seq.length], again: true);
    }
    return true;
  }

  // The moving cursor showing now, if any.
  Timer? _mover;
  String? _movingKey;
  int _step = 0, _shownFrame = -1;

  void _stopMoving() {
    _mover?.cancel();
    _mover = null;
    _movingKey = null;
  }

  void _setFrame(String set, String picture, int scale, int frame, {bool again = false}) {
    if (frame == _shownFrame && !again) return;
    final name = _name(set, picture, scale, frame);
    if (!_made.contains(name)) return; // (still being made: the frame before stays a moment longer)
    _shownFrame = frame;
    if (kIsWeb) {
      setPageCursor(_css[name]!);
    } else {
      unawaited(_send(MethodCall('setCustomCursor/windows', {'name': name})).catchError((_) => null));
    }
  }

  Future<ByteData?> _send(MethodCall call) =>
      _messenger?.inner.send(_channel, _codec.encodeMethodCall(call)) ?? Future.value();

  /// Answers Flutter's ask for a cursor when the set shows its own; null to let the ask through.
  Future<ByteData?>? _intercept(ByteData message) {
    final MethodCall call;
    try {
      call = _codec.decodeMethodCall(message);
    } catch (_) {
      return null;
    }
    if (call.method != 'activateSystemCursor') return null;
    final args = call.arguments;
    if (args is! Map || args['kind'] is! String) return null;
    _lastKind = args['kind'] as String;
    if (args['device'] is int) _lastDevice = args['device'] as int;
    if (!_show(_lastKind!)) return null;
    return Future.value(_codec.encodeSuccessEnvelope(null));
  }
}

/// A pixel-art set's colours, with the tint letters in [color] (0xRRGGBB; null for the set's own).
Map<String, int> _palette(_CursorArt art, int? color) {
  if (color == null) return art.colors;
  final base = HSLColor.fromColor(Color(0xFF000000 | color));
  return {
    ...art.colors,
    for (final MapEntry(key: letter, value: level) in art.tint.entries)
      if (art.colors.containsKey(letter)) letter: _shade(base, level),
  };
}

/// [base] made lighter (level up to 1) or darker (down to -1).
int _shade(HSLColor base, double level) {
  final l = level >= 0 ? base.lightness + (1 - base.lightness) * .45 * level : base.lightness * (1 + .45 * level);
  return base.withLightness(l.clamp(0, 1)).toColor().toARGB32();
}

/// One cursor's pixels: straight RGBA, its side in pixels, and the point that clicks. Null if the set has no such
/// picture.
Future<(Uint8List, int, int, int)?> _cursorPixels(String set, String picture, int? color, int scale, int frame) async {
  if (_drawnColors.containsKey(set)) {
    final size = _side * scale;
    final recorder = ui.PictureRecorder();
    _paintDrawn(set, Canvas(recorder), picture, scale.toDouble(), Color(0xFF000000 | (color ?? _drawnColors[set]!)), frame / 12);
    final image = await recorder.endRecording().toImage(size, size);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
      final (hx, hy) = _drawnHot[picture] ?? (8.5, 8.5);
      return (data!.buffer.asUint8List(), size, (hx * scale).round(), (hy * scale).round());
    } finally {
      image.dispose();
    }
  }
  final art = _art[set], sprite = art?.sprites[picture];
  if (art == null || sprite == null) return null;
  final colors = _palette(art, color);
  final rows = sprite.frames[frame];
  final side = rows.length, size = side * scale;
  final out = Uint8List(size * size * 4);
  for (var y = 0; y < size; y++) {
    final row = rows[y ~/ scale];
    for (var x = 0; x < size; x++) {
      final c = colors[row[x ~/ scale]];
      if (c == null) continue;
      final i = (y * size + x) * 4;
      out[i] = (c >> 16) & 0xFF;
      out[i + 1] = (c >> 8) & 0xFF;
      out[i + 2] = c & 0xFF;
      out[i + 3] = 0xFF;
    }
  }
  return (out, size, sprite.hotX * scale + scale ~/ 2, sprite.hotY * scale + scale ~/ 2);
}

// ---------- the drawn sets, on a 17-unit square ----------

/// One cursor of a drawn set, [phase] (0 to 1) of the way round its movement.
void _paintDrawn(String set, Canvas canvas, String picture, double u, Color tint, double phase) =>
    set == 'classic' ? _paintClassic(canvas, picture, u, tint, phase) : _paintMinimal(canvas, picture, u, tint, phase);

// The minimal set: dark with a white edge and a touch of colour.

const _side = 17;
const _drawnHot = <String, (double, double)>{'arrow': (2.5, 2), 'hand': (6.8, 1.5)};
const _ink = Color(0xFF141418);
const _edge = Color(0xFFFFFFFF);

void _paintMinimal(Canvas canvas, String picture, double u, Color tint, double phase) {
  Paint stroke(Color color, double width) => Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = width * u
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;
  final fill = Paint()..color = _ink;
  Offset p(double x, double y) => Offset(x * u, y * u);
  Path lines(List<List<(double, double)>> parts) {
    final path = Path();
    for (final part in parts) {
      path.moveTo(part.first.$1 * u, part.first.$2 * u);
      for (final (x, y) in part.skip(1)) {
        path.lineTo(x * u, y * u);
      }
    }
    return path;
  }

  // White lines with a dark edge (for shapes made of lines), and a coloured dot in the middle.
  void outlined(Path path, {double width = 1.6}) {
    canvas.drawPath(path, stroke(_ink, width + 1.8));
    canvas.drawPath(path, stroke(_edge, width));
  }

  void dot() {
    canvas.drawCircle(p(8.5, 8.5), 2.1 * u, fill);
    canvas.drawCircle(p(8.5, 8.5), 1.3 * u, Paint()..color = tint);
  }

  switch (picture) {
    case 'arrow':
      final arrow = lines([
        [(2.5, 2), (2.5, 14.5), (6, 11.2), (11.3, 11.2)],
      ])..close();
      canvas.drawPath(arrow, stroke(_edge, 2.4));
      canvas.drawPath(lines([[(2.5, 10.2), (2.5, 14.5), (5.2, 12)]]), stroke(tint, 2.4));
      canvas.drawPath(arrow, fill);
    case 'hand':
      final hand = Path.combine(
        PathOperation.union,
        Path()..addRRect(RRect.fromLTRBR(5.2 * u, 1.5 * u, 8.4 * u, 11 * u, Radius.circular(1.6 * u))),
        Path.combine(
          PathOperation.union,
          Path()..addRRect(RRect.fromLTRBR(4.2 * u, 7.2 * u, 13.4 * u, 15.2 * u, Radius.circular(2.4 * u))),
          Path()..addRRect(RRect.fromLTRBR(2 * u, 8.6 * u, 5.4 * u, 13 * u, Radius.circular(1.6 * u))),
        ),
      );
      canvas.drawPath(hand, stroke(_edge, 2.4));
      canvas.drawLine(p(5.6, 15.4), p(12, 15.4), stroke(tint, 2.4));
      canvas.drawPath(hand, fill);
      canvas.drawPath(lines([[(9.6, 7.6), (9.6, 9.4)], [(11.6, 7.8), (11.6, 9.4)]]), stroke(_edge, .9));
    case 'text':
      outlined(lines([[(6.4, 2.5), (10.6, 2.5)], [(8.5, 2.5), (8.5, 14.5)], [(6.4, 14.5), (10.6, 14.5)]]), width: 1.4);
    case 'wait':
      final ring = Rect.fromCircle(center: p(8.5, 8.5), radius: 5 * u);
      canvas.drawCircle(p(8.5, 8.5), 5 * u, stroke(_ink, 4.2));
      canvas.drawCircle(p(8.5, 8.5), 5 * u, stroke(_edge.withValues(alpha: .35), 2.4));
      canvas.drawArc(ring, -1.57 + phase * 6.283, 4.4, false, stroke(tint, 2.4));
    case 'no':
      const red = Color(0xFFF0475A);
      final ring = Path()..addOval(Rect.fromCircle(center: p(8.5, 8.5), radius: 5.2 * u));
      final slash = lines([[(4.8, 4.8), (12.2, 12.2)]]);
      for (final (color, width) in [(_ink, 4.2), (red, 2.2)]) {
        canvas.drawPath(ring, stroke(color, width));
        canvas.drawPath(slash, stroke(color, width));
      }
    case 'move':
      outlined(lines([
        [(6.5, 4.5), (8.5, 2.5), (10.5, 4.5)],
        [(6.5, 12.5), (8.5, 14.5), (10.5, 12.5)],
        [(4.5, 6.5), (2.5, 8.5), (4.5, 10.5)],
        [(12.5, 6.5), (14.5, 8.5), (12.5, 10.5)],
      ]));
      dot();
    case 'ew':
      outlined(lines([
        [(5.5, 5.5), (2.5, 8.5), (5.5, 11.5)],
        [(11.5, 5.5), (14.5, 8.5), (11.5, 11.5)],
      ]));
      dot();
    case 'ns':
      outlined(lines([
        [(5.5, 5.5), (8.5, 2.5), (11.5, 5.5)],
        [(5.5, 11.5), (8.5, 14.5), (11.5, 11.5)],
      ]));
      dot();
    case 'nwse':
      outlined(lines([
        [(3, 7.5), (3, 3), (7.5, 3)],
        [(14, 9.5), (14, 14), (9.5, 14)],
      ]));
      dot();
    case 'nesw':
      outlined(lines([
        [(9.5, 3), (14, 3), (14, 7.5)],
        [(3, 9.5), (3, 14), (7.5, 14)],
      ]));
      dot();
  }
}


// The classic set: a solid arrow with a thick white edge and a soft shadow, black or any colour (a light colour gets
// a dark edge).
void _paintClassic(Canvas canvas, String picture, double u, Color color, double phase) {
  final edge = color.computeLuminance() > .6 ? const Color(0xFF141418) : const Color(0xFFFFFFFF);
  Path poly(List<(double, double)> points) => Path()..addPolygon([for (final (x, y) in points) Offset(x, y)], true);
  Path turned(Path path, double angle, [double size = 1]) => path.transform(
    (Matrix4.identity()
          ..translateByDouble(8.5, 8.5, 0, 1)
          ..rotateZ(angle)
          ..scaleByDouble(size, size, 1, 1)
          ..translateByDouble(-8.5, -8.5, 0, 1))
        .storage,
  );
  Paint line(Color c, double width) => Paint()
    ..color = c
    ..style = PaintingStyle.stroke
    ..strokeWidth = width * u
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;
  final shadow = MaskFilter.blur(BlurStyle.normal, .9 * u);
  final toScreen = Matrix4.diagonal3Values(u, u, 1).storage;

  // A filled shape: its shadow, its edge, then the shape.
  void solid(Path shape) {
    final path = shape.transform(toScreen);
    final dropped = path.shift(Offset(.5 * u, .9 * u));
    canvas.drawPath(dropped, Paint()..color = const Color(0x70000000)..maskFilter = shadow);
    canvas.drawPath(dropped, line(const Color(0x70000000), 2.4)..maskFilter = shadow);
    canvas.drawPath(path, line(edge, 2.4));
    canvas.drawPath(path, Paint()..color = color);
  }

  // A shape made of lines, [width] thick.
  void lines(Path shape, double width) {
    final path = shape.transform(toScreen);
    canvas.drawPath(path.shift(Offset(.5 * u, .9 * u)), line(const Color(0x70000000), width + 2.4)..maskFilter = shadow);
    canvas.drawPath(path, line(edge, width + 2.2));
    canvas.drawPath(path, line(color, width));
  }

  final both = poly([
    (2.5, 8.5), (5.8, 5.2), (5.8, 7.5), (11.2, 7.5), (11.2, 5.2), (14.5, 8.5),
    (11.2, 11.8), (11.2, 9.5), (5.8, 9.5), (5.8, 11.8),
  ]);
  switch (picture) {
    case 'arrow':
      solid(poly([(2.5, 2), (2.5, 14), (5.4, 11.3), (7.5, 15.4), (9.5, 14.4), (7.5, 10.4), (11.4, 10.4)]));
    case 'hand':
      solid(Path.combine(
        PathOperation.union,
        Path()..addRRect(RRect.fromLTRBR(5.2, 1.5, 8.4, 11, const Radius.circular(1.6))),
        Path.combine(
          PathOperation.union,
          Path()..addRRect(RRect.fromLTRBR(4.2, 7.2, 13.4, 15.2, const Radius.circular(2.4))),
          Path()..addRRect(RRect.fromLTRBR(2, 8.6, 5.4, 13, const Radius.circular(1.6))),
        ),
      ));
    case 'text':
      lines(
        Path()
          ..moveTo(6.4, 2.5)
          ..lineTo(10.6, 2.5)
          ..moveTo(8.5, 2.5)
          ..lineTo(8.5, 14.5)
          ..moveTo(6.4, 14.5)
          ..lineTo(10.6, 14.5),
        1.4,
      );
    case 'wait':
      final ring = Path()..addOval(Rect.fromCircle(center: const Offset(8.5, 8.5), radius: 5));
      lines(ring, 1.8);
      canvas.drawArc(
        Rect.fromCircle(center: Offset(8.5 * u, 8.5 * u), radius: 5 * u),
        -1.57 + phase * 6.283,
        1.6,
        false,
        line(edge, 1.8),
      );
    case 'no':
      lines(
        Path()
          ..addOval(Rect.fromCircle(center: const Offset(8.5, 8.5), radius: 5.2))
          ..moveTo(4.8, 4.8)
          ..lineTo(12.2, 12.2),
        1.8,
      );
    case 'move':
      solid(Path.combine(PathOperation.union, both, turned(both, 1.5708)));
    case 'ew':
      solid(both);
    case 'ns':
      solid(turned(both, 1.5708));
    case 'nwse':
      solid(turned(both, .7854, .92));
    case 'nesw':
      solid(turned(both, -.7854, .92));
  }
}

_CursorMessenger? _messenger;

/// Passes every platform message on, but lets [CursorStyle] answer the asks for a cursor.
class _CursorMessenger implements BinaryMessenger {
  _CursorMessenger(this.inner);
  final BinaryMessenger inner;

  @override
  Future<ByteData?>? send(String channel, ByteData? message) {
    if (channel == CursorStyle._channel && message != null) {
      final answer = CursorStyle.instance._intercept(message);
      if (answer != null) return answer;
    }
    return inner.send(channel, message);
  }

  @override
  Future<void> handlePlatformMessage(String channel, ByteData? data, ui.PlatformMessageResponseCallback? callback) =>
      // ignore: deprecated_member_use
      inner.handlePlatformMessage(channel, data, callback);

  @override
  void setMessageHandler(String channel, MessageHandler? handler) => inner.setMessageHandler(channel, handler);
}

/// Put on the app's binding (Windows and the website) so the cursor sets can show.
mixin CursorStyleBinding on ServicesBinding {
  @override
  BinaryMessenger createBinaryMessenger() {
    final messenger = super.createBinaryMessenger();
    if (!CursorStyle.available) return messenger;
    return _messenger = _CursorMessenger(messenger);
  }
}

/// The website's binding: Flutter's own, with the cursor sets, moving pictures drawing one frame for each of theirs
/// (picture_pace.dart), animations that start from their beginning (steady_starts.dart) and a mouse wheel that glides
/// (wheel_glide.dart).
class CursorBinding extends WidgetsFlutterBinding with CursorStyleBinding, PicturePaceBinding, SteadyStarts, WheelGlide {
  CursorBinding() : wheelTime = Stopwatch()..start();

  @visibleForTesting
  CursorBinding.timedBy(this.wheelTime);

  @override
  final Stopwatch wheelTime;

  // What the browser says about one turn: 100 pixels for a notch in Chrome and Edge on Windows. A wheel without notches
  // turns in smaller steps, which are smooth already. On a Mac the system makes the steps of a wheel larger and smaller
  // by itself.
  static const _notch = 40;

  // Firefox calls a touchpad a mouse as well. Its steps come close together and differ, where a wheel's are all the
  // same, or a few of them in one. Gliding, a quick swipe would trail far behind the fingers.
  static const _together = Duration(milliseconds: 100);
  bool _swiping = false;
  Duration? _turnedAt;
  double _size = 0;

  @override
  bool glides(PointerScrollEvent event) {
    if (defaultTargetPlatform != TargetPlatform.windows && defaultTargetPlatform != TargetPlatform.linux) return false;
    final ratio = platformDispatcher.view(id: event.viewId)?.devicePixelRatio ?? 1;
    final size = event.scrollDelta.distance * ratio, before = _size, last = _turnedAt, now = wheelTime.elapsed;
    _size = size;
    _turnedAt = now;
    _swiping = size < _notch || last != null && now - last < _together && (_swiping || !_sameNotch(size, before));
    return !_swiping && super.glides(event);
  }

  static bool _sameNotch(double a, double b) {
    final times = a > b ? a / b : b / a;
    return (times - times.round()).abs() < .02;
  }
}

/// Draws one cursor of a set, as in the picker, in [color] (0xRRGGBB; null for the set's own); a moving one moves
/// (when moving cursors are on).
class CursorPicture extends StatefulWidget {
  const CursorPicture({super.key, required this.set, required this.picture, this.color, this.size = 34});
  final String set, picture;
  final int? color;
  final double size;

  @override
  State<CursorPicture> createState() => _CursorPictureState();
}

class _CursorPictureState extends State<CursorPicture> {
  VisibleTimer? _timer;
  bool _shown = false;
  int _step = 0;

  @override
  void initState() {
    super.initState();
    CursorStyle.instance.addListener(_restart);
    _restart();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _shown = TickerMode.valuesOf(context).enabled;
    _timer?.shown = _shown;
  }

  @override
  void didUpdateWidget(CursorPicture old) {
    super.didUpdateWidget(old);
    if (old.set != widget.set || old.picture != widget.picture) _restart();
  }

  void _restart() {
    _timer?.dispose();
    _timer = null;
    final (seq, ms) = _timing(widget.set, widget.picture);
    if (CursorStyle.instance.moving && ms > 0 && seq.length > 1) {
      _timer = VisibleTimer(
        windowShown,
        Duration(milliseconds: ms),
        () => setState(() => _step = (_step + 1) % seq.length),
        initialVisibility: _shown,
      );
    }
  }

  @override
  void dispose() {
    _timer?.dispose();
    CursorStyle.instance.removeListener(_restart);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final (seq, _) = _timing(widget.set, widget.picture);
    final frame = _timer == null ? seq.first : seq[_step % seq.length];
    final size = Size.square(widget.size);
    final drawn = _drawnColors[widget.set];
    if (drawn != null) {
      return CustomPaint(
        size: size,
        painter: _DrawnPainter(widget.set, widget.picture, widget.color ?? drawn, frame / 12),
      );
    }
    final art = _art[widget.set], sprite = art?.sprites[widget.picture];
    if (art == null || sprite == null) return SizedBox.fromSize(size: size);
    return CustomPaint(size: size, painter: _SpritePainter(_palette(art, widget.color), sprite.frames[frame]));
  }
}

class _DrawnPainter extends CustomPainter {
  _DrawnPainter(this.set, this.picture, this.color, this.phase);
  final String set, picture;
  final int color;
  final double phase;

  @override
  void paint(Canvas canvas, Size size) =>
      _paintDrawn(set, canvas, picture, size.width / _side, Color(0xFF000000 | color), phase);

  @override
  bool shouldRepaint(_DrawnPainter old) =>
      old.set != set || old.picture != picture || old.color != color || old.phase != phase;
}

class _SpritePainter extends CustomPainter {
  _SpritePainter(this.colors, this.rows);
  final Map<String, int> colors;
  final List<String> rows;

  @override
  void paint(Canvas canvas, Size size) {
    final cell = size.width / rows.length;
    final paint = Paint()..isAntiAlias = false;
    for (var y = 0; y < rows.length; y++) {
      final row = rows[y];
      for (var x = 0; x < row.length; x++) {
        final color = colors[row[x]];
        if (color == null) continue;
        paint.color = Color(color);
        canvas.drawRect(Rect.fromLTWH(x * cell, y * cell, cell + .5, cell + .5), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_SpritePainter old) => !mapEquals(old.colors, colors) || old.rows != rows;
}

/// Settings → Appearance → Cursor: the sets, each with its arrow, hand and text cursors, and how big.
class CursorSettings extends StatelessWidget {
  const CursorSettings({super.key});

  @override
  Widget build(BuildContext context) {
    final style = CursorStyle.instance;
    return ListenableBuilder(
      listenable: style,
      builder: (context, _) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final (id, name) in cursorSets)
                  _SetTile(
                    id: id,
                    name: name,
                    color: style.colorOf(id),
                    selected: style.set == id,
                    onTap: () => style.pick(id),
                  ),
              ],
            ),
            if (style.set != 'system') ...[
              const SizedBox(height: 14),
              const Text('Colour', style: TextStyle(color: mutedText, fontSize: 13)),
              const SizedBox(height: 8),
              _ColorRow(style: style),
              const SizedBox(height: 6),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: style.big,
                onChanged: style.setBig,
                title: const Text('Bigger cursor'),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: style.moving,
                onChanged: style.setMoving,
                title: const Text('Moving cursors'),
                subtitle: const Text('Blinks, sparkles and sand running down', style: TextStyle(color: mutedText)),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SetTile extends StatelessWidget {
  const _SetTile({required this.id, required this.name, this.color, required this.selected, required this.onTap});
  final String id, name;
  final int? color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accent = Appearance.instance.accentColor;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: AnimatedContainer(
        duration: Motion.time(context, 150),
        curve: Motion.enter,
        width: 148,
        padding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: selected ? .08 : .03),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: selected ? accent : Colors.white.withValues(alpha: .08), width: selected ? 2 : 1),
        ),
        child: Column(
          children: [
            SizedBox(
              height: 40,
              child: id == 'system'
                  ? const Icon(Icons.mouse_outlined, size: 30, color: mutedText)
                  : Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        for (final picture in const ['arrow', 'hand', 'wait'])
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 2),
                            child: CursorPicture(set: id, picture: picture, color: color),
                          ),
                      ],
                    ),
            ),
            const SizedBox(height: 6),
            Text(name, style: TextStyle(fontWeight: selected ? FontWeight.w600 : FontWeight.w400)),
          ],
        ),
      ),
    );
  }
}

/// The colours for the set in use: its own, a few to pick, and one of your own.
class _ColorRow extends StatelessWidget {
  const _ColorRow({required this.style});
  final CursorStyle style;

  @override
  Widget build(BuildContext context) {
    final current = style.colorOf(style.set);
    final own = current != null && !cursorColors.contains(current);
    Widget swatch({required Widget child, required bool selected, required VoidCallback onTap, String? tip, Color? color, Gradient? gradient}) =>
        Tooltip(
          message: tip ?? '',
          child: InkWell(
            onTap: onTap,
            customBorder: const CircleBorder(),
            child: Container(
              width: 34,
              height: 34,
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: selected ? Colors.white : Colors.transparent, width: 2),
              ),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: color,
                  gradient: gradient,
                  border: Border.all(color: Colors.white24),
                ),
                child: Center(child: child),
              ),
            ),
          ),
        );
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final color in cursorColors)
          color == null
              ? swatch(
                  tip: 'Its own colours',
                  selected: current == null,
                  onTap: () => style.setColor(null),
                  color: Colors.white.withValues(alpha: .06),
                  child: const Icon(Icons.auto_awesome, size: 14, color: mutedText),
                )
              : swatch(
                  selected: current == color,
                  onTap: () => style.setColor(color),
                  color: Color(0xFF000000 | color),
                  child: const SizedBox.shrink(),
                ),
        swatch(
          tip: 'Your own colour',
          selected: own,
          color: own ? Color(0xFF000000 | current) : null,
          gradient: own
              ? null
              : const SweepGradient(colors: [Colors.red, Colors.yellow, Colors.green, Colors.cyan, Colors.blue, Colors.purple, Colors.red]),
          onTap: () async {
            final picked = await pickColor(context, current ?? 0x8B6CFF);
            if (picked != null) style.setColor(picked);
          },
          child: Icon(Icons.colorize, size: 14, color: own ? Colors.white : Colors.black54),
        ),
      ],
    );
  }
}
