// /search: a Critical Ops player's profile (level, clan, ranked this season, and totals over every season), from the
// game's public API through the server (see server/cops.mjs).
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../l10n/language.dart';
import '../state.dart';
import 'theme.dart';

/// Looks up the Critical Ops player called [name] and shows them.
Future<void> showCopsPlayer(BuildContext context, AppState state, String name) => showAppDialog<void>(
  context: context,
  builder: (context) => _CopsDialog(state: state, name: name),
);

class _CopsDialog extends StatelessWidget {
  const _CopsDialog({required this.state, required this.name});
  final AppState state;
  final String name;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Row(
      children: [
        Icon(Icons.person_search, color: accent),
        const SizedBox(width: 10),
        Expanded(child: Text(name, overflow: TextOverflow.ellipsis)),
      ],
    ),
    content: SizedBox(width: 380, child: CopsPlayerDetails(state, name)),
    actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(context.l10n.close))],
  );
}

/// Shared by the private player lookup and the signed-in player's COM profile.
class CopsPlayerDetails extends StatefulWidget {
  const CopsPlayerDetails(this.state, this.name, {this.lifetimeOnly = false, super.key});
  final bool lifetimeOnly;
  final AppState state;
  final String name;
  @override
  State<CopsPlayerDetails> createState() => _CopsPlayerDetailsState();
}

class _CopsPlayerDetailsState extends State<CopsPlayerDetails> {
  late Future<CopsPlayer> player = widget.state.api.copsPlayer(widget.name);
  @override
  void didUpdateWidget(CopsPlayerDetails oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.name != oldWidget.name || widget.state != oldWidget.state) {
      player = widget.state.api.copsPlayer(widget.name);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<CopsPlayer>(
    future: player,
    builder: (context, snapshot) {
      if (snapshot.error case final error?) {
        final message = switch (error) {
          ApiException(status: 400) => context.l10n.searchPlayerHint,
          ApiException(status: 404) => context.l10n.comGameMissing,
          ApiException(status: 429 || 503) => context.l10n.copsTooMany,
          ApiException(status: 502) => context.l10n.comGameBusy,
          ApiException(connectionFailed: true) => context.l10n.connectionError,
          _ => error.toString(),
        };
        return Text(message, style: const TextStyle(color: mutedText));
      }
      final p = snapshot.data;
      if (p == null) {
        return const SizedBox(height: 120, child: Center(child: CircularProgressIndicator()));
      }
      return _Profile(p, lifetimeOnly: widget.lifetimeOnly);
    },
  );
}

class _Profile extends StatelessWidget {
  const _Profile(this.p, {required this.lifetimeOnly});
  final bool lifetimeOnly;
  final CopsPlayer p;

  static String _ratio(int a, int b) => b == 0 ? '$a' : (a / b).toStringAsFixed(2);

  // The game's ranks by number (0 while placement matches are left).
  static const _ranks = [
    'Unranked',
    'Iron',
    'Bronze',
    'Silver',
    'Gold',
    'Platinum',
    'Diamond',
    'Master',
    'Spec Ops',
    'Elite Ops',
  ];
  // The server returns the account age as an English duration.
  static String _age(AppLocalizations strings, String value) => switch (value) {
    'under a week' => strings.copsWeek,
    'under a month' => strings.copsMonth,
    'under 3 months' => strings.copsMonths,
    'under a year' => strings.copsYear,
    'under 2 years' => strings.copsYears('2'),
    'under 3 years' => strings.copsYears('3'),
    'under 4 years' => strings.copsYears('4'),
    '5+ years' => strings.copsFiveYears,
    _ => value,
  };

  @override
  Widget build(BuildContext context) {
    final strings = context.l10n;
    String rank(int? n) => n == 0
        ? strings.comUnranked
        : n != null && n > 0 && n < _ranks.length
        ? _ranks[n]
        : '${n ?? 0}';
    final r = p.ranked;
    final t = p.total;
    if (lifetimeOnly) {
      String pair(String a, String b) => '${t[a] ?? '–'} / ${t[b] ?? '–'}';
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Line(strings.comAccountLevel, '${p.level}'),
          if (p.clanName case final clan?)
            _Line(strings.comAccountClan, [clan, if (p.clanTag?.isNotEmpty == true) '[${p.clanTag}]'].join(' ')),
          if (p.accountAge case final age?) _Line(strings.comAccountAge, _age(strings, age)),
          if (p.banned)
            Text(
              p.bannedForGood || p.banDaysLeft == 0 ? strings.copsBanned : strings.copsBannedDays('${p.banDaysLeft}'),
              style: const TextStyle(color: danger, fontWeight: FontWeight.w600),
            ),
          const Divider(height: 28),
          Text(strings.comLifetime, style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          _Line(strings.copsKD, pair('kills', 'deaths')),
          _Line(
            strings.comKdRatio,
            t['kills'] != null && (t['deaths'] ?? 0) > 0 ? _ratio(t['kills']!, t['deaths']!) : '–',
          ),
          _Line(strings.copsAssists, '${t['assists'] ?? '–'}'),
          _Line(strings.copsRecord, pair('wins', 'losses')),
        ],
      );
    }
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            [
              strings.copsLevel('${p.level}'),
              if (p.clanName != null)
                '${strings.copsClan(p.clanName!)}${p.clanTag?.isNotEmpty == true ? ' [${p.clanTag}]' : ''}',
              if (p.accountAge case final age?) strings.copsAge(_age(strings, age)),
            ].join(' · '),
            style: const TextStyle(color: mutedText),
          ),
          if (p.banned)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                p.bannedForGood || p.banDaysLeft == 0 ? strings.copsBanned : strings.copsBannedDays('${p.banDaysLeft}'),
                style: const TextStyle(color: danger, fontWeight: FontWeight.w600),
              ),
            ),
          const SizedBox(height: 14),
          Text(
            p.season == null ? strings.copsRanked : strings.copsSeason('${p.season}'),
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 6),
          if ((r['placementLeft'] ?? 0) > 0)
            _Line(strings.copsPlacement, '${r['placementLeft']}')
          else ...[
            _Line(strings.copsRank, strings.copsBestRank(rank(r['rank']), rank(r['highestRank']))),
            _Line(strings.copsRating, '${r['mmr']}'),
          ],
          if ((r['elitePosition'] ?? 0) > 0) _Line('Elite Ops', '#${r['elitePosition']}'),
          if (p.seasonRanked.isNotEmpty)
            _Line(
              strings.copsKD,
              '${p.seasonRanked['kills']} / ${p.seasonRanked['deaths']} '
              '(K/D ${_ratio(p.seasonRanked['kills'] ?? 0, p.seasonRanked['deaths'] ?? 0)})',
            ),
          _Line(strings.copsRecord, '${r['wins']} / ${r['losses']}'),
          const SizedBox(height: 14),
          Text(strings.copsAll, style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          _Line(strings.copsKD, '${t['kills']} / ${t['deaths']} (K/D ${_ratio(t['kills'] ?? 0, t['deaths'] ?? 0)})'),
          _Line(strings.copsAssists, '${t['assists']}'),
          _Line(strings.copsRecord, '${t['wins']} / ${t['losses']}'),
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
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          flex: 4,
          child: Text(label, style: const TextStyle(color: mutedText)),
        ),
        const SizedBox(width: 8),
        Expanded(
          flex: 6,
          child: Text(
            value,
            textAlign: TextAlign.end,
            style: const TextStyle(fontWeight: FontWeight.w600, fontFeatures: [FontFeature.tabularFigures()]),
          ),
        ),
      ],
    ),
  );
}
