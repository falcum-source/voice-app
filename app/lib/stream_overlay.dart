// The stream's layout (iPhone, Settings → Stream to Twitch or YouTube → Layout): pictures and text placed on top of
// the screen, like an overlay in OBS. Edited in ui/stream_overlay_editor.dart. When the stream starts, the app draws
// them into one picture (render) that the screen extension lays over every frame (StreamPicture in
// ios/Broadcast/SampleHandler.swift). Kept on the phone only: the layout in the app's settings, the pictures in the
// app's own folder.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// One picture or text on the stream. Places and sizes are parts of the stream's picture (0 to 1), so a layout looks
/// the same at 720p and 1080p.
class OverlayItem {
  OverlayItem({
    required this.id,
    required this.kind,
    this.file = '',
    this.text = '',
    this.color = 0xFFFFFFFF,
    this.aspect = 1,
    this.x = 0.05,
    this.y = 0.05,
    this.size = 0.2,
  });

  final String id;

  /// 'image' or 'text'.
  final String kind;

  /// A picture's file name in the layout's folder.
  final String file;
  String text;
  int color;

  /// A picture's width / height.
  final double aspect;

  /// The top left corner, as a part of the stream's width and height.
  double x, y;

  /// The height (a picture's, or the text's letters), as a part of the stream's height.
  double size;

  bool get isImage => kind == 'image';

  Map<String, Object> toJson() => {
    'id': id,
    'kind': kind,
    'file': file,
    'text': text,
    'color': color,
    'aspect': aspect,
    'x': x,
    'y': y,
    'size': size,
  };

  static OverlayItem? fromJson(Object? json) {
    if (json is! Map) return null;
    num n(String k, num d) => json[k] is num ? json[k] as num : d;
    return OverlayItem(
      id: '${json['id'] ?? DateTime.now().microsecondsSinceEpoch}',
      kind: json['kind'] == 'image' ? 'image' : 'text',
      file: '${json['file'] ?? ''}',
      text: '${json['text'] ?? ''}',
      color: n('color', 0xFFFFFFFF).toInt(),
      aspect: n('aspect', 1).toDouble(),
      x: n('x', 0.05).toDouble(),
      y: n('y', 0.05).toDouble(),
      size: n('size', 0.2).toDouble(),
    );
  }

  /// The text's look on the stream; [height]: the stream's height in pixels (or the preview's).
  TextStyle textStyle(double height) => TextStyle(
    color: Color(color),
    fontSize: math.max(1, size * height),
    fontWeight: FontWeight.w800,
    height: 1.1,
    shadows: [Shadow(color: const Color(0xCC000000), blurRadius: size * height * 0.12, offset: Offset.zero)],
  );
}

class StreamOverlay extends ChangeNotifier {
  StreamOverlay._();
  static final instance = StreamOverlay._();

  static const _key = 'streamOut.overlay';
  final items = <OverlayItem>[];
  bool _loaded = false;
  Directory? _dir;

  /// Where the layout's pictures are kept.
  Future<Directory> folder() async {
    final dir = _dir ??= Directory('${(await getApplicationSupportDirectory()).path}/stream_overlay');
    if (!dir.existsSync()) await dir.create(recursive: true);
    return dir;
  }

  Future<void> load() async {
    if (_loaded) return;
    final raw = (await SharedPreferences.getInstance()).getString(_key);
    items.clear();
    if (raw != null) {
      try {
        for (final j in jsonDecode(raw) as List) {
          if (OverlayItem.fromJson(j) case final item?) items.add(item);
        }
      } catch (_) {}
    }
    _loaded = true;
    notifyListeners();
  }

  Future<void> save() async {
    notifyListeners();
    await (await SharedPreferences.getInstance()).setString(_key, jsonEncode([for (final i in items) i.toJson()]));
  }

  /// Adds a picture from the phone (a copy is kept, so it stays when the original is deleted).
  Future<OverlayItem?> addImage(String path) async {
    final bytes = await File(path).readAsBytes();
    final ui.Image image;
    try {
      image = await _decode(bytes);
    } catch (_) {
      return null;
    }
    final aspect = image.width / math.max(1, image.height);
    image.dispose();
    final id = '${DateTime.now().microsecondsSinceEpoch}';
    final dot = path.lastIndexOf('.');
    final ext = dot >= 0 && path.length - dot <= 5 ? path.substring(dot).toLowerCase() : '.png';
    final file = '$id$ext';
    await File('${(await folder()).path}/$file').writeAsBytes(bytes);
    // A wide picture (a banner) starts lower than a square one (a logo).
    final item = OverlayItem(id: id, kind: 'image', file: file, aspect: aspect, size: aspect > 2.5 ? 0.12 : 0.25);
    items.add(item);
    await save();
    return item;
  }

  OverlayItem addText(String text) {
    final item = OverlayItem(id: '${DateTime.now().microsecondsSinceEpoch}', kind: 'text', text: text, size: 0.07);
    items.add(item);
    unawaited(save());
    return item;
  }

  Future<void> remove(OverlayItem item) async {
    items.remove(item);
    if (item.isImage && item.file.isNotEmpty) {
      try {
        await File('${(await folder()).path}/${item.file}').delete();
      } catch (_) {}
    }
    await save();
  }

  /// The layout drawn at the stream's size, cut to the part that has something in it: a PNG and where it goes
  /// ([x, y, width, height] in pixels from the top left). Null when the layout is empty.
  Future<({Uint8List png, List<int> rect})?> render(int width, int height) async {
    await load();
    if (items.isEmpty) return null;
    final dir = await folder();
    final images = <String, ui.Image>{};
    for (final i in items.where((i) => i.isImage)) {
      try {
        images[i.id] = await _decode(await File('${dir.path}/${i.file}').readAsBytes());
      } catch (_) {}
    }
    // Each item's place in pixels.
    final placed = <(OverlayItem, Rect, TextPainter?)>[];
    for (final i in items) {
      final at = Offset(i.x * width, i.y * height);
      if (i.isImage) {
        if (!images.containsKey(i.id)) continue;
        final h = i.size * height;
        placed.add((i, at & Size(h * i.aspect, h), null));
      } else {
        if (i.text.trim().isEmpty) continue;
        final painter = TextPainter(
          text: TextSpan(text: i.text, style: i.textStyle(height.toDouble())),
          textDirection: TextDirection.ltr,
        )..layout();
        // Room for the shadow.
        final pad = i.size * height * 0.25;
        placed.add((i, (at & painter.size).inflate(pad), painter));
      }
    }
    final canvasRect = Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble());
    Rect? bounds;
    for (final (_, r, _) in placed) {
      bounds = bounds == null ? r : bounds.expandToInclude(r);
    }
    bounds = bounds?.intersect(canvasRect);
    if (bounds == null || bounds.width < 1 || bounds.height < 1) {
      for (final im in images.values) {
        im.dispose();
      }
      return null;
    }
    final cut = Rect.fromLTRB(
      bounds.left.floorToDouble(),
      bounds.top.floorToDouble(),
      bounds.right.ceilToDouble(),
      bounds.bottom.ceilToDouble(),
    );
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..translate(-cut.left, -cut.top);
    final paint = Paint()
      ..filterQuality = FilterQuality.high
      ..isAntiAlias = true;
    for (final (i, r, painter) in placed) {
      if (painter != null) {
        final pad = i.size * height * 0.25;
        painter.paint(canvas, r.topLeft + Offset(pad, pad));
      } else {
        final im = images[i.id]!;
        canvas.drawImageRect(im, Rect.fromLTWH(0, 0, im.width.toDouble(), im.height.toDouble()), r, paint);
      }
    }
    final picture = recorder.endRecording();
    final image = await picture.toImage(cut.width.toInt(), cut.height.toInt());
    picture.dispose();
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    for (final im in images.values) {
      im.dispose();
    }
    if (data == null) return null;
    return (
      png: data.buffer.asUint8List(),
      rect: [cut.left.toInt(), cut.top.toInt(), cut.width.toInt(), cut.height.toInt()],
    );
  }

  static Future<ui.Image> _decode(Uint8List bytes) async {
    final codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    codec.dispose();
    return frame.image;
  }
}
