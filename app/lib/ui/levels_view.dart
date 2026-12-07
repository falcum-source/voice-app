// A server's leaderboard (when it has levels on): everyone's level and XP, best first, and where you are.
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../state.dart';
import 'theme.dart';

/// Opens [group]'s leaderboard.
Future<void> showLeaderboard(BuildContext context, AppState state, Group group) => showAppDialog<void>(
  context: context,
  builder: (context) => _LeaderboardDialog(state: state, group: group),
);

class _LeaderboardDialog extends StatefulWidget {
  const _LeaderboardDialog({required this.state, required this.group});
  final AppState state;
  final Group group;

  @override
  State<_LeaderboardDialog> createState() => _LeaderboardDialogState();
}

class _LeaderboardDialogState extends State<_LeaderboardDialog> {
  late final Future<Leaderboard> board = widget.state.api.leaderboard(widget.group.id);

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Row(
      children: [
        Icon(Icons.military_tech, color: accent),
        const SizedBox(width: 10),
        Expanded(child: Text('${widget.group.name} levels', overflow: TextOverflow.ellipsis)),
      ],
    ),
    contentPadding: const EdgeInsets.fromLTRB(8, 12, 8, 0),
    content: SizedBox(
      width: 420,
      height: 480,
      child: FutureBuilder<Leaderboard>(
        future: board,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(child: Text(snapshot.error.toString(), style: const TextStyle(color: mutedText)));
          }
          final board = snapshot.data;
          if (board == null) return const Center(child: CircularProgressIndicator());
          final meInList = board.people.any((p) => p.userId == board.me.userId);
          return Column(
            children: [
              if (!board.on)
                const Padding(
                  padding: EdgeInsets.fromLTRB(12, 0, 12, 8),
                  child: Text('Levels are off in this server for now.', style: TextStyle(color: mutedText)),
                ),
              Expanded(
                child: board.people.isEmpty
                    ? Center(
                        child: Text(
                          'Nobody has any XP yet. Write in the server’s channels to earn ${board.xpPerMessage} XP a '
                          'message (once a minute).',
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: mutedText),
                        ),
                      )
                    : ListView(
                        children: [
                          for (final p in board.people)
                            _LevelRow(p, me: p.userId == board.me.userId, group: widget.group),
                        ],
                      ),
              ),
              if (!meInList) ...[const Divider(height: 1), _LevelRow(board.me, me: true, group: widget.group)],
            ],
          );
        },
      ),
    ),
    actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))],
  );
}

/// Someone on the leaderboard: their place, name, level, and how far they are to the next one.
class _LevelRow extends StatelessWidget {
  const _LevelRow(this.entry, {required this.me, required this.group});
  final LevelEntry entry;
  final bool me;

  /// The server, whose nicknames show here.
  final Group group;

  @override
  Widget build(BuildContext context) {
    final rank = entry.rank;
    final medal = switch (rank) {
      1 => const Color(0xFFFFD54F),
      2 => const Color(0xFFCFD8DC),
      3 => const Color(0xFFD7A26C),
      _ => mutedText,
    };
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 2),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: me ? cardColor : null,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 34,
            child: Text(
              rank == null ? '–' : '#$rank',
              style: TextStyle(color: medal, fontWeight: FontWeight.w800),
            ),
          ),
          Avatar(entry.username, size: 32),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  me ? '${group.nameOf(entry.username)} (you)' : group.nameOf(entry.username),
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 4),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: entry.next == 0 ? 0 : entry.into / entry.next,
                    minHeight: 5,
                    color: accent,
                    backgroundColor: Colors.white10,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${entry.into} / ${entry.next} XP to level ${entry.level + 1}',
                  style: const TextStyle(color: mutedText, fontSize: 11.5),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text('Level ${entry.level}', style: TextStyle(color: accent, fontWeight: FontWeight.w800)),
              Text('${entry.xp} XP', style: const TextStyle(color: mutedText, fontSize: 11.5)),
            ],
          ),
        ],
      ),
    );
  }
}
