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
  Future<String>? check;
  bool joining = false;

  Future<void> join() async {
    setState(() => joining = true);
    final state = widget.state;
    try {
      await state.voice.joinRankedTest(state.api, gameAudio: state.gameAudio);
      if (!mounted) return;
      if (state.voice.error != null) {
        showError(context, state.voice.error!);
      } else {
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => joining = false);
    }
  }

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
          if (check != null) {
            return SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Ranked match check', style: TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 8),
                  FutureBuilder<String>(
                    future: check,
                    builder: (context, result) => Text(
                      result.connectionState != ConnectionState.done
                          ? 'Checking Critical Ops…'
                          : switch (result.data) {
                              'finished' => 'The API returned only completed ranked matches for this player.',
                              'none' => 'The API returned no ranked matches for this player.',
                              'unknown' => 'The API returned an unrecognised match result. A live team couldn’t be confirmed.',
                              _ => 'Couldn’t check match history. Try again in a minute.',
                            },
                      style: const TextStyle(color: mutedText),
                    ),
                  ),
                  const Divider(height: 32),
                  const Text('Simulated match · real voice', style: TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 8),
                  const Text('This test can’t detect a live ranked game. You’ll wait alone for at least 10 seconds, '
                      'then automatically talk with up to four other testers who joined. They may be strangers. '
                      'After 90 seconds you’ll return to your own call. Leave at any time to stop.'),
                ],
              ),
            );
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
                builder: (context, _, _) => Features.on('cops-ranked-voice-test')
                    ? TextButton.icon(
                        onPressed: () {
                          final result = p == null ? Future.value('unavailable') : widget.state.api.rankedCheck(p.name);
                          setState(() {
                            check = result;
                          });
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
      if (check != null)
        FilledButton(onPressed: joining ? null : join, child: Text(joining ? 'Joining…' : 'Join simulated match')),
    ],
  );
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
