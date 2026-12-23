// Settings → Stream to Twitch or YouTube → Alerts (iPhone): pop-ups on the stream from Streamlabs (stream_alerts.dart).
import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart' as files;
import 'package:audioplayers/audioplayers.dart';
import 'package:image_picker/image_picker.dart';

import 'package:material_ui/material_ui.dart';

import '../stream_alerts.dart';
import '../stream_out.dart';
import 'settings_screen.dart' show SettingsPage, SettingsSection;
import 'theme.dart';
import 'stream_source_controls.dart';

class StreamAlertsScreen extends StatefulWidget {
  const StreamAlertsScreen({super.key});

  @override
  State<StreamAlertsScreen> createState() => _StreamAlertsScreenState();
}

class _StreamAlertsScreenState extends State<StreamAlertsScreen> {
  final alerts = StreamAlerts.instance;
  final out = StreamOut.instance;
  final tokenField = TextEditingController();
  AudioPlayer? player;
  Timer? stopPreview;
  int replay = 0;
  bool showToken = false;
  AlertKind? selected;
  AlertProfile get profile => alerts.profile(selected);
  bool get supportsSpeech => selected == null || selected!.key == 'donation' || selected!.key == 'superchat';

  @override
  void initState() {
    super.initState();
    alerts.addListener(_changed);
    out.addListener(_changed);
    unawaited(() async {
      await alerts.load();
      await StreamOut.instance.scene.load();
      if (!mounted) return;
      tokenField.text = alerts.token;
      _changed();
    }());
  }

  @override
  void dispose() {
    alerts.removeListener(_changed);
    out.removeListener(_changed);
    stopPreview?.cancel();
    unawaited(player?.dispose());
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

  Future<void> _pickPicture({bool fromFiles = false}) async {
    final target = profile;
    try {
      final file = fromFiles
          ? await files.openFile(
              acceptedTypeGroups: const [
                files.XTypeGroup(label: 'Images', uniformTypeIdentifiers: ['public.image']),
              ],
            )
          : await ImagePicker().pickImage(source: ImageSource.gallery);
      if (file == null) return;
      if (!await target.setPicture(file.path)) throw const FormatException();
      await ResizeImage.resizeIfNeeded(300, null, FileImage(target.ownPicture)).evict();
      if (mounted) setState(() => replay++);
    } catch (_) {
      if (mounted) showMessage(context, 'Choose an image or GIF up to 5 MB.');
    }
  }

  Future<void> _pickAudio() async {
    final target = profile;
    try {
      final file = await files.openFile(
        acceptedTypeGroups: const [
          files.XTypeGroup(label: 'Audio', uniformTypeIdentifiers: ['public.audio']),
        ],
      );
      if (file == null) return;
      if (!const ['mp3', 'wav', 'm4a'].contains(file.name.split('.').last.toLowerCase()) ||
          await file.length() > 5 * 1024 * 1024) {
        throw const FormatException();
      }
      await target.soundFile.writeAsBytes(await file.readAsBytes());
      await target.save(sound: 'Custom', customName: file.name);
    } catch (_) {
      if (mounted) showMessage(context, 'Choose an MP3, WAV or M4A up to 5 MB.');
    }
  }

  Future<void> _preview() async {
    setState(() => replay++);
    try {
      stopPreview?.cancel();
      final target = profile;
      await player?.stop();
      final bytes = await target.audioBytes();
      if (bytes != null && mounted && target == profile) {
        final preview = player ??= AudioPlayer();
        await preview.play(BytesSource(bytes), volume: profile.volume / 100);
        if (mounted) stopPreview = Timer(const Duration(seconds: 5), preview.stop);
      }
    } catch (_) {
      if (mounted) showMessage(context, 'Couldn’t play this sound.');
    }
  }

  Widget _sample() {
    return Container(
      alignment: Alignment.center,
      constraints: const BoxConstraints(minHeight: 194),
      padding: const EdgeInsets.all(16),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF283424), Color(0xFF111411), Color(0xFF20291E)],
        ),
      ),
      child: TweenAnimationBuilder<double>(
        key: ValueKey((selected, profile.style, replay)),
        tween: Tween(begin: 0, end: 1),
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeOut,
        builder: (_, v, child) => Opacity(
          opacity: v,
          child: Transform.translate(offset: Offset(0, 12 * (1 - v)), child: child),
        ),
        child: AlertSample(style: profile.style, picturePath: profile.picture?.path, kind: selected),
      ),
    );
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
            Text(
              '{name}: who it is · {amount}: how much · {months}: months subscribed',
              style: TextStyle(color: mutedText, fontSize: 12),
            ),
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
    final event = selected;
    final enabled = alerts.enabled[event?.key] ?? true;
    return SettingsPage(
      title: 'Alerts',
      builder: () => [
        SettingsSection('Customise', [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                isExpanded: true,
                value: event?.key ?? '',
                items: [
                  const DropdownMenuItem(value: '', child: Text('Shared defaults')),
                  for (final k in alertKinds)
                    DropdownMenuItem(
                      value: k.key,
                      child: Row(
                        children: [
                          Expanded(child: Text(k.label, overflow: TextOverflow.ellipsis)),
                          if (alerts.enabled[k.key] == false)
                            const Icon(Icons.notifications_off_outlined, size: 18)
                          else if (alerts.profile(k).customised)
                            const Icon(Icons.tune_rounded, size: 18),
                        ],
                      ),
                    ),
                ],
                onChanged: (key) {
                  stopPreview?.cancel();
                  unawaited(player?.stop());
                  setState(() => selected = alertKinds.where((k) => k.key == key).firstOrNull);
                },
              ),
            ),
          ),
          if (event != null)
            ListTile(
              title: const Text('Alert text'),
              subtitle: Text(alerts.texts[event.key] ?? event.text, maxLines: 2, overflow: TextOverflow.ellipsis),
              leading: const Icon(Icons.edit_outlined),
              onTap: () => _editText(event),
              trailing: Switch(
                value: enabled,
                onChanged: (on) => alerts.save(kind: event.key, on: on),
              ),
            ),
          if (event != null && profile.customised)
            TextButton.icon(
              icon: const Icon(Icons.restore_rounded),
              label: const Text('Restore shared settings'),
              onPressed: () async {
                final target = profile;
                final reset = await showDialog<bool>(
                  context: context,
                  builder: (context) => AlertDialog(
                    title: const Text('Restore shared settings?'),
                    content: Text(
                      'Remove custom media and styling for ${event.label}? Your alert text and on/off setting will stay.',
                    ),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
                      FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Restore')),
                    ],
                  ),
                );
                if (reset == true) await target.reset();
              },
            )
          else
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                event == null
                    ? 'Select an event above to give it a different look or sound.'
                    : 'Using shared settings. Changes here apply only to this event.',
                style: const TextStyle(color: mutedText, fontSize: 12),
              ),
            ),
        ]),
        SettingsSection(event == null ? 'Default preview' : 'Event preview', [
          _sample(),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  alignment: WrapAlignment.center,
                  children: [
                    for (final style in alertStyles)
                      ChoiceChip(
                        label: Text(style),
                        selected: profile.style == style,
                        showCheckmark: false,
                        onSelected: (_) => profile.save(style: style),
                      ),
                  ],
                ),
                TextButton.icon(
                  onPressed: busy
                      ? (out.state == 'live' && enabled ? () => out.testAlert(event?.key) : null)
                      : _preview,
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: Text(busy ? 'Test on stream' : 'Replay with sound'),
                ),
                if (busy)
                  const Text(
                    'Live tests use the settings from the start of this stream.',
                    style: TextStyle(color: mutedText, fontSize: 12),
                  ),
              ],
            ),
          ),
        ]),
        SettingsSection('Colours', [Padding(padding: const EdgeInsets.all(12), child: SourceColours(kind: event))]),
        SettingsSection('Image & placement', [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    TextButton.icon(
                      onPressed: _pickPicture,
                      icon: const Icon(Icons.image_outlined),
                      label: const Text('Photos'),
                    ),
                    TextButton.icon(
                      onPressed: () => _pickPicture(fromFiles: true),
                      icon: const Icon(Icons.folder_outlined),
                      label: const Text('Image / GIF'),
                    ),
                    if (event != null && profile.hasOwnPicture)
                      TextButton(onPressed: profile.inheritPicture, child: const Text('Use shared image')),
                    if (profile.picture != null)
                      IconButton(
                        tooltip: 'Remove image',
                        onPressed: () => profile.setPicture(null),
                        icon: const Icon(Icons.close_rounded),
                      ),
                  ],
                ),
                if (StreamOut.instance.scene.source('alerts') case final item?) SourcePosition(item, kind: event, scene: StreamOut.instance.scene),
                Row(
                  children: [
                    Text('Shown for ${profile.duration} s'),
                    Expanded(
                      child: Slider(
                        value: profile.duration.toDouble().clamp(3, 15),
                        min: 3,
                        max: 15,
                        divisions: 12,
                        onChanged: (v) => profile.save(duration: v.round()),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ]),
        SettingsSection(supportsSpeech ? 'Sound & speech' : 'Sound', [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                Wrap(
                  spacing: 8,
                  children: [
                    for (final sound in ['Off', 'Chime', 'Custom'])
                      ChoiceChip(
                        label: Text(sound),
                        showCheckmark: false,
                        selected: profile.sound == sound,
                        onSelected: (_) =>
                            sound == 'Custom' && profile.customName.isEmpty ? _pickAudio() : profile.save(sound: sound),
                      ),
                  ],
                ),
                if (profile.sound == 'Custom')
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(profile.activeName, overflow: TextOverflow.ellipsis),
                    subtitle: const Text('First 5 seconds · Tap to change'),
                    onTap: _pickAudio,
                  ),
                if (profile.sound != 'Off' || (supportsSpeech && profile.speech))
                  Row(
                    children: [
                      const Icon(Icons.volume_up_outlined),
                      Expanded(
                        child: Slider(
                          value: profile.volume.toDouble(),
                          max: 100,
                          onChanged: (v) => profile.save(volume: v.round()),
                        ),
                      ),
                      Text('${profile.volume}%'),
                    ],
                  ),
              ],
            ),
          ),
          if (supportsSpeech)
            SwitchListTile(
              title: const Text('Donation text-to-speech'),
              subtitle: const Text('Reads donation and Super Chat messages on stream. Viewer text is unfiltered.'),
              value: profile.speech,
              onChanged: (v) => profile.save(speech: v),
            ),
        ]),
        if (event == null)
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
                          helperText:
                              'streamlabs.com → Settings → API Settings → API Tokens → Your Socket API Token. '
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
                ],
              ),
            ),
          ]),
      ],
    );
  }
}

/// Shared between the settings preview and the 16:9 layout editor.
class AlertSample extends StatelessWidget {
  const AlertSample({super.key, required this.style, this.picturePath, this.kind});
  final String style;
  final String? picturePath;
  final AlertKind? kind;

  @override
  Widget build(BuildContext context) {
    final alerts = StreamAlerts.instance;
    Color paint(StreamColour part) => Color(alerts.profile(kind).colour(part, previewStyle: style));
    final accent = paint(StreamColour.color);
    final classic = style == 'Classic', minimal = style == 'Minimal', neon = style == 'Neon';
    final art = SizedBox.square(
      dimension: classic ? 74 : 42,
      child: picturePath != null
          ? Image.file(File(picturePath!), cacheWidth: 300, fit: BoxFit.contain)
          : Icon(Icons.favorite_rounded, color: accent, size: classic ? 58 : 30),
    );
    final event = kind ?? alertKinds.last;
    final amount = switch (event.key) {
      'raid' => '24',
      'bits' => '100',
      _ => r'$5.00',
    };
    final title = (alerts.texts[event.key] ?? event.text)
        .replaceAll('{name}', 'Nova')
        .replaceAll('{amount}', amount)
        .replaceAll('{months}', '3');
    final words = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: classic ? CrossAxisAlignment.center : CrossAxisAlignment.start,
      children: [
        Text(
          title,
          textAlign: classic ? TextAlign.center : TextAlign.left,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: paint(StreamColour.title), fontWeight: FontWeight.w800, fontSize: 16),
        ),
        if (!minimal && const ['donation', 'superchat', 'bits', 'subscription'].contains(event.key))
          Text('Love the stream!', style: TextStyle(color: paint(StreamColour.message), fontSize: 13)),
      ],
    );
    return classic
        ? Column(mainAxisSize: MainAxisSize.min, children: [art, words])
        : Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: paint(StreamColour.background).withAlpha(235),
              borderRadius: BorderRadius.circular(minimal ? 48 : 16),
              border: neon ? Border.all(color: paint(StreamColour.border), width: 2) : null,
              boxShadow: neon ? [BoxShadow(color: paint(StreamColour.border).withAlpha(100), blurRadius: 16)] : null,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.max,
              children: [
                art,
                const SizedBox(width: 10),
                Flexible(child: words),
              ],
            ),
          );
  }
}
