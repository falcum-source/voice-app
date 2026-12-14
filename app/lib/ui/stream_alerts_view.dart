// Settings → Stream to Twitch or YouTube → Alerts (iPhone): pop-ups on the stream from Streamlabs (stream_alerts.dart).
import 'dart:async';
import 'dart:io';

import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../stream_alerts.dart';
import '../stream_out.dart';
import 'settings_screen.dart' show SettingsPage, SettingsSection;
import 'motion.dart';
import 'theme.dart';

class StreamAlertsScreen extends StatefulWidget {
  const StreamAlertsScreen({super.key});

  @override
  State<StreamAlertsScreen> createState() => _StreamAlertsScreenState();
}

class _StreamAlertsScreenState extends State<StreamAlertsScreen> {
  final alerts = StreamAlerts.instance;
  final out = StreamOut.instance;
  final tokenField = TextEditingController();
  bool showToken = false;
  String? picturePath;

  static const colors = [0xFF9B6BFF, 0xFF4DC3FF, 0xFF4DE07A, 0xFFFFB020, 0xFFFF4D4D, 0xFFFF6BD5, 0xFFFFFFFF];

  @override
  void initState() {
    super.initState();
    alerts.addListener(_changed);
    out.addListener(_changed);
    unawaited(() async {
      await alerts.load();
      tokenField.text = alerts.token;
      picturePath = (await alerts.pictureFile()).path;
      _changed();
    }());
  }

  @override
  void dispose() {
    alerts.removeListener(_changed);
    out.removeListener(_changed);
    tokenField.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _signIn() async {
    final problem = await alerts.signInWithStreamlabs();
    if (!mounted) return;
    tokenField.text = alerts.token;
    if (problem != null) showMessage(context, problem);
  }

  Future<void> _pickPicture() async {
    final XFile? file;
    try {
      file = await ImagePicker().pickImage(source: ImageSource.gallery);
    } catch (_) {
      return;
    }
    if (file == null) return;
    // A new file each time, so the preview shows the new picture.
    imageCache.clear();
    if (!await alerts.setPicture(file.path) && mounted) showMessage(context, 'That picture couldn’t be opened.');
  }

  Future<void> _editText(AlertKind kind) async {
    final field = TextEditingController(text: alerts.texts[kind.key] ?? kind.text);
    final text = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(kind.label),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(controller: field, autofocus: true, maxLines: 2, minLines: 1),
            const SizedBox(height: 8),
            Text('{name}: who it is · {amount}: how much · {months}: months subscribed',
                style: TextStyle(color: mutedText, fontSize: 12)),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, kind.text), child: const Text('Default')),
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, field.text), child: const Text('Done')),
        ],
      ),
    );
    field.dispose();
    if (text != null && text.trim().isNotEmpty) await alerts.save(kind: kind.key, text: text.trim());
  }

  @override
  Widget build(BuildContext context) {
    final busy = out.on;
    return SettingsPage(
      title: 'Alerts',
      builder: () => [
        SettingsSection('Streamlabs', [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (alerts.token.isNotEmpty)
                  Row(
                    children: [
                      const Icon(Icons.check_circle_rounded, color: Color(0xFF80F5D2), size: 20),
                      const SizedBox(width: 8),
                      const Expanded(child: Text('Connected to Streamlabs')),
                      TextButton(
                        onPressed: busy
                            ? null
                            : () {
                                tokenField.clear();
                                alerts.save(token: '');
                              },
                        child: const Text('Disconnect'),
                      ),
                    ],
                  )
                else
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF80F5D2),
                      foregroundColor: const Color(0xFF09161D),
                    ),
                    onPressed: busy ? null : _signIn,
                    icon: const Icon(Icons.login_rounded),
                    label: const Text('Sign in with Streamlabs'),
                  ),
                const SizedBox(height: 12),
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: Text('Or paste your socket token', style: TextStyle(color: mutedText, fontSize: 13)),
                  children: [
                TextField(
                  controller: tokenField,
                  enabled: !busy,
                  obscureText: !showToken,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: InputDecoration(
                    labelText: 'Socket API token',
                    helperText: 'streamlabs.com → Settings → API Settings → API Tokens → Your Socket API Token. '
                        'Connect your Twitch or YouTube channel in Streamlabs first.',
                    helperMaxLines: 4,
                    suffixIcon: IconButton(
                      tooltip: showToken ? 'Hide' : 'Show',
                      icon: MotionIcon(showToken ? Icons.visibility_off_outlined : Icons.visibility_outlined),
                      onPressed: () => setState(() => showToken = !showToken),
                    ),
                  ),
                  onChanged: (v) => alerts.save(token: v),
                ),
                  ],
                ),
                const SizedBox(height: 16),
                OutlinedButton.icon(
                  onPressed: out.state == 'live' ? out.testAlert : null,
                  icon: const Icon(Icons.notifications_active_outlined),
                  label: const Text('Show a test alert on the stream'),
                ),
                const SizedBox(height: 6),
                Text(
                  out.state == 'live'
                      ? 'It shows on the stream in a moment.'
                      : 'While you’re live. Changes here apply from your next stream.',
                  style: TextStyle(color: mutedText, fontSize: 12),
                ),
              ],
            ),
          ),
        ]),
        SettingsSection('Look', [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      width: 56,
                      height: 56,
                      decoration: BoxDecoration(
                        color: Colors.white10,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: alerts.hasPicture && picturePath != null
                          ? Image.file(File(picturePath!), fit: BoxFit.contain)
                          : const Icon(Icons.image_outlined),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text('Picture on the pop-up', style: TextStyle(color: mutedText)),
                    ),
                    TextButton(onPressed: _pickPicture, child: Text(alerts.hasPicture ? 'Change' : 'Add')),
                    if (alerts.hasPicture)
                      IconButton(
                        tooltip: 'Remove',
                        onPressed: () => alerts.setPicture(null),
                        icon: const Icon(Icons.close_rounded),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 10,
                  children: [
                    for (final c in colors)
                      GestureDetector(
                        onTap: () => alerts.save(color: c),
                        child: Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(
                            color: Color(c),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: alerts.color == c ? Colors.white : Colors.white24,
                              width: alerts.color == c ? 3 : 1,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'top', label: Text('Top')),
                    ButtonSegment(value: 'center', label: Text('Middle')),
                    ButtonSegment(value: 'bottom', label: Text('Bottom')),
                  ],
                  selected: {alerts.position},
                  onSelectionChanged: (p) => alerts.save(position: p.first),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Text('Shown for ${alerts.duration} s'),
                    Expanded(
                      child: Slider(
                        value: alerts.duration.toDouble().clamp(3, 15),
                        min: 3,
                        max: 15,
                        divisions: 12,
                        onChanged: (v) => alerts.save(duration: v.round()),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ]),
        SettingsSection('Which alerts', [
          for (final k in alertKinds)
            ListTile(
              title: Text(k.label),
              subtitle: Text(alerts.texts[k.key] ?? k.text, maxLines: 1, overflow: TextOverflow.ellipsis),
              onTap: () => _editText(k),
              trailing: Switch(
                value: alerts.enabled[k.key] ?? true,
                onChanged: (v) => alerts.save(kind: k.key, on: v),
              ),
            ),
        ]),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 4),
          child: Text(
            'Tap an alert to change its text. Your token stays on this phone.',
            style: TextStyle(color: mutedText, fontSize: 12),
          ),
        ),
      ],
    );
  }
}
