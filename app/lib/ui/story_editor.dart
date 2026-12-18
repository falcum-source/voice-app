import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/rendering.dart' show RenderStack;
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'theme.dart';

const _palette = [
  Colors.white,
  Colors.black,
  Color(0xffc9f569),
  Color(0xffffae63),
  Color(0xfffd7695),
  Color(0xffb6a2ff),
  Color(0xff74ddff),
  Color(0xffffdf69),
];
const _stickers = [
  '❤️',
  '🔥',
  '✨',
  '🎮',
  '🎉',
  '😎',
  '😂',
  '😍',
  '🥳',
  '👀',
  '🚀',
  '🍀',
  '💯',
  '🌈',
  '🦋',
  '🎧',
  '🌙',
  '⚡',
  '🐾',
  '🏆',
];

Uri? storyUrl(String value) {
  final uri = Uri.tryParse(value);
  if (value.length > 512 ||
      RegExp(r'[\s\\]').hasMatch(value) ||
      uri == null ||
      !['http', 'https'].contains(uri.scheme) ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty) {
    return null;
  }
  return uri;
}

class StoryLayer {
  StoryLayer(this.kind, this.text);
  final String kind;
  String text;
  double x = .5, y = .5, scale = 1, angle = 0;
  int style = 0, color = 0;
  Map<String, dynamic> toJson() => {
    'kind': kind,
    'text': text,
    'x': x,
    'y': y,
    'angle': angle,
    'scale': scale,
    'style': style,
    'color': color,
  };
  static String encode(List<StoryLayer> items) =>
      base64Url.encode(utf8.encode(jsonEncode(items)));
  static List<StoryLayer> decode(String? raw) {
    if (raw == null || raw.length > 6000) return [];
    try {
      final data = jsonDecode(utf8.decode(base64Url.decode(raw))) as List;
      if (data.length > 16) return [];
      return data.map((e) {
        final item = StoryLayer(e['kind'], e['text'])
          ..x = (e['x'] as num).clamp(0, 1).toDouble()
          ..y = (e['y'] as num).clamp(0, 1).toDouble()
          ..scale = (e['scale'] as num).clamp(.4, 3).toDouble()
          ..angle = (e['angle'] as num).clamp(-7, 7).toDouble()
          ..style = (e['style'] as int).clamp(0, 5)
          ..color = (e['color'] as int).clamp(0, 7);
        if (item.kind == 'link' && storyUrl(item.text) == null) {
          throw const FormatException();
        }
        return item;
      }).toList();
    } catch (_) {
      return [];
    }
  }
}

Future<void> openStoryLink(BuildContext context, String value) async {
  final url = storyUrl(value);
  if (url == null) return;
  final yes = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Open external link?'),
      content: SingleChildScrollView(
        child: Text(url.toString(), textDirection: TextDirection.ltr),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Open'),
        ),
      ],
    ),
  );
  if (yes != true) return;
  try {
    if (await launchUrl(url, mode: LaunchMode.externalApplication)) return;
  } catch (_) {}
  if (context.mounted) showMessage(context, 'Couldn’t open this link.');
}

// Keep a single 360 × 640 design space across editor, preview and viewer.
class StoryCanvas extends StatelessWidget {
  const StoryCanvas({
    super.key,
    required this.image,
    required this.layers,
    this.selected,
    this.onSelect,
    this.onEdit,
    this.onLink,
  });
  final Widget image;
  final List<StoryLayer> layers;
  final StoryLayer? selected;
  final ValueChanged<StoryLayer>? onSelect, onEdit;
  final ValueChanged<String>? onLink;
  @override
  Widget build(BuildContext context) => AspectRatio(
    aspectRatio: 9 / 16,
    child: ClipRect(
      child: FittedBox(
        fit: BoxFit.contain,
        child: SizedBox(
          width: 360,
          height: 640,
          child: Stack(
            fit: StackFit.expand,
            children: [
              image,
              for (final item in layers)
                Positioned(
                  key: ObjectKey(item),
                  left: item.x * 360 - 150,
                  top: item.y * 640 - 110,
                  width: 300,
                  height: 220,
                  child: Center(
                    child: Transform.rotate(
                      angle: item.angle,
                      child: Transform.scale(
                        scale: item.scale,
                        child: _handle(item),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );
  Widget _handle(StoryLayer item) {
    final sticker = item.kind == 'sticker', link = item.kind == 'link';
    final ink = _palette[item.color];
    final label = link ? '↗  ${storyUrl(item.text)?.host ?? ''}' : item.text;
    final child = Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: sticker
            ? null
            : link || item.style >= 3
            ? Colors.black87
            : null,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          width: 1.5,
          color: item == selected ? accent : Colors.transparent,
        ),
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 270),
          child: Text(
            label,
            textScaler: TextScaler.noScaling,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: sticker
                  ? 64
                  : link
                  ? 18
                  : 28,
              fontWeight: item.style % 3 == 1
                  ? FontWeight.w400
                  : FontWeight.w800,
              fontStyle: item.style % 3 == 2
                  ? FontStyle.italic
                  : FontStyle.normal,
              color: link ? Colors.white : ink,
              shadows: [
                Shadow(
                  color: ink == Colors.black ? Colors.white70 : Colors.black87,
                  blurRadius: 5,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (onSelect == null) {
      return link
          ? GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => onLink?.call(item.text),
              child: child,
            )
          : IgnorePointer(child: child);
    }
    return _MoveLayer(
      item: item,
      select: onSelect!,
      edit: onEdit!,
      child: child,
    );
  }
}

class _MoveLayer extends StatefulWidget {
  const _MoveLayer({
    required this.item,
    required this.select,
    required this.edit,
    required this.child,
  });
  final StoryLayer item;
  final ValueChanged<StoryLayer> select, edit;
  final Widget child;
  @override
  State<_MoveLayer> createState() => _MoveLayerState();
}

class _MoveLayerState extends State<_MoveLayer> {
  double base = 1, turn = 0;
  Offset start = Offset.zero, origin = Offset.zero;
  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: () => widget.select(widget.item),
    onDoubleTap: () => widget.edit(widget.item),
    onScaleStart: (d) {
      final i = widget.item;
      widget.select(i);
      base = i.scale;
      turn = i.angle;
      start = d.focalPoint;
      origin = Offset(i.x, i.y);
    },
    onScaleUpdate: (d) {
      final i = widget.item;
      final canvas = context.findAncestorRenderObjectOfType<RenderStack>();
      if (canvas == null) return;
      final delta =
          canvas.globalToLocal(d.focalPoint) - canvas.globalToLocal(start);
      i.x = (origin.dx + delta.dx / 360).clamp(.04, .96);
      i.y = (origin.dy + delta.dy / 640).clamp(.03, .97);
      i.scale = (base * d.scale).clamp(.4, 3.0);
      i.angle = (turn + d.rotation).remainder(2 * math.pi);
      widget.select(i);
    },
    child: widget.child,
  );
}

class StoryEditor extends StatefulWidget {
  const StoryEditor(this.bytes, {super.key});
  final Uint8List bytes;
  @override
  State<StoryEditor> createState() => _StoryEditorState();
}

class _StoryEditorState extends State<StoryEditor> {
  final layers = <StoryLayer>[];
  StoryLayer? selected;
  bool preview = false;
  void select(StoryLayer i) => setState(() => selected = i);
  Future<void> edit(String kind, [StoryLayer? existing]) async {
    if (existing == null && layers.length >= 16) {
      showMessage(context, 'Up to 16 elements per Story.');
      return;
    }
    final link = kind == 'link';
    String? result;
    if (kind == 'sticker') {
      result = await showModalBottomSheet<String>(
        context: context,
        builder: (ctx) => SafeArea(
          child: SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Wrap(
                alignment: WrapAlignment.center,
                children: [
                  for (final s in _stickers)
                    TextButton(
                      onPressed: () => Navigator.pop(ctx, s),
                      child: Text(s, style: const TextStyle(fontSize: 32)),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
    } else {
      var value = existing?.text ?? '';
      String? error;
      result = await showDialog<String>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, refresh) => AlertDialog(
            title: Text(link ? 'Link' : 'Text'),
            content: SingleChildScrollView(
              child: TextFormField(
                initialValue: value,
                autofocus: true,
                maxLines: link ? 1 : 5,
                maxLength: link ? 512 : 160,
                keyboardType: link
                    ? TextInputType.url
                    : TextInputType.multiline,
                decoration: InputDecoration(
                  hintText: link ? 'https://example.com' : 'Write something',
                  errorText: error,
                ),
                onChanged: (v) => value = v,
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () {
                  final v = value.trim();
                  if (v.isEmpty || link && storyUrl(v) == null) {
                    refresh(
                      () => error = link
                          ? 'Enter an http or https address'
                          : 'Enter some text',
                    );
                    return;
                  }
                  Navigator.pop(ctx, v);
                },
                child: const Text('Done'),
              ),
            ],
          ),
        ),
      );
    }
    if (!mounted || result == null) return;
    final i = existing ?? StoryLayer(kind, result);
    setState(() {
      i.text = result!;
      if (existing == null) {
        i.y = .35 + (layers.length % 5) * .09;
        layers.add(i);
      }
      selected = i;
    });
  }

  void share() {
    final data = layers.isEmpty ? '' : StoryLayer.encode(layers);
    if (data.length > 6000) {
      showMessage(
        context,
        'Shorten the text or remove an element before sharing.',
      );
      return;
    }
    Navigator.pop(context, data);
  }

  @override
  Widget build(BuildContext context) {
    final i = selected;
    Widget tool(String name, IconData icon, VoidCallback action) =>
        IconButton(tooltip: name, icon: Icon(icon), onPressed: action);
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Column(
          children: [
            Row(
              children: [
                tool(
                  preview ? 'Back to editing' : 'Close',
                  preview ? Icons.arrow_back : Icons.close,
                  () {
                    if (preview) {
                      setState(() => preview = false);
                    } else {
                      Navigator.pop(context);
                    }
                  },
                ),
                Expanded(
                  child: Text(
                    preview ? 'Preview · 24 hours' : 'Edit Story',
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                FilledButton(
                  onPressed: preview
                      ? share
                      : () => setState(() => preview = true),
                  child: Text(preview ? 'Share story' : 'Preview'),
                ),
                const SizedBox(width: 10),
              ],
            ),
            Expanded(
              child: Center(
                child: StoryCanvas(
                  image: Image.memory(widget.bytes, fit: BoxFit.cover),
                  layers: layers,
                  selected: preview ? null : i,
                  onSelect: preview ? null : select,
                  onEdit: (item) => edit(item.kind, item),
                  onLink: (url) => openStoryLink(context, url),
                ),
              ),
            ),
            if (!preview) ...[
              if (i != null)
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      tool(
                        'Edit element',
                        Icons.edit_outlined,
                        () => edit(i.kind, i),
                      ),
                      tool(
                        'Smaller',
                        Icons.remove,
                        () => setState(
                          () => i.scale = (i.scale - .15).clamp(.4, 3.0),
                        ),
                      ),
                      tool(
                        'Larger',
                        Icons.add,
                        () => setState(
                          () => i.scale = (i.scale + .15).clamp(.4, 3.0),
                        ),
                      ),
                      tool(
                        'Rotate left',
                        Icons.rotate_left,
                        () => setState(
                          () => i.angle = (i.angle - math.pi / 12).remainder(
                            2 * math.pi,
                          ),
                        ),
                      ),
                      tool(
                        'Rotate right',
                        Icons.rotate_right,
                        () => setState(
                          () => i.angle = (i.angle + math.pi / 12).remainder(
                            2 * math.pi,
                          ),
                        ),
                      ),
                      tool(
                        'Bring to front',
                        Icons.flip_to_front,
                        () => setState(() {
                          layers.remove(i);
                          layers.add(i);
                        }),
                      ),
                      tool(
                        'Delete element',
                        Icons.delete_outline,
                        () => setState(() {
                          layers.remove(i);
                          selected = null;
                        }),
                      ),
                    ],
                  ),
                ),
              if (i?.kind == 'text')
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      tool(
                        'Text style',
                        Icons.format_bold,
                        () => setState(
                          () => i!.style = (i.style + 1) % 3 + i.style ~/ 3 * 3,
                        ),
                      ),
                      tool(
                        'Text background',
                        Icons.format_color_fill,
                        () => setState(() => i!.style = (i.style + 3) % 6),
                      ),
                      for (var c = 0; c < _palette.length; c++)
                        IconButton(
                          tooltip: 'Color ${c + 1}',
                          onPressed: () => setState(() => i.color = c),
                          icon: CircleAvatar(
                            radius: 12,
                            backgroundColor: _palette[c],
                            child: i!.color == c
                                ? Icon(
                                    Icons.check,
                                    size: 16,
                                    color: c == 1 ? Colors.white : Colors.black,
                                  )
                                : null,
                          ),
                        ),
                    ],
                  ),
                ),
              if (i == null)
                const Text(
                  'Drag to move · Pinch to resize and rotate',
                  style: TextStyle(color: mutedText),
                ),
              Wrap(
                alignment: WrapAlignment.center,
                children: [
                  for (final entry in [
                    ('text', 'Text', Icons.title),
                    ('link', 'Link', Icons.link),
                    ('sticker', 'Sticker', Icons.emoji_emotions_outlined),
                  ])
                    TextButton.icon(
                      onPressed: () => edit(entry.$1),
                      icon: Icon(entry.$3),
                      label: Text(entry.$2),
                    ),
                ],
              ),
            ] else
              TextButton(
                onPressed: () => setState(() => preview = false),
                child: const Text('Edit Story'),
              ),
          ],
        ),
      ),
    );
  }
}
