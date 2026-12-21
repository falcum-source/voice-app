// /search: a Critical Ops player's profile (level, clan, ranked this season, and totals over every season), from the
// game's public API through the server (see server/cops.mjs).
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../features.dart';
import '../state.dart';
import 'theme.dart';

/// Looks up the Critical Ops player called [name] and shows them.
Future<void> showCopsPlayer(BuildContext context, AppState state, String name) => showAppDialog<void>(
  context: context,
  builder: (context) => _CopsDialog(state: state, name: name),
);

class _CopsDialog extends StatefulWidget {
  const _CopsDialog({required this.state, required this.name});
  final AppState state;
  final String name;

  @override
  State<_CopsDialog> createState() => _CopsDialogState();
}

class _CopsDialogState extends State<_CopsDialog> {
  late final Future<CopsPlayer> player = widget.state.api.copsPlayer(widget.name);
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Row(
      children: [
        Icon(Icons.person_search, color: accent),
        const SizedBox(width: 10),
        Expanded(child: Text(widget.name, overflow: TextOverflow.ellipsis)),
      ],
    ),
    content: SizedBox(
      width: 380,
      child: FutureBuilder<CopsPlayer>(
        future: player,
        builder: (context, snapshot) {
          final p = snapshot.data;
          if (p == null && !snapshot.hasError) {
            return const SizedBox(height: 120, child: Center(child: CircularProgressIndicator()));
          }
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (p != null)
                Flexible(child: _Profile(p))
              else
                Text(snapshot.error.toString(), style: const TextStyle(color: mutedText)),
              ValueListenableBuilder(
                valueListenable: Features.keys,
                builder: (context, _, _) => widget.state.rankedVoiceEnabled
                    ? TextButton.icon(
                        onPressed: () async {
                          final joined = await showRankedVoiceTest(context, widget.state, player: p?.name);
                          if (joined && context.mounted) Navigator.pop(context);
                        },
                        icon: const Icon(Icons.headset_mic_outlined),
                        label: const Text('Ranked voice test'),
                      )
                    : const SizedBox.shrink(),
              ),
            ],
          );
        },
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
    ],
  );
}

/// Checking a public profile never consents to voice or identifies a teammate.
Future<bool> showRankedVoiceTest(BuildContext context, AppState state, {String? player}) async {
  if (!state.rankedVoiceEnabled) return false;
  final user = state.user?.id;
  final check = player == null ? null : state.api.rankedCheck(player);
  final join = await showAppDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Simulated match · real voice'),
      content: SizedBox(
        width: 380,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (check != null) ...[
                FutureBuilder<String>(
                  future: check,
                  builder: (context, result) => Text(
                    result.connectionState != ConnectionState.done
                        ? 'Checking Critical Ops…'
                        : switch (result.data) {
                            'finished' => 'The API returned only completed ranked matches for this player.',
                            'none' => 'The API returned no ranked matches for this player.',
                            'unknown' => 'A live team couldn’t be confirmed.',
                            _ => 'Couldn’t check match history. Try again in a minute.',
                          },
                    style: const TextStyle(color: mutedText),
                  ),
                ),
                const Divider(height: 32),
              ],
              const Text('This test can’t detect a live ranked game. Your mic stays off while you wait. '
                  'After at least 10 seconds you may automatically talk with up to four other testers, including strangers.'),
              const SizedBox(height: 12),
              const Text('After 90 seconds you’ll return to standby for at least 30 seconds. '
                  'Rounds repeat until you leave.'),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Join simulated match')),
      ],
    ),
  );
  if (join != true || !context.mounted || state.user?.id != user || !state.rankedVoiceEnabled) return false;
  try {
    await state.voice.joinRankedTest(state.api, gameAudio: state.gameAudio);
    return state.voice.rankedWaiting || state.voice.rankedTest;
  } catch (e) {
    if (context.mounted) showError(context, e);
    return false;
  }
}

class _Profile extends StatelessWidget {
  const _Profile(this.p);
  final CopsPlayer p;

  static String _ratio(int a, int b) => b == 0 ? '$a' : (a / b).toStringAsFixed(2);

  // The game's ranks by number (0 while placement matches are left).
  static const _ranks = [
    'Unranked', 'Iron', 'Bronze', 'Silver', 'Gold', 'Platinum', 'Diamond', 'Master', 'Spec Ops', 'Elite Ops',
  ];
  static String _rank(int? n) => n != null && n >= 0 && n < _ranks.length ? _ranks[n] : '${n ?? 0}';

  @override
  Widget build(BuildContext context) {
    final r = p.ranked;
    final t = p.total;
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            [
              'Level ${p.level}',
              if (p.clanName != null) 'Clan ${p.clanName}${p.clanTag?.isNotEmpty == true ? ' [${p.clanTag}]' : ''}',
              if (p.accountAge != null) 'Account ${p.accountAge}',
            ].join(' · '),
            style: const TextStyle(color: mutedText),
          ),
          if (p.banned)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                p.bannedForGood || p.banDaysLeft == 0 ? 'Banned' : 'Banned for ${p.banDaysLeft} more days',
                style: const TextStyle(color: danger, fontWeight: FontWeight.w600),
              ),
            ),
          const SizedBox(height: 14),
          Text(
            p.season == null ? 'Ranked' : 'Ranked, season ${p.season}',
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 6),
          if ((r['placementLeft'] ?? 0) > 0)
            _Line('Placement matches left', '${r['placementLeft']}')
          else ...[
            _Line('Rank', '${_rank(r['rank'])} (best ${_rank(r['highestRank'])})'),
            _Line('Rating', '${r['mmr']}'),
          ],
          if ((r['elitePosition'] ?? 0) > 0) _Line('Elite Ops', '#${r['elitePosition']}'),
          if (p.seasonRanked.isNotEmpty)
            _Line(
              'Kills / deaths',
              '${p.seasonRanked['kills']} / ${p.seasonRanked['deaths']} '
                  '(K/D ${_ratio(p.seasonRanked['kills'] ?? 0, p.seasonRanked['deaths'] ?? 0)})',
            ),
          _Line('Won / lost', '${r['wins']} / ${r['losses']}'),
          const SizedBox(height: 14),
          const Text('All seasons', style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          _Line('Kills / deaths', '${t['kills']} / ${t['deaths']} (K/D ${_ratio(t['kills'] ?? 0, t['deaths'] ?? 0)})'),
          _Line('Assists', '${t['assists']}'),
          _Line('Won / lost', '${t['wins']} / ${t['losses']}'),
        ],
      ),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line(this.label, this.value);
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(
      children: [
        Expanded(
          child: Text(label, style: const TextStyle(color: mutedText)),
        ),
        Expanded(flex: 2, child: Text(value, textAlign: TextAlign.end)),
      ],
    ),
  );
}
