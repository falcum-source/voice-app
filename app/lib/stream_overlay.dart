// The stream's layout (mobile, Settings → Stream to Twitch or YouTube → Layout): pictures and text placed on top of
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
import 'package:flutter/services.dart' show MethodChannel, rootBundle;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'image_resources.dart';

/// One picture or text on the stream. Places and sizes are parts of the stream's picture (0 to 1), so a layout looks
/// the same at 720p and 1080p.
class OverlayItem {
  OverlayItem({
    required this.id,
    required this.kind,
    this.visible = true,
    this.name = '',
    this.file = '',
    this.text = '',
    this.url = '',
    this.color = 0xFFFFFFFF,
    this.aspect = 1,
    this.x = 0.05,
    this.y = 0.05,
    this.size = 0.2,
  });

  final String id;

  /// 'image', 'text', 'web' (a web page, drawn into a picture: see [StreamOverlay.addWeb]) or 'camera' (a live
  /// webcam from VDO.Ninja, received by the stream itself: see [VdoNinjaLink]).
  final String kind;
  bool visible;
  String name;

  String get label => name.isNotEmpty
      ? name
      : switch (kind) {
          'camera' => 'Webcam',
          'web' => 'Web page',
          'alerts' => 'Alerts',
          'chat' => 'Twitch chat',
          'image' => 'Picture',
          _ => text,
        };

  /// A web page's address.
  String url;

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

  /// Shown as a picture (a picture, or a web page's drawing).
  bool get isImage => kind == 'image' || kind == 'web';
  bool get isWeb => kind == 'web';
  bool get isCamera => kind == 'camera';

  /// Placed and sized as a box ([aspect] wide for each 1 high): a picture, a web page or a camera.
  bool get isBox => isImage || isCamera || isLive;
  bool get isLive => kind == 'alerts' || kind == 'chat';

  /// Anchor the source in a 3 × 3 grid, leaving a small inset where space permits.
  (double, double) placement(int index, {double canvasAspect = 16 / 9}) {
    double offset(double free, int step) {
      final margin = math.min(.05, free / 2);
      return [margin, free / 2, free - margin][step];
    }
    return (offset(math.max(0, 1 - size * aspect / canvasAspect), index % 3), offset(1 - size, index ~/ 3));
  }

  List<int> rect(int width, int height) => [
    (x * width).round(),
    (y * height).round(),
    (size * height * aspect).round(),
    (size * height).round(),
  ];

  Map<String, Object> toJson() => {
    'id': id,
    'kind': kind,
    'visible': visible,
    'name': name,
    'file': file,
    'text': text,
    'url': url,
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
      visible: json['visible'] != false,
      name: '${json['name'] ?? ''}',
      kind: const ['image', 'web', 'camera', 'alerts', 'chat'].contains(json['kind']) ? '${json['kind']}' : 'text',
      file: '${json['file'] ?? ''}',
      text: '${json['text'] ?? ''}',
      url: '${json['url'] ?? ''}',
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

class StreamScene {
  StreamScene(this.name, this.items);
  String name;
  final List<OverlayItem> items;

  Map<String, Object> toJson() => {'name': name, 'items': items.map((i) => i.toJson()).toList()};

  static StreamScene decode(String name, List data) {
    final items = data.map(OverlayItem.fromJson).whereType<OverlayItem>().toList();
    // The broadcast draws webcams below the single rendered overlay.
    return StreamScene(name, [...items.where((i) => i.isCamera), ...items.where((i) => !i.isCamera)]);
  }
}

class StreamOverlay extends ChangeNotifier {
  StreamOverlay._(this.vertical);
  static final instance = StreamOverlay._(false);
  static final portrait = StreamOverlay._(true);

  final bool vertical;
  double get aspect => webWidth / webHeight;
  String get _key => vertical ? 'streamOut.overlay.vertical' : 'streamOut.overlay';
  @visibleForTesting
  StreamOverlay.forTest() : vertical = false;

  final scenes = [StreamScene('Scene 1', [])];
  int _index = 0;
  StreamScene get active => scenes[_index];
  List<OverlayItem> get items => active.items;
  Future<void>? _loading;
  bool _loaded = false;
  Directory? _dir;

  /// Where the layout's pictures are kept.
  Future<Directory> folder() async {
    final dir = _dir ??= Directory('${(await getApplicationSupportDirectory()).path}/stream_overlay');
    if (!dir.existsSync()) await dir.create(recursive: true);
    return dir;
  }

  Future<void> load() => _loaded ? Future<void>.value() : (_loading ??= _load());

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw != null) {
      try {
        final data = jsonDecode(raw);
        if (data is List) {
          scenes[0] = StreamScene.decode('Scene 1', data);
        } else if (data is Map && data['scenes'] is List) {
          final restored = [
            for (final scene in data['scenes'] as List)
              if (scene is Map && scene['items'] is List)
                StreamScene.decode('${scene['name'] ?? 'Scene'}', scene['items'] as List),
          ];
          if (restored.isNotEmpty) {
            scenes
              ..clear()
              ..addAll(restored);
            if (data['active'] is int) _index = (data['active'] as int).clamp(0, scenes.length - 1);
          }
        }
      } on FormatException {
        // Keep the empty scene if the saved JSON was truncated.
      }
    }
    // Older layouts always had alerts, positioned separately.
    if (!vertical && !prefs.containsKey('$_key.sources')) {
      final position = prefs.getString('streamOut.alerts.position');
      final configured = prefs.getKeys().any((key) => key.startsWith('streamOut.alerts.')) ||
          prefs.containsKey('streamOut.twitch.token');
      if (configured && source('alerts') == null) {
        items.add(_alerts(position));
      }
      if (configured) await prefs.setString(_key, jsonEncode({'active': _index, 'scenes': scenes}));
      await prefs.setBool('$_key.sources', true);
    }
    _loaded = true;
    notifyListeners();
  }

  Future<void> save() async {
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode({'active': _index, 'scenes': scenes}));
  }

  Future<void> select(StreamScene scene) async {
    _index = scenes.indexOf(scene);
    await save();
  }

  Future<void> create(String name, {bool duplicate = false}) {
    final scene = duplicate ? StreamScene.decode(name, items.map((i) => i.toJson()).toList()) : StreamScene(name, []);
    scenes.add(scene);
    return select(scene);
  }

  Future<void> deleteActive() async {
    if (scenes.length == 1) return;
    final removed = scenes.removeAt(_index);
    _index = math.min(_index, scenes.length - 1);
    await save();
    for (final item in removed.items) {
      await _deleteUnused(item);
    }
  }

  bool canMove(OverlayItem item, int delta) {
    final index = items.indexOf(item) + delta;
    return index >= 0 && index < items.length && items[index].isCamera == item.isCamera;
  }

  void move(OverlayItem item, int delta) {
    if (!canMove(item, delta)) return;
    final index = items.indexOf(item);
    items.removeAt(index);
    items.insert(index + delta, item);
    unawaited(save());
  }

  /// Adds a picture from the phone (a copy is kept, so it stays when the original is deleted).
  Future<OverlayItem?> addImage(String path) async {
    final target = active;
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
    if (!scenes.contains(target)) {
      await _deleteUnused(item);
      return null;
    }
    target.items.add(item);
    await save();
    return item;
  }

  static const _channel = MethodChannel('destinova/stream');

  /// The size web pages are laid out at (CSS pixels), as in OBS: most stream overlays are made for 1920x1080.
  int get webWidth => vertical ? 1080 : 1920;
  int get webHeight => vertical ? 1920 : 1080;

  /// Draws a web page into a see-through picture (the iPhone's web view; the stream can't run a browser itself).
  Future<Uint8List?> _snapshot(String url) async {
    try {
      return await _channel
          .invokeMethod<Uint8List>('snapshotWeb', {'url': url, 'width': webWidth, 'height': webHeight})
          .timeout(const Duration(seconds: 20));
    } catch (_) {
      return null;
    }
  }

  /// Adds a web page (a browser overlay: a banner, a goal, a widget from StreamElements or Streamlabs), filling the
  /// stream at first. It's drawn now and again each time you go live, and shows as that picture: what the page draws
  /// later (moving things, alerts) doesn't reach the stream. Null when it couldn't be loaded.
  Future<OverlayItem?> addWeb(String url) async {
    final target = active;
    var address = url.trim();
    if (!address.contains('://')) address = 'https://$address';
    final png = await _snapshot(address);
    if (png == null) return null;
    final id = '${DateTime.now().microsecondsSinceEpoch}';
    await File('${(await folder()).path}/$id.png').writeAsBytes(png);
    final item = OverlayItem(
      id: id,
      kind: 'web',
      file: '$id.png',
      url: address,
      aspect: aspect,
      x: 0,
      y: 0,
      size: 1,
    );
    if (!scenes.contains(target)) {
      await _deleteUnused(item);
      return null;
    }
    target.items.add(item);
    await save();
    return item;
  }

  /// Draws the web pages again (before going live), keeping the old drawing of one that doesn't load.
  Future<void> refreshWeb([List<OverlayItem>? sources]) async {
    final pages = (sources ?? items).where((i) => i.isWeb && i.url.isNotEmpty).toList();
    if (pages.isEmpty) return;
    final dir = await folder();
    for (final i in pages) {
      final png = await _snapshot(i.url);
      if (png != null) await File('${dir.path}/${i.file}').writeAsBytes(png);
    }
  }

  /// Adds a live webcam from a VDO.Ninja link (16:9, a quarter of the stream's height, at the bottom left).
  OverlayItem addCamera(VdoNinjaLink link) {
    final count = items.takeWhile((i) => i.isCamera).length;
    final item = OverlayItem(
      id: '${DateTime.now().microsecondsSinceEpoch}',
      kind: 'camera',
      name: 'Webcam ${count + 1}',
      url: link.url,
      aspect: 16 / 9,
      x: 0.02 + (count % 3) * 0.34,
      y: 0.71 - (count ~/ 3 % 3) * 0.34,
      size: 0.27,
    );
    items.insert(count, item);
    unawaited(save());
    return item;
  }

  /// The live cameras for the stream, in pixels from the top left at the stream's size; the stream draws them under
  /// the rest of the layout.
  List<Map<String, Object>> _cameras(List<OverlayItem> items, int width, int height) {
    return [
      for (final i in items.where((i) => i.isCamera))
        if (VdoNinjaLink.parse(i.url) case final link?)
          {
            'view': link.view,
            'password': link.password,
            'rect': [
              (i.x * width).round(),
              (i.y * height).round(),
              (i.size * height * i.aspect).round(),
              (i.size * height).round(),
            ],
          },
    ];
  }

  OverlayItem? source(String kind) => items.where((i) => i.kind == kind).firstOrNull;

  OverlayItem _alerts(String? position) => OverlayItem(
    id: 'alerts',
    kind: 'alerts',
    size: .3,
    aspect: 3,
    x: .246875,
    y: switch (position) {
      'center' => .35,
      'bottom' => .65,
      _ => .05,
    },
  );

  OverlayItem addLive(String kind) {
    final existing = source(kind);
    if (existing != null) return existing;
    final item = kind == 'alerts'
        ? _alerts(null)
        : OverlayItem(id: 'chat', kind: 'chat', size: .42, aspect: 1.25, x: .03, y: .53);
    items.add(item);
    unawaited(save());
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
    await save();
    await _deleteUnused(item);
  }

  Future<void> _deleteUnused(OverlayItem item) async {
    if (item.isImage && item.file.isNotEmpty && !scenes.any((s) => s.items.any((i) => i.file == item.file))) {
      try {
        await File('${(await folder()).path}/${item.file}').delete();
      } catch (_) {}
    }
  }

  // Freeze both layers before waiting for web snapshots or image decoding.
  Future<Map<String, Object>> output(int width, int height, {bool refresh = true}) async {
    await load();
    final sources = [
      for (final i in items)
        if (i.visible) OverlayItem.fromJson(i.toJson())!,
    ];
    if (refresh) await refreshWeb(sources);
    final layer = await _render(sources, width, height);
    return {
      if (layer != null) 'overlay': layer.png,
      if (layer != null) 'overlayRect': layer.rect,
      'cameras': _cameras(sources, width, height),
    };
  }

  /// The layout drawn at the stream's size, cut to the part that has something in it: a PNG and where it goes
  /// ([x, y, width, height] in pixels from the top left). Null when the layout is empty.
  Future<({Uint8List png, List<int> rect})?> _render(List<OverlayItem> items, int width, int height) async {
    if (items.every((i) => i.isCamera || i.isLive)) return null;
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
      if (i.isCamera || i.isLive) continue; // drawn live by the stream (cameras)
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

  /// "Powered by Destinova" with the app's icon, in the app's look (its dark panels, lime accent and Inter), which the
  /// stream shows for a few seconds every five minutes, sliding in with a shine (StreamPicture in
  /// ios/Broadcast/SampleHandler.swift): a PNG and where it goes, at the bottom right.
  static Future<({Uint8List png, List<int> rect})?> renderBadge(int width, int height) async {
    try {
      final data = await rootBundle.load('assets/icon/icon.png');
      final icon = await _decode(data.buffer.asUint8List());
      const accent = Color(0xFFC9F569);
      final h = (math.min(width, height) * 0.082).roundToDouble();
      final pad = (h * 0.2).roundToDouble();
      final shadow = (h * 0.3).roundToDouble(); // room for the soft shadow around the card
      final iconSize = h - pad * 2;
      final top = TextPainter(
        text: TextSpan(
          text: 'POWERED BY',
          style: TextStyle(
            fontFamily: 'Inter',
            fontSize: h * 0.17,
            fontWeight: FontWeight.w600,
            letterSpacing: h * 0.03,
            color: const Color(0x99FFFFFF),
            height: 1,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final name = TextPainter(
        text: TextSpan(
          text: 'Destinova',
          style: TextStyle(
            fontFamily: 'Inter',
            fontSize: h * 0.34,
            fontWeight: FontWeight.w800,
            letterSpacing: -h * 0.005,
            color: const Color(0xFFFFFFFF),
            height: 1,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final gap = h * 0.07;
      final textW = math.max(top.width, name.width);
      final cardW = (pad + iconSize + pad * 0.9 + textW + pad * 1.4).ceilToDouble();
      final w = cardW + shadow * 2, fullH = h + shadow * 2;
      final card = Rect.fromLTWH(shadow, shadow, cardW, h);
      final radius = Radius.circular(h * 0.3);
      final shape = RRect.fromRectAndRadius(card, radius);
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      // Soft shadow, then the card: the app's dark panel, a faint lime glow from the left, and a thin accent edge.
      canvas.drawRRect(
        shape.shift(Offset(0, h * 0.06)),
        Paint()
          ..color = const Color(0x8C000000)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, h * 0.12),
      );
      canvas.drawRRect(shape, Paint()..color = const Color(0xEB151619));
      canvas.drawRRect(
        shape,
        Paint()
          ..shader = ui.Gradient.linear(
            card.centerLeft,
            card.centerRight,
            [accent.withValues(alpha: 0.16), accent.withValues(alpha: 0)],
            [0, 0.55],
          ),
      );
      canvas.drawRRect(
        shape.deflate(0.5),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(1, h * 0.018)
          ..shader = ui.Gradient.linear(card.topLeft, card.bottomRight, [
            accent.withValues(alpha: 0.55),
            const Color(0x26FFFFFF),
          ]),
      );
      // The icon, with rounded corners like the app's.
      final iconRect = Rect.fromLTWH(card.left + pad, card.top + pad, iconSize, iconSize);
      canvas.save();
      canvas.clipRRect(RRect.fromRectAndRadius(iconRect, Radius.circular(iconSize * 0.26)));
      canvas.drawImageRect(
        icon,
        Rect.fromLTWH(0, 0, icon.width.toDouble(), icon.height.toDouble()),
        iconRect,
        Paint()..filterQuality = FilterQuality.high,
      );
      canvas.restore();
      final textX = iconRect.right + pad * 0.9;
      final textTop = card.top + (h - top.height - gap - name.height) / 2;
      top.paint(canvas, Offset(textX, textTop));
      name.paint(canvas, Offset(textX, textTop + top.height + gap));
      final picture = recorder.endRecording();
      final image = await picture.toImage(w.ceil(), fullH.ceil());
      picture.dispose();
      icon.dispose();
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      if (png == null) return null;
      final margin = (math.min(width, height) * 0.035).round();
      return (
        png: png.buffer.asUint8List(),
        rect: [
          width - margin - w.ceil() + shadow.toInt(),
          height - margin - fullH.ceil() + shadow.toInt(),
          w.ceil(),
          fullH.ceil(),
        ],
      );
    } catch (_) {
      return null;
    }
  }

  static Future<ui.Image> _decode(Uint8List bytes) async {
    final codec = await ui.instantiateImageCodec(bytes);
    return takeFirstFrame(codec);
  }
}

/// A VDO.Ninja link to a webcam (the view link, https://vdo.ninja/?view=abc, or the sender's ?push=abc): the stream
/// connects to VDO.Ninja itself and plays the camera live (StreamCamera in ios/Broadcast/SampleHandler.swift).
class VdoNinjaLink {
  const VdoNinjaLink({required this.url, required this.view, required this.password});

  final String url;

  /// The camera's stream id.
  final String view;

  /// The link's password: VDO.Ninja's own default when it has none, '' when it's turned off (&password=false).
  final String password;

  static const defaultPassword = 'someEncryptionKey123';

  static VdoNinjaLink? parse(String text) {
    var address = text.trim();
    if (!address.contains('://')) address = 'https://$address';
    final uri = Uri.tryParse(address);
    if (uri == null ||
        !const ['http', 'https'].contains(uri.scheme) ||
        !(uri.host == 'vdo.ninja' || uri.host.endsWith('.vdo.ninja'))) {
      return null;
    }
    final q = uri.queryParameters;
    final view = q['view'] ?? q['v'] ?? q['push'] ?? q['streamid'] ?? q['permaid'] ?? '';
    // A view link may name several cameras (view=a,b): the first.
    final id = view.split(',').first.trim();
    if (id.isEmpty || !RegExp(r'^[\w-]+$').hasMatch(id)) return null;
    final pw = q['password'] ?? q['pass'] ?? q['pw'] ?? q['p'];
    final password = pw == null || pw.isEmpty
        ? defaultPassword
        : const ['false', '0', 'off', 'no'].contains(pw.toLowerCase())
        ? ''
        : pw;
    return VdoNinjaLink(url: address, view: id, password: password);
  }
}
