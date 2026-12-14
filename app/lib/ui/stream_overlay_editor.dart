// Settings → Stream to Twitch or YouTube → Scenes (mobile): place pictures and text on the stream, on a 16:9 preview
// of it (see stream_overlay.dart).
import 'dart:io';

import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../stream_overlay.dart';
import '../stream_out.dart';
import '../audio_mode.dart' show isIOS;
import 'scene_canvas.dart';
import 'theme.dart';
import '../stream_alerts.dart';
import '../twitch_sign_in.dart';
import 'stream_alerts_view.dart';
import 'stream_source_controls.dart';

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
  const StreamLayoutPanel({super.key, this.scene, this.beside, this.onBeside});

  final StreamOverlay? scene;
  // The other layout when streaming wide and vertical together: its preview sits next to this one, at the same
  // height (wide on the left), and tapping it edits that one instead.
  final StreamOverlay? beside;
  final VoidCallback? onBeside;

  @override
  State<StreamLayoutPanel> createState() => _StreamLayoutPanelState();
}

class _StreamLayoutPanelState extends State<StreamLayoutPanel> {
  late final overlay = widget.scene ?? StreamOverlay.instance;
  OverlayItem? selected;
  String? folder;
  late (String, bool, ReplayLayout) _lastStream;

  // Only these fields affect the live controls. Repainting the whole
  // scene for bitrate and replay counters can interrupt editing.
  (String, bool, ReplayLayout) get _streamControls {
    final out = StreamOut.instance;
    return (out.state, out.localOnly, out.layout);
  }

  void _streamChanged() {
    final next = _streamControls;
    if (next == _lastStream) return;
    _lastStream = next;
    _changed();
  }

  static const colors = [
    0xFFFFFFFF, 0xFF000000, 0xFFFF4D4D, 0xFFFFB020, 0xFFFFE14D, 0xFF4DE07A, 0xFF4DC3FF, 0xFF9B6BFF, 0xFFFF6BD5, //
  ];

  @override
  void initState() {
    super.initState();
    StreamAlerts.instance.addListener(_changed);
    TwitchAccount.instance.addListener(_changed);
    _lastStream = _streamControls;
    StreamOut.instance.addListener(_streamChanged);
    overlay.addListener(_changed);
    widget.beside?.addListener(_changed);
    () async {
      await overlay.load();
      await widget.beside?.load();
      await StreamAlerts.instance.load();
      folder = (await overlay.folder()).path;
      _changed();
    }();
  }

  @override
  void dispose() {
    StreamAlerts.instance.removeListener(_changed);
    TwitchAccount.instance.removeListener(_changed);
    StreamOut.instance.removeListener(_streamChanged);
    overlay.removeListener(_changed);
    widget.beside?.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<String?> _name(String title, String initial, {bool scene = false, bool rename = false}) {
    var value = initial;
    final form = GlobalKey<FormState>();
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Form(
          key: form,
          child: TextFormField(
            initialValue: initial,
            autofocus: true,
            maxLength: 48,
            onChanged: (v) => value = v,
            validator: (v) {
              final name = v?.trim().toLowerCase() ?? '';
              if (name.isEmpty) return 'Enter a name.';
              if (scene &&
                  overlay.scenes.any((s) => (!rename || s != overlay.active) && s.name.toLowerCase() == name)) {
                return 'That scene already exists.';
              }
              return null;
            },
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              if (form.currentState!.validate()) Navigator.pop(context, value.trim());
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  Future<void> _scene(String action) async {
    if (action == 'Delete') {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('Delete “${overlay.active.name}”?'),
          content: const Text('This removes the scene and all its sources.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
            TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete')),
          ],
        ),
      );
      if (confirmed == true && mounted) {
        selected = null;
        await overlay.deleteActive();
      }
      return;
    }
    final rename = action == 'Rename';
    final name = await _name('$action scene', rename ? overlay.active.name : '', scene: true, rename: rename);
    if (name == null || !mounted) return;
    if (rename) {
      overlay.active.name = name;
      await overlay.save();
    } else {
      selected = null;
      await overlay.create(name, duplicate: action == 'Duplicate');
    }
  }

  Future<void> _webcam([OverlayItem? item]) async {
    final form = GlobalKey<FormState>();
    var value = item?.url ?? '';
    final link = await showDialog<VdoNinjaLink>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Webcam via VDO.Ninja'),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('1. On a second phone or computer, open vdo.ninja and choose “Add your Camera to OBS”.'),
            const SizedBox(height: 12),
            const Text('2. Allow camera access, pick your camera and tap Start. Leave that page open and awake.'),
            const SizedBox(height: 12),
            const Text('3. Copy the OBS browser source link and send it privately to this phone. Paste it below.'),
            const SizedBox(height: 16),
            Form(
              key: form,
              child: TextFormField(
                initialValue: value,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: 'VDO.Ninja link',
                  hintText: 'https://vdo.ninja/?view=…',
                  errorMaxLines: 3,
                ),
                onChanged: (v) => value = v,
                validator: (v) =>
                    VdoNinjaLink.parse(v ?? '') == null ? 'Paste a VDO.Ninja link with a view or push ID.' : null,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Video only. The preview shows placement. Go live to see the feed. Add each webcam with its own link.',
              style: TextStyle(color: mutedText, fontSize: 13),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              if (form.currentState!.validate()) Navigator.pop(context, VdoNinjaLink.parse(value));
            },
            child: Text(item == null ? 'Add webcam' : 'Save'),
          ),
        ],
      ),
    );
    if (link == null || !mounted) return;
    if (item == null) {
      setState(() => selected = overlay.addCamera(link));
    } else {
      item.url = link.url;
      await overlay.save();
    }
  }

  bool applying = false;

  Future<void> _apply() async {
    setState(() => applying = true);
    final name = overlay.active.name;
    try {
      await StreamOut.instance.applyScene();
      if (mounted) showMessage(context, 'Sent “$name” to the stream.');
    } catch (_) {
      if (mounted) showMessage(context, 'Couldn’t send the scene. Check the stream and try again.');
    } finally {
      if (mounted) setState(() => applying = false);
    }
  }

  Widget _source(OverlayItem source) => Material(
    color: source == selected ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.14) : Colors.transparent,
    borderRadius: BorderRadius.circular(10),
    child: InkWell(
      onTap: () => setState(() => selected = source == selected ? null : source),
      child: Row(
        children: [
          IconButton(
            tooltip: source.visible ? 'Hide source' : 'Show source',
            icon: Icon(source.visible ? Icons.visibility_outlined : Icons.visibility_off_outlined, size: 20),
            onPressed: () {
              source.visible = !source.visible;
              overlay.save();
            },
          ),
          Icon(switch (source.kind) {
            'screen' => _screenIcon,
            'camera' => Icons.videocam_rounded,
            'image' => Icons.image_outlined,
            'web' => Icons.language_rounded,
            _ => Icons.text_fields_rounded,
          }, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              source.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: source.visible ? null : mutedText),
            ),
          ),
          for (final delta in [1, -1])
            IconButton(
              tooltip: delta == 1 ? 'Move up' : 'Move down',
              icon: Icon(delta == 1 ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down),
              onPressed: overlay.canMove(source, delta) ? () => overlay.move(source, delta) : null,
            ),
        ],
      ),
    ),
  );

  static IconData get _screenIcon =>
      OverlayItem.screenName.startsWith('iPhone') || OverlayItem.screenName.startsWith('Phone')
          ? Icons.smartphone_rounded
          : Icons.tablet_mac_rounded;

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
              'A browser overlay, like in OBS (laid out at ${overlay.webWidth}×${overlay.webHeight}). It’s drawn when you add it and again each '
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

  Future<void> _addSource() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final (kind, icon, title, detail) in [
              if (overlay.source('screen') == null)
                ('screen', _screenIcon, OverlayItem.screenName, 'What you’re sharing, live'),
              ('alerts', Icons.notifications_active_outlined, 'Alerts', 'Modern, Classic, Neon or Minimal'),
              ('chat', Icons.chat_bubble_outline_rounded, 'Twitch chat', 'Messages from your signed-in channel'),
              ('image', Icons.image_outlined, 'Picture', 'From your photo library'),
              ('text', Icons.text_fields_rounded, 'Text', 'A caption or channel name'),
              ('web', Icons.language_rounded, 'Web page or camera', 'Page snapshot or live VDO.Ninja link'),
            ])
              ListTile(
                leading: Icon(icon),
                title: Text(title),
                subtitle: Text(detail),
                trailing: overlay.source(kind)?.isLive == true ? const Text('Select') : null,
                onTap: () => Navigator.pop(context, kind),
              ),
          ],
        ),
      ),
    );
    if (!mounted || choice == null) return;
    switch (choice) {
      case 'image':
        await _addImage();
      case 'text':
        await _editText();
      case 'web':
        await _addWeb();
      case 'screen':
        setState(() => selected = overlay.addScreen());
      default:
        final item = overlay.addLive(choice);
        _fit(item);
        setState(() => selected = item);
        await overlay.save();
    }
  }

  void _editAlerts() => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const StreamAlertsScreen()));

  void _fit(OverlayItem item) {
    if (!item.isLive) return;
    item.size = item.size.clamp(.12, (overlay.aspect / item.aspect).clamp(.12, 1.0));
    item.x = item.x.clamp(0.0, (1 - item.size * item.aspect / overlay.aspect).clamp(0.0, 1.0));
    item.y = item.y.clamp(0.0, 1 - item.size);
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
    } else if (item.isLive) {
      final alerts = StreamAlerts.instance.defaults;
      child = SizedBox(
        width: item.size * h * item.aspect,
        height: item.size * h,
        child: MediaQuery.withNoTextScaling(
          child: FittedBox(
            child: SizedBox(
              width: 156 * item.aspect,
              height: 156,
              child: Center(
                child: item.kind == 'alerts'
                    ? FittedBox(
                        fit: BoxFit.scaleDown,
                        child: SizedBox(
                          width: 468,
                          child: AlertSample(style: alerts.style, picturePath: alerts.picture?.path),
                        ),
                      )
                    : Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final (name, message) in [
                            ('Max', 'Hey chat!'),
                            ('Luna', 'Nice play!'),
                            ('Nova', 'Love the stream!'),
                          ])
                            Container(
                              margin: const EdgeInsets.only(top: 4),
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: Color(alerts.colour(StreamColour.chatBackground)).withAlpha(209),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text.rich(
                                TextSpan(
                                  children: [
                                    TextSpan(
                                      text: '$name  ',
                                      style: TextStyle(
                                        color: Color(alerts.colour(StreamColour.chatName)),
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    TextSpan(
                                      text: message,
                                      style: TextStyle(color: Color(alerts.colour(StreamColour.chatText))),
                                    ),
                                  ],
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                      ),
              ),
            ),
          ),
        ),
      );
    } else if (item.isScreen) {
      // What the stream captures; the preview only shows where it goes.
      final height = item.size * h;
      child = Container(
        width: height * item.aspect,
        height: height,
        decoration: const BoxDecoration(
          gradient: LinearGradient(colors: [Color(0xFF2B3140), Color(0xFF151821)]),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(_screenIcon, color: Colors.white24),
                Text(item.label, style: const TextStyle(color: Colors.white24, fontSize: 18)),
              ],
            ),
          ),
        ),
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
              children: [
                const Icon(Icons.videocam_rounded, color: Color(0xFFC9F569)),
                Text(item.label, style: TextStyle(color: Colors.white70, fontSize: 12)),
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

  Widget _background(StreamOverlay scene) => scene.source('screen') != null
      ? const ColoredBox(color: Colors.black)
      : const DecoratedBox(
          decoration: BoxDecoration(gradient: LinearGradient(colors: [Color(0xFF2B3140), Color(0xFF151821)])),
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Padding(
                padding: EdgeInsets.all(8),
                child: Text('Your screen', style: TextStyle(color: Colors.white24, fontSize: 18)),
              ),
            ),
          ),
        );

  // This scene's preview, with the other layout's next to it at the same height when there is one.
  Widget _withBeside(Widget canvas) {
    final other = widget.beside;
    if (other == null) return canvas;
    final otherPreview = GestureDetector(
      onTap: widget.onBeside,
      child: Opacity(
        opacity: .6,
        child: AbsorbPointer(
          child: AspectRatio(
            aspectRatio: other.aspect,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SceneCanvas(
                items: other.items.where((source) => source.visible).toList(),
                selected: null,
                onSelect: (_) {},
                onSave: () {},
                buildLayer: _item,
                background: _background(other),
              ),
            ),
          ),
        ),
      ),
    );
    Widget labelled(Widget child, String label, {required bool editing}) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        child,
        const SizedBox(height: 4),
        Text(
          editing ? label : '$label · tap to edit',
          textAlign: TextAlign.center,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 12,
            color: editing ? null : mutedText,
            fontWeight: editing ? FontWeight.w700 : null,
          ),
        ),
      ],
    );
    final mine = labelled(canvas, overlay.vertical ? 'Vertical' : 'Wide', editing: true);
    final theirs = labelled(otherPreview, other.vertical ? 'Vertical' : 'Wide', editing: false);
    // Widths in proportion to the aspect ratios, so both previews are the same height.
    final wideFirst = !overlay.vertical;
    final (left, right) = wideFirst ? (mine, theirs) : (theirs, mine);
    final (leftAspect, rightAspect) = wideFirst ? (overlay.aspect, other.aspect) : (other.aspect, overlay.aspect);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(flex: (leftAspect * 1000).round(), child: left),
        const SizedBox(width: 8),
        Expanded(flex: (rightAspect * 1000).round(), child: right),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final item = selected != null && overlay.items.contains(selected) ? selected : null;
    if (folder == null) return const Center(child: CircularProgressIndicator());
    final out = StreamOut.instance;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                overlay.active.name,
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            IconButton(tooltip: 'New scene', onPressed: () => _scene('New'), icon: const Icon(Icons.add_rounded)),
            PopupMenuButton<String>(
              tooltip: 'Scene options',
              onSelected: _scene,
              itemBuilder: (_) => [
                for (final action in ['Rename', 'Duplicate', 'Delete'])
                  PopupMenuItem(
                    value: action,
                    enabled: action != 'Delete' || overlay.scenes.length > 1,
                    child: Text(action),
                  ),
              ],
            ),
          ],
        ),
        if (overlay.scenes.length > 1) ...[
          Wrap(
            spacing: 8,
            children: [
              for (final scene in overlay.scenes)
                ChoiceChip(
                  label: Text(scene.name, overflow: TextOverflow.ellipsis),
                  selected: overlay.active == scene,
                  onSelected: (_) {
                    selected = null;
                    overlay.select(scene);
                  },
                ),
            ],
          ),
          const SizedBox(height: 8),
        ],
        _withBeside(
          AspectRatio(
            aspectRatio: overlay.aspect,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SceneCanvas(
                items: overlay.items.where((source) => source.visible).toList(),
                selected: item,
                onSelect: (layer) => setState(() => selected = layer),
                onSave: overlay.save,
                buildLayer: _item,
                // A scene with the screen as a source shows black around it, as the stream does.
                background: _background(overlay),
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        if (out.on && !out.localOnly && identical(overlay, out.scene)) ...[
          FilledButton.icon(
            onPressed: applying || out.state != 'live' ? null : _apply,
            icon: const Icon(Icons.live_tv_rounded),
            label: Text(applying ? 'Sending…' : 'Apply scene to stream'),
          ),
          Text(
            'Only applied changes go live. Your screen is still being shared.',
            style: TextStyle(color: mutedText, fontSize: 12),
          ),
        ],
        const SizedBox(height: 12),
        const Text('Sources', style: TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            if (!StreamOut.instance.dual || !overlay.vertical) FilledButton.tonalIcon(
              onPressed: loadingWeb ? null : _addSource,
              icon: const Icon(Icons.add_rounded),
              label: const Text('Add source'),
            ),
            FilledButton.tonalIcon(
              onPressed: _webcam,
              icon: const Icon(Icons.videocam_rounded),
              label: const Text('Webcam'),
            ),
            FilledButton.tonalIcon(
              onPressed: _addImage,
              icon: const Icon(Icons.image_outlined),
              label: const Text('Picture'),
            ),
            FilledButton.tonalIcon(
              onPressed: _editText,
              icon: const Icon(Icons.text_fields_rounded),
              label: const Text('Text'),
            ),
            if (isIOS)
              FilledButton.tonalIcon(
                onPressed: loadingWeb ? null : _addWeb,
                icon: loadingWeb
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.language_rounded),
                label: const Text('Web page'),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          overlay.items.every((i) => i.isScreen)
              ? 'Add a source over your screen. The selected scene is used when you go live.'
              : 'Drag to move. Pinch to resize. Top sources appear in front. The screen and webcams stay behind '
                    'other sources. Select a source to stretch it full screen.',
          style: TextStyle(color: mutedText, fontSize: 12),
        ),
        for (final source in overlay.items.reversed) _source(source),
        if (item != null) ...[
          const SizedBox(height: 20),
          Row(
            children: [
              if (item.isBox)
                IconButton(
                  tooltip: 'Center on screen',
                  icon: const Icon(Icons.center_focus_strong_rounded),
                  onPressed: () {
                    item.x = (1 - item.size * item.aspect / overlay.aspect) / 2;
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
                  onChanged: (v) => setState(() { item.size = v; _fit(item); }),
                  onChangeEnd: (_) => overlay.save(),
                ),
              ),
            ],
          ),
          if (item.kind == 'chat') ...[const SourceColours(chat: true), SourcePosition(item, scene: overlay)],
          if (item.kind == 'alerts') ...[
            TextButton.icon(onPressed: _editAlerts, icon: const Icon(Icons.tune_rounded), label: const Text('Edit alerts')),
            SourcePosition(item, scene: overlay),
          ],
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
          Wrap(
            children: [
              if (item.canFill)
                TextButton.icon(
                  // A source that already fills the stream (the screen at first) has nowhere to go back to.
                  onPressed: overlay.isFull(item) && item.before == null ? null : () => overlay.toggleFull(item),
                  icon: Icon(
                    overlay.isFull(item) && item.before != null
                        ? Icons.fullscreen_exit_rounded
                        : Icons.fullscreen_rounded,
                  ),
                  label: Text(overlay.isFull(item) && item.before != null ? 'Exit full screen' : 'Full screen'),
                ),
              if (item.isCamera)
                TextButton.icon(
                  onPressed: () => _webcam(item),
                  icon: const Icon(Icons.link),
                  label: const Text('Edit link'),
                ),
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
                onPressed: () async {
                  final name = await _name('Rename source', item.name);
                  if (name == null) return;
                  item.name = name;
                  await overlay.save();
                },
                icon: const Icon(Icons.drive_file_rename_outline),
                label: const Text('Rename'),
              ),
              if (!overlay.screenLocked(item)) TextButton.icon(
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
