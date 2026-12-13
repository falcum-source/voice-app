// Settings → Stream to Twitch or YouTube → Layout (iPhone): place pictures and text on the stream, on a 16:9 preview
// of it (see stream_overlay.dart).
import 'dart:io';

import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../stream_overlay.dart';
import 'theme.dart';

class StreamOverlayEditor extends StatefulWidget {
  const StreamOverlayEditor({super.key});

  @override
  State<StreamOverlayEditor> createState() => _StreamOverlayEditorState();
}

class _StreamOverlayEditorState extends State<StreamOverlayEditor> {
  final overlay = StreamOverlay.instance;
  OverlayItem? selected;
  String? folder;
  double _startSize = 0;

  static const colors = [
    0xFFFFFFFF, 0xFF000000, 0xFFFF4D4D, 0xFFFFB020, 0xFFFFE14D, 0xFF4DE07A, 0xFF4DC3FF, 0xFF9B6BFF, 0xFFFF6BD5, //
  ];

  @override
  void initState() {
    super.initState();
    overlay.addListener(_changed);
    () async {
      await overlay.load();
      folder = (await overlay.folder()).path;
      _changed();
    }();
  }

  @override
  void dispose() {
    overlay.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _addImage() async {
    final XFile? file;
    try {
      file = await ImagePicker().pickImage(source: ImageSource.gallery);
    } catch (_) {
      return;
    }
    if (file == null) return;
    final item = await overlay.addImage(file.path);
    if (!mounted) return;
    if (item == null) {
      showMessage(context, 'That picture couldn’t be opened.');
      return;
    }
    setState(() => selected = item);
  }

  Future<void> _editText([OverlayItem? item]) async {
    final field = TextEditingController(text: item?.text ?? '');
    final text = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(item == null ? 'Add text' : 'Edit text'),
        content: TextField(
          controller: field,
          autofocus: true,
          maxLines: 3,
          minLines: 1,
          decoration: const InputDecoration(hintText: 'Follow me on…'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, field.text), child: const Text('Done')),
        ],
      ),
    );
    field.dispose();
    if (text == null || text.trim().isEmpty) return;
    if (item == null) {
      setState(() => selected = overlay.addText(text.trim()));
    } else {
      item.text = text.trim();
      await overlay.save();
    }
  }

  Widget _item(OverlayItem item, double w, double h) {
    final Widget child;
    if (item.isImage) {
      final height = item.size * h;
      child = SizedBox(
        width: height * item.aspect,
        height: height,
        child: folder == null
            ? const SizedBox()
            : Image.file(File('$folder/${item.file}'), fit: BoxFit.fill, gaplessPlayback: true),
      );
    } else {
      child = Text(item.text, style: item.textStyle(h));
    }
    final isSelected = identical(item, selected);
    return Positioned(
      left: item.x * w,
      top: item.y * h,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() => selected = item),
        onScaleStart: (_) {
          _startSize = item.size;
          setState(() => selected = item);
        },
        onScaleUpdate: (d) => setState(() {
          item.x = (item.x + d.focalPointDelta.dx / w).clamp(-0.5, 1.0);
          item.y = (item.y + d.focalPointDelta.dy / h).clamp(-0.5, 1.0);
          if (d.pointerCount > 1) item.size = (_startSize * d.scale).clamp(0.02, 1.0);
        }),
        onScaleEnd: (_) => overlay.save(),
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            border: Border.all(color: isSelected ? Colors.lightBlueAccent : Colors.transparent, width: 2),
          ),
          child: child,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final item = selected != null && overlay.items.contains(selected) ? selected : null;
    return Scaffold(
      appBar: AppBar(title: const Text('Stream layout')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          AspectRatio(
            aspectRatio: 16 / 9,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: LayoutBuilder(
                builder: (context, box) {
                  final w = box.maxWidth, h = box.maxHeight;
                  return Stack(
                    children: [
                      Positioned.fill(
                        child: GestureDetector(
                          onTap: () => setState(() => selected = null),
                          child: const DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(colors: [Color(0xFF2B3140), Color(0xFF151821)]),
                            ),
                            child: Center(
                              child: Text('Your screen', style: TextStyle(color: Colors.white24, fontSize: 18)),
                            ),
                          ),
                        ),
                      ),
                      for (final i in overlay.items) _item(i, w, h),
                    ],
                  );
                },
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Drag to move. Pinch or use the slider to resize. This is how it looks on the stream (16:9).',
            style: TextStyle(color: mutedText, fontSize: 12),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: FilledButton.tonalIcon(
                  onPressed: _addImage,
                  icon: const Icon(Icons.image_outlined),
                  label: const Text('Add picture'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton.tonalIcon(
                  onPressed: _editText,
                  icon: const Icon(Icons.text_fields_rounded),
                  label: const Text('Add text'),
                ),
              ),
            ],
          ),
          if (item != null) ...[
            const SizedBox(height: 20),
            Row(
              children: [
                const Icon(Icons.photo_size_select_large_rounded, size: 20),
                Expanded(
                  child: Slider(
                    value: item.size.clamp(0.02, 1.0),
                    min: 0.02,
                    max: item.isImage ? 1.0 : 0.3,
                    onChanged: (v) => setState(() => item.size = v),
                    onChangeEnd: (_) => overlay.save(),
                  ),
                ),
              ],
            ),
            if (!item.isImage) ...[
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  for (final c in colors)
                    GestureDetector(
                      onTap: () {
                        setState(() => item.color = c);
                        overlay.save();
                      },
                      child: Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          color: Color(c),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: item.color == c ? Colors.lightBlueAccent : Colors.white30,
                            width: item.color == c ? 3 : 1,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),
            ],
            Row(
              children: [
                if (!item.isImage)
                  TextButton.icon(
                    onPressed: () => _editText(item),
                    icon: const Icon(Icons.edit_outlined),
                    label: const Text('Edit text'),
                  ),
                TextButton.icon(
                  onPressed: () {
                    overlay.items
                      ..remove(item)
                      ..add(item);
                    overlay.save();
                  },
                  icon: const Icon(Icons.flip_to_front_rounded),
                  label: const Text('To front'),
                ),
                const Spacer(),
                TextButton.icon(
                  style: TextButton.styleFrom(foregroundColor: Colors.redAccent),
                  onPressed: () {
                    setState(() => selected = null);
                    overlay.remove(item);
                  },
                  icon: const Icon(Icons.delete_outline_rounded),
                  label: const Text('Remove'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
