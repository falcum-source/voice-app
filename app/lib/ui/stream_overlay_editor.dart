// Settings → Stream to Twitch or YouTube → Layout (iPhone): place pictures and text on the stream, on a 16:9 preview
// of it (see stream_overlay.dart).
import 'dart:io';

import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../stream_overlay.dart';
import 'scene_canvas.dart';
import 'theme.dart';

/// The layout on a page of its own.
class StreamOverlayEditor extends StatelessWidget {
  const StreamOverlayEditor({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Stream layout')),
    body: ListView(padding: const EdgeInsets.all(16), children: const [StreamLayoutPanel()]),
  );
}

/// The layout's preview and its buttons, also at the top of Settings → Stream to Twitch or YouTube.
class StreamLayoutPanel extends StatefulWidget {
  const StreamLayoutPanel({super.key});

  @override
  State<StreamLayoutPanel> createState() => _StreamLayoutPanelState();
}

class _StreamLayoutPanelState extends State<StreamLayoutPanel> {
  final overlay = StreamOverlay.instance;
  OverlayItem? selected;
  String? folder;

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

  bool loadingWeb = false;

  Future<void> _addWeb() async {
    final field = TextEditingController();
    final url = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Add a web page'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: field,
              autofocus: true,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: const InputDecoration(hintText: 'https://…'),
            ),
            const SizedBox(height: 10),
            Text(
              'A browser overlay, like in OBS (laid out at 1920x1080). It’s drawn when you add it and again each '
              'time you go live: the stream shows that picture, so things that move or pop up on the page later '
              '(alerts, chat) don’t show. Use Alerts for pop-ups. A VDO.Ninja link (its view link) becomes a '
              'live camera instead: the stream plays it live.',
              style: TextStyle(color: mutedText, fontSize: 12),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, field.text), child: const Text('Add')),
        ],
      ),
    );
    field.dispose();
    if (!mounted || url == null || url.trim().isEmpty) return;
    // A webcam from VDO.Ninja: played live by the stream, not drawn as a page.
    if (url.contains('vdo.ninja')) {
      final link = VdoNinjaLink.parse(url);
      if (link == null) {
        showMessage(context, 'Use the camera’s view link from VDO.Ninja (vdo.ninja/?view=…).');
        return;
      }
      setState(() => selected = overlay.addCamera(link));
      return;
    }
    setState(() => loadingWeb = true);
    final item = await overlay.addWeb(url);
    if (!mounted) return;
    setState(() {
      loadingWeb = false;
      if (item != null) selected = item;
    });
    if (item == null) showMessage(context, 'That page couldn’t be loaded.');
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

  Widget _item(OverlayItem item, double h) {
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
    } else if (item.isCamera) {
      // The camera itself only plays on the stream.
      final height = item.size * h;
      child = Container(
        width: height * item.aspect,
        height: height,
        decoration: BoxDecoration(
          color: const Color(0xCC151619),
          border: Border.all(color: const Color(0x66C9F569)),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: const [
                Icon(Icons.videocam_rounded, color: Color(0xFFC9F569)),
                Text('Live camera', style: TextStyle(color: Colors.white70, fontSize: 12)),
              ],
            ),
          ),
        ),
      );
    } else {
      child = Text(item.text, style: item.textStyle(h));
    }
    return child;
  }

  @override
  Widget build(BuildContext context) {
    final item = selected != null && overlay.items.contains(selected) ? selected : null;
    return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AspectRatio(
            aspectRatio: 16 / 9,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SceneCanvas(
                items: overlay.items,
                selected: item,
                onSelect: (layer) => setState(() => selected = layer),
                onSave: overlay.save,
                buildLayer: _item,
                background: const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(colors: [Color(0xFF2B3140), Color(0xFF151821)]),
                  ),
                  child: Center(child: Text('Your screen', style: TextStyle(color: Colors.white24, fontSize: 18))),
                ),
              ),
            ),
          ),
          if (overlay.items.length > 1)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                for (final (index, layer) in overlay.items.indexed)
                  Padding(
                    padding: const EdgeInsets.only(right: 6, top: 8),
                    child: ChoiceChip(
                      selected: item == layer,
                      label: Text('${index + 1} · ${layer.isCamera ? "Camera" : layer.isWeb ? "Web" : layer.isImage ? "Picture" : "Text"}'),
                      onSelected: (value) => setState(() => selected = value ? layer : null),
                    ),
                  ),
              ]),
            ),
          const SizedBox(height: 8),
          Text(
            'Drag anywhere on an item to move it. Pinch or use the slider to resize.',
            style: TextStyle(color: mutedText, fontSize: 12),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: FilledButton.tonalIcon(
                  onPressed: _addImage,
                  icon: const Icon(Icons.image_outlined),
                  label: const Text('Picture'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton.tonalIcon(
                  onPressed: _editText,
                  icon: const Icon(Icons.text_fields_rounded),
                  label: const Text('Text'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton.tonalIcon(
                  onPressed: loadingWeb ? null : _addWeb,
                  icon: loadingWeb
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.language_rounded),
                  label: const Text('Web page'),
                ),
              ),
            ],
          ),
          if (item != null) ...[
            const SizedBox(height: 20),
            Row(
              children: [
                if (item.isBox)
                  IconButton(
                    tooltip: 'Center on screen',
                    icon: const Icon(Icons.center_focus_strong_rounded),
                    onPressed: () {
                      item.x = (1 - item.size * item.aspect * 9 / 16) / 2;
                      item.y = (1 - item.size) / 2;
                      overlay.save();
                    },
                  )
                else
                  const Icon(Icons.photo_size_select_large_rounded, size: 20),
                Expanded(
                  child: Slider(
                    value: item.size.clamp(0.02, item.isBox ? 1.0 : 0.3),
                    min: 0.02,
                    max: item.isBox ? 1.0 : 0.3,
                    onChanged: (v) => setState(() => item.size = v),
                    onChangeEnd: (_) => overlay.save(),
                  ),
                ),
              ],
            ),
            if (!item.isBox) ...[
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
                if (item.isWeb)
                  TextButton.icon(
                    onPressed: () async {
                      setState(() => loadingWeb = true);
                      await overlay.refreshWeb();
                      imageCache.clear();
                      if (mounted) setState(() => loadingWeb = false);
                    },
                    icon: const Icon(Icons.refresh_rounded),
                    label: const Text('Reload'),
                  ),
                if (!item.isBox)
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
    );
  }
}
