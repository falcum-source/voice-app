import 'package:material_ui/material_ui.dart';

import '../api.dart' show MyChannels;
import '../stream_chat.dart';
import 'theme.dart';

/// Only sample messages are drawn in Flutter. Each encoder draws the live messages itself.
class ChatPreview extends StatelessWidget {
  const ChatPreview(this.chat, this.w, this.h, {super.key, this.move, this.linked});
  final StreamChat chat;
  final double w, h;
  final VoidCallback? move;
  final MyChannels? linked;

  @override
  Widget build(BuildContext context) {
    const samples = ['Nice shot!', 'Hello from Belgium 👋', 'What a save!', 'GG 🎉', 'One more round?', 'Let’s go!'];
    final style = TextStyle(
      fontSize: h * chat.size / 1080,
      fontFamily: [null, 'serif', 'monospace'][chat.font],
      fontWeight: FontWeight.values[chat.weight - 1],
      color: Colors.white,
      height: 1.24,
      shadows: chat.shadow ? const [Shadow(color: Colors.black, blurRadius: 2)] : null,
    );
    return Positioned(
      left: chat.x * w,
      top: chat.y * h,
      width: chat.width * w,
      height: chat.height * h,
      child: IgnorePointer(
        ignoring: move == null,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanUpdate: (d) {
            chat.x += d.delta.dx / w;
            chat.y += d.delta.dy / h;
            chat.fit();
            move?.call();
          },
          child: Container(
            decoration: BoxDecoration(border: move == null ? null : Border.all(color: Colors.lightBlueAccent)),
            child: ListView.builder(
              reverse: true,
              padding: EdgeInsets.zero,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: chat.count,
              itemBuilder: (_, i) {
                final yt = chat.automatic
                    ? linked?.youtube != null && (linked?.twitch == null || i.isOdd)
                    : chat.youtube.isNotEmpty && (chat.twitch.isEmpty || i.isOdd);
                return ColoredBox(
                  color: Colors.black.withAlpha((chat.background * 2.55).round()),
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: h * .006, vertical: h * .002),
                    child: RichText(
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      text: TextSpan(
                        style: style,
                        children: [
                          TextSpan(
                            style: TextStyle(color: Color(yt ? 0xFFFF7373 : 0xFFBA91FF)),
                            text:
                                '${chat.sources ? (yt ? 'YT  ' : 'TW  ') : ''}${chat.names ? (i.isOdd ? 'Kai: ' : 'Nova: ') : ''}',
                          ),
                          TextSpan(text: samples[i % samples.length]),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class StreamChatScreen extends StatefulWidget {
  const StreamChatScreen({super.key, required this.initial, this.linked});
  final MyChannels? linked;
  final StreamChat initial;
  @override
  State<StreamChatScreen> createState() => _StreamChatScreenState();
}

class _StreamChatScreenState extends State<StreamChatScreen> {
  late StreamChat chat = widget.initial;
  late final twitch = TextEditingController(text: chat.twitch);
  late final youtube = TextEditingController(text: chat.youtube);

  @override
  void dispose() {
    twitch.dispose();
    youtube.dispose();
    super.dispose();
  }

  String get linkedSummary {
    final linked = widget.linked;
    if (linked == null) return 'Linked channels will be checked when you go live.';
    final names = [
      if (linked.twitch != null) 'Twitch · ${linked.twitch}',
      if (linked.youtube != null) 'YouTube · ${linked.youtube}',
    ];
    return names.isEmpty ? 'No channels linked. Your stream will start without chat.' : names.join('  •  ');
  }

  Future<void> importLink() async {
    var link = '';
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Import JohnnyCyan v2'),
        content: TextField(
          autofocus: true,
          onChanged: (v) => link = v,
          decoration: const InputDecoration(hintText: 'Paste your overlay URL'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Import')),
        ],
      ),
    );
    if (!mounted || result != true) return;
    final imported = StreamChat.fromLink(link);
    if (imported == null) {
      showMessage(context, 'Use a chat.johnnycyan.com/v2/ link with a channel.');
      return;
    }
    setState(() {
      chat = imported;
      twitch.text = chat.twitch;
      youtube.text = chat.youtube;
    });
    showMessage(context, 'Imported channels and approximate text styling. Custom emotes and voice aren’t imported.');
  }

  Future<void> save() async {
    if (chat.enabled && !chat.automatic && chat.twitch.trim().isEmpty && chat.youtube.trim().isEmpty) {
      showMessage(context, 'Enter at least one chat channel.');
      return;
    }
    await chat.save();
    if (mounted) Navigator.pop(context, chat);
  }

  Widget toggle(String title, bool value, ValueChanged<bool> change) => ListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(title),
    trailing: Switch(value: value, onChanged: (v) => setState(() => change(v))),
  );

  Widget slider(String label, num value, double min, double max, ValueChanged<double> change, {int? divisions}) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label),
          Slider(
            value: value.toDouble(),
            min: min,
            max: max,
            divisions: divisions ?? (max - min).round(),
            onChanged: (v) => setState(() {
              change(v);
              chat.fit();
            }),
          ),
        ],
      );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('On-stream chat'),
      actions: [TextButton(onPressed: save, child: const Text('Save'))],
    ),
    body: SafeArea(
      child: Column(
        children: [
          if (MediaQuery.viewInsetsOf(context).bottom == 0)
            SizedBox(
              height: MediaQuery.sizeOf(context).height * .25,
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: LayoutBuilder(
                  builder: (_, box) => ColoredBox(
                    color: const Color(0xFF293145),
                    child: Stack(
                      children: [
                        const Center(
                          child: Text('Drag chat to move', style: TextStyle(color: Colors.white38)),
                        ),
                        ChatPreview(
                          chat,
                          box.maxWidth,
                          box.maxHeight,
                          linked: widget.linked,
                          move: () => setState(() {}),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                toggle('Show chat on stream', chat.enabled, (v) => chat.enabled = v),
                Text(
                  'Sample preview • Changes apply next stream. Destinova relays public chat to your viewers.',
                  style: TextStyle(color: mutedText, fontSize: 13),
                ),
                toggle('Use linked channels', chat.automatic, (v) => chat.automatic = v),
                if (chat.automatic)
                  Text(linkedSummary, style: TextStyle(color: mutedText, fontSize: 13))
                else ...[
                  Text('Leave either channel blank to hide it.', style: TextStyle(color: mutedText, fontSize: 13)),
                  TextButton(onPressed: importLink, child: const Text('Import link')),
                  TextField(
                    controller: twitch,
                    autocorrect: false,
                    decoration: const InputDecoration(labelText: 'Twitch channel'),
                    onChanged: (v) => setState(() => chat.twitch = v),
                  ),
                  TextField(
                    controller: youtube,
                    autocorrect: false,
                    decoration: const InputDecoration(labelText: 'YouTube @handle'),
                    onChanged: (v) => setState(() => chat.youtube = v),
                  ),
                ],
                const SizedBox(height: 24),
                slider('Width · ${(chat.width * 100).round()}%', chat.width * 100, 20, 95, (v) => chat.width = v / 100),
                slider(
                  'Height · ${(chat.height * 100).round()}%',
                  chat.height * 100,
                  15,
                  95,
                  (v) => chat.height = v / 100,
                ),
                slider('Up to ${chat.count} messages', chat.count, 1, 15, (v) => chat.count = v.round()),
                slider(
                  chat.seconds == 0 ? 'Keep until replaced' : 'Hide after ${chat.seconds}s',
                  chat.seconds,
                  0,
                  300,
                  (v) => chat.seconds = v.round(),
                  divisions: 60,
                ),
                Wrap(
                  spacing: 8,
                  children: [
                    for (var i = 0; i < StreamChat.fonts.length; i++)
                      ChoiceChip(
                        label: Text(StreamChat.fonts[i]),
                        selected: chat.font == i,
                        onSelected: (_) => setState(() => chat.font = i),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                slider('Text size · ${chat.size}px at 1080p', chat.size, 18, 60, (v) => chat.size = v.round()),
                slider('Weight · ${chat.weight * 100}', chat.weight, 4, 9, (v) => chat.weight = v.round()),
                slider(
                  'Black background · ${chat.background}%',
                  chat.background,
                  0,
                  100,
                  (v) => chat.background = v.round(),
                ),
                toggle('Text shadow', chat.shadow, (v) => chat.shadow = v),
                toggle('Animate new messages', chat.animate, (v) => chat.animate = v),
                toggle('Show names', chat.names, (v) => chat.names = v),
                toggle('Show platform labels', chat.sources, (v) => chat.sources = v),
                toggle('Show !commands', chat.commands, (v) => chat.commands = v),
                TextButton(
                  onPressed: () => setState(() {
                    chat = StreamChat()
                      ..enabled = chat.enabled
                      ..automatic = chat.automatic
                      ..twitch = twitch.text
                      ..youtube = youtube.text;
                  }),
                  child: const Text('Reset layout and style'),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
