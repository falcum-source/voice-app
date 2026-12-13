// Polls in a server's channels: the dialog that makes one (from the + by the message box), and the card a poll
// message shows as: its options with their votes as bars, yours highlighted, and how long it has left.
// Not in DMs and group chats: they are end-to-end encrypted, and a poll's question and options wouldn't be.

import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../chat.dart';
import '../visible_timer.dart';
import 'theme.dart';
import 'window_active.dart' show windowShown;

const _maxOptions = 10;

/// How long a new poll can run: (label, duration; null for no end).
const _durations = <(String, Duration?)>[
  ('1 hour', Duration(hours: 1)),
  ('1 day', Duration(days: 1)),
  ('3 days', Duration(days: 3)),
  ('1 week', Duration(days: 7)),
  ('No end', null),
];

/// Asks for a poll's question, options and settings, then starts it in [chat].
Future<void> showPollDialog(BuildContext context, ChannelChat chat) =>
    showAppDialog<void>(context: context, builder: (context) => _PollDialog(chat));

class _PollDialog extends StatefulWidget {
  const _PollDialog(this.chat);
  final ChannelChat chat;

  @override
  State<_PollDialog> createState() => _PollDialogState();
}

class _PollDialogState extends State<_PollDialog> {
  final question = TextEditingController();
  final options = [TextEditingController(), TextEditingController()];
  bool multi = false;
  Duration? duration = const Duration(days: 1);
  bool sending = false;

  @override
  void dispose() {
    question.dispose();
    for (final o in options) {
      o.dispose();
    }
    super.dispose();
  }

  List<String> get _filled => [
    for (final o in options)
      if (o.text.trim().isNotEmpty) o.text.trim(),
  ];

  bool get _ready => question.text.trim().isNotEmpty && _filled.length >= 2 && !sending;

  Future<void> _send() async {
    final filled = _filled;
    if (filled.map((o) => o.toLowerCase()).toSet().length != filled.length) {
      return showMessage(context, 'Each option must be different.');
    }
    setState(() => sending = true);
    try {
      await widget.chat.sendPoll(question: question.text.trim(), options: filled, multi: multi, duration: duration);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        setState(() => sending = false);
        showError(context, e);
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Create a poll'),
    content: SizedBox(
      width: 420,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: question,
              autofocus: true,
              maxLength: 300,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Question', counterText: ''),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            for (final (i, option) in options.indexed)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: option,
                        maxLength: 80,
                        textCapitalization: TextCapitalization.sentences,
                        decoration: InputDecoration(labelText: 'Option ${i + 1}', counterText: ''),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                    // Two options are the least a poll can have, so those can't be taken away.
                    if (options.length > 2)
                      IconButton(
                        tooltip: 'Remove option',
                        icon: const Icon(Icons.close, size: 18),
                        onPressed: () => setState(() => options.removeAt(i).dispose()),
                      ),
                  ],
                ),
              ),
            if (options.length < _maxOptions)
              TextButton.icon(
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Add an option'),
                onPressed: () => setState(() => options.add(TextEditingController())),
              ),
            const SizedBox(height: 8),
            AppSwitchTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Allow several answers'),
              value: multi,
              onChanged: (value) => setState(() => multi = value),
            ),
            const SizedBox(height: 4),
            const Text('Ends after', style: TextStyle(fontSize: 13, color: mutedText)),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final (label, value) in _durations)
                  ChoiceChip(
                    label: Text(label),
                    selected: duration == value,
                    onSelected: (_) => setState(() => duration = value),
                  ),
              ],
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(onPressed: _ready ? _send : null, child: const Text('Send poll')),
    ],
  );
}

/// A poll message: the question, each option as a bar filled by its share of the votes (yours marked), how many
/// voted and how long it has left. Tapping an option votes for it (again: takes the vote back). Its creator can end it.
class PollCard extends StatefulWidget {
  const PollCard(this.message, {super.key, required this.chat});
  final ChatMessage message;
  final ChannelChat chat;

  @override
  State<PollCard> createState() => _PollCardState();
}

class _PollCardState extends State<PollCard> {
  // Redraws now and then so "ends in…" counts down, and the poll shows as ended once its time is up even if nothing
  // else changes in the channel.
  late final VisibleTimer _tick;

  @override
  void initState() {
    super.initState();
    _tick = VisibleTimer(windowShown, const Duration(seconds: 30), () {
      if (widget.message.poll?.isOver ?? true) _tick.shown = false;
      if (mounted) setState(() {});
    }, refreshOnResume: true);
  }

  @override
  void dispose() {
    _tick.dispose();
    super.dispose();
  }

  Future<void> _vote(int option) async {
    try {
      await widget.chat.votePoll(widget.message, option);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _end() async {
    try {
      await widget.chat.endPoll(widget.message);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  /// "Ends in 3h", "Ends in 2d"… or "Ended".
  static String _timeLeft(Poll poll) {
    if (poll.isOver) return 'Ended';
    final end = poll.endsAt;
    if (end == null) return 'No end';
    final left = end.difference(DateTime.now());
    if (left.inDays >= 1) return 'Ends in ${left.inDays}d ${left.inHours % 24}h';
    if (left.inHours >= 1) return 'Ends in ${left.inHours}h ${left.inMinutes % 60}m';
    return 'Ends in ${left.inMinutes < 1 ? 1 : left.inMinutes}m';
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.message;
    final poll = m.poll!;
    final over = poll.isOver;
    final total = poll.options.fold(0, (n, o) => n + o.votes);
    final top = poll.options.fold(0, (n, o) => o.votes > n ? o.votes : n);
    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 240, maxWidth: 360),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(Icons.poll_outlined, size: 16, color: accent),
              const SizedBox(width: 6),
              Text(
                poll.multi ? 'Poll · pick any' : 'Poll',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: accent),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            poll.question,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: Colors.white),
          ),
          const SizedBox(height: 8),
          for (final (i, option) in poll.options.indexed)
            _OptionBar(
              option,
              share: total == 0 ? 0 : option.votes / total,
              // Once it's over, the winning options stand out.
              winning: over && option.votes > 0 && option.votes == top,
              multi: poll.multi,
              onTap: over || m.pending ? null : () => _vote(i),
            ),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: Text(
                  '${poll.voters} ${poll.voters == 1 ? 'vote' : 'votes'} · ${_timeLeft(poll)}',
                  style: const TextStyle(fontSize: 12, color: mutedText),
                ),
              ),
              if (m.mine && !over)
                TextButton(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    textStyle: const TextStyle(fontSize: 12),
                  ),
                  onPressed: _end,
                  child: const Text('End poll'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _OptionBar extends StatelessWidget {
  const _OptionBar(this.option, {required this.share, required this.winning, required this.multi, this.onTap});
  final PollOption option;

  /// Its part of all the votes, 0–1.
  final double share;
  final bool winning;
  final bool multi;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final picked = option.mine;
    final percent = (share * 100).round();
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: picked ? accent : Colors.white24),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(7),
              child: Stack(
                children: [
                  // The bar: grows to the option's share of the votes.
                  Positioned.fill(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: AnimatedFractionallySizedBox(
                        duration: const Duration(milliseconds: 250),
                        curve: Curves.easeOut,
                        widthFactor: share,
                        heightFactor: 1,
                        child: ColoredBox(
                          color: picked || winning ? accent.withValues(alpha: .28) : Colors.white.withValues(alpha: .1),
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    child: Row(
                      children: [
                        Icon(
                          multi
                              ? (picked ? Icons.check_box : Icons.check_box_outline_blank)
                              : (picked ? Icons.radio_button_checked : Icons.radio_button_unchecked),
                          size: 18,
                          color: picked ? accent : mutedText,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            option.text,
                            style: TextStyle(
                              color: Colors.white,
                              fontWeight: winning ? FontWeight.w700 : FontWeight.normal,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '${option.votes} · $percent%',
                          style: const TextStyle(fontSize: 12, color: mutedText),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
