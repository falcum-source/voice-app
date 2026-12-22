// A server's dashboard (Server settings → Dashboard): how many are here, online and in voice now; who joined and left
// over the last day, week, month, three months or year, compared with the stretch before; members over time; messages
// and voice; the busiest hours and days; the most active people, channels and rooms; how people joined; moderation;
// and the member log (every join, leave, kick, ban and mute, searchable). Only the server owner and admins can see it.
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../l10n/language.dart';
import '../main.dart';
import '../state.dart';
import '../visible_timer.dart';
import 'profile_card.dart' show showProfile;
import 'settings_screen.dart';
import 'theme.dart';
import 'window_active.dart' show windowShown;

void openServerDashboard(BuildContext context) =>
    Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const ServerDashboard()));

/// Whether you can see [group]'s dashboard.
bool canSeeDashboard(Group group) => group.can(ServerPermission.admin);

class ServerDashboard extends StatelessWidget {
  const ServerDashboard({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return SettingsPage(
      title: 'Dashboard',
      builder: () {
        final group = state.group;
        if (group == null || !canSeeDashboard(group)) {
          return const [
            Padding(
              padding: EdgeInsets.all(32),
              child: Center(
                child: Text('You aren’t allowed to see this server’s dashboard.', style: TextStyle(color: mutedText)),
              ),
            ),
          ];
        }
        return [_DashboardBody(key: ValueKey(group.id), groupId: group.id)];
      },
    );
  }
}

class _DashboardBody extends StatefulWidget {
  const _DashboardBody({super.key, required this.groupId});
  final String groupId;

  @override
  State<_DashboardBody> createState() => _DashboardBodyState();
}

class _DashboardBodyState extends State<_DashboardBody> {
  static const ranges = [('24h', '24 h'), ('7d', '7 days'), ('30d', '30 days'), ('90d', '90 days'), ('365d', 'Year')];
  String range = '7d';
  Map<String, dynamic>? data;
  Object? error;
  bool loading = false;
  late final VisibleTimer timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load();
    });
    timer = VisibleTimer(windowShown, const Duration(minutes: 1), _load, refreshOnResume: true);
  }

  @override
  void dispose() {
    timer.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final asked = range;
    setState(() => loading = true);
    try {
      final fresh = await AppScope.of(context).api.serverDashboard(widget.groupId, asked);
      if (mounted && asked == range) {
        setState(() {
          data = fresh;
          error = null;
        });
      }
    } catch (e) {
      if (mounted && asked == range) setState(() => error = e);
    } finally {
      if (mounted && asked == range) setState(() => loading = false);
    }
  }

  void _pick(String value) {
    if (value == range) return;
    setState(() {
      range = value;
      data = null;
      error = null;
    });
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final d = data;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final (value, label) in ranges)
                      ChoiceChip(
                        label: Text(label),
                        showCheckmark: false,
                        selected: range == value,
                        onSelected: (selected) {
                          if (selected) _pick(value);
                        },
                      ),
                  ],
                ),
              ),
              if (loading)
                const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              else
                IconButton(tooltip: 'Refresh', icon: const Icon(Icons.refresh), onPressed: _load),
            ],
          ),
        ),
        if (d == null)
          error != null
              ? Padding(
                  padding: const EdgeInsets.only(bottom: 20),
                  child: Text('$error', style: const TextStyle(color: danger)),
                )
              : const Padding(
                  padding: EdgeInsets.all(32),
                  child: Center(child: CircularProgressIndicator()),
                )
        else
          ..._sections(context, d),
        _MemberLog(groupId: widget.groupId),
      ],
    );
  }

  List<Widget> _sections(BuildContext context, Map<String, dynamic> d) {
    final state = AppScope.of(context);
    final live = _map(d['now']);
    final now = _map(_map(d['summary'])['now']);
    final before = _map(_map(d['summary'])['before']);
    final points = _list(d['points']);
    final retention = _map(d['retention']);
    final label = switch (range) {
      '24h' => _hour,
      '365d' => _week,
      _ => _day,
    };
    final per = switch (range) {
      '24h' => 'per hour',
      '365d' => 'per week',
      _ => 'per day',
    };
    final previous = (d['label'] as String? ?? 'last 7 days').replaceFirst('last', 'previous');
    final joined = (retention['joined'] as num?)?.toInt() ?? 0;
    final stayed = (retention['stayed'] as num?)?.toInt() ?? 0;
    void open(Map<String, dynamic> person) => _openPerson(context, state, person);

    return [
      if (d['com'] case final Map<String, dynamic> com) ...[
        _Tiles(context.l10n.comStatsTitle, [
          _Tile(
            Icons.sports_esports_outlined,
            context.l10n.comStatsGames,
            com['total'],
            note: context.l10n.comStatsInPeriod(_num(com['period'])),
          ),
          // Servers from before don't count these.
          if (com['players'] != null)
            _Tile(
              Icons.person_outline,
              context.l10n.comStatsPlayed,
              com['players'],
              note: context.l10n.comStatsInPeriod(_num(com['playersPeriod'])),
            ),
          if (com['searchers'] != null)
            _Tile(
              Icons.person_search_outlined,
              context.l10n.comStatsSearched,
              com['searchers'],
              note: context.l10n.comStatsInPeriod(_num(com['searchersPeriod'])),
            ),
          _Tile(Icons.play_circle_outline, context.l10n.comStatsLive, com['ongoing'], color: speakingGreen),
          _Tile(Icons.people_outline, context.l10n.comStatsQueue, com['queued']),
        ]),
        for (final mode in _list(com['modes']).cast<Map<String, dynamic>>())
          _Ranked(
            context.l10n.comStatsElo(mode['size'] as int),
            [
              for (final band in _list(mode['bands']).cast<Map<String, dynamic>>())
                _Rank('${band['low']}–${(band['low'] as int) + 99}', band['players'] as int, _num(band['players'])),
            ],
            empty: context.l10n.comStatsEmpty,
            showRank: false,
          ),
      ],
      // Right now.
      _Tiles('Right now', [
        _Tile(Icons.people_alt_outlined, 'Members', live['members']),
        _Tile(Icons.circle, 'Online', live['online'], color: speakingGreen),
        _Tile(
          Icons.graphic_eq,
          'In voice',
          live['inVoice'],
          note: live['roomsInUse'] is num && live['roomsInUse'] != 0
              ? 'in ${live['roomsInUse']} room${live['roomsInUse'] == 1 ? '' : 's'}'
              : null,
        ),
      ]),
      // This stretch against the one before it.
      _Tiles('Compared with the $previous', [
        _Tile(Icons.login, 'Joined', now['joins'], before: before['joins']),
        _Tile(Icons.logout, 'Left', now['leaves'], before: before['leaves'], lowerIsBetter: true),
        _Tile(Icons.trending_up, 'Net growth', now['net'], before: before['net'], signed: true),
        _Tile(Icons.chat_bubble_outline, 'Messages', now['messages'], before: before['messages']),
        _Tile(Icons.edit_outlined, 'People writing', now['chatters'], before: before['chatters']),
        _Tile(Icons.headset_mic_outlined, 'Voice hours', now['voiceHours'], before: before['voiceHours']),
        _Tile(Icons.record_voice_over_outlined, 'People in voice', now['voiceUsers'], before: before['voiceUsers']),
        _Tile(Icons.groups_outlined, 'Most in voice at once', now['voicePeak'], before: before['voicePeak']),
        _Tile(
          Icons.person_add_alt,
          'New accounts joining',
          now['newAccounts'],
          before: before['newAccounts'],
          lowerIsBetter: true,
          note: 'made less than a week before',
        ),
      ]),
      if (joined > 0)
        SettingsSection('Who stayed', [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$stayed of $joined who joined are still here (${(100 * stayed / joined).round()}%)',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 10),
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: LinearProgressIndicator(
                    value: stayed / joined,
                    minHeight: 8,
                    color: accent,
                    backgroundColor: danger.withValues(alpha: .35),
                  ),
                ),
              ],
            ),
          ),
        ]),
      _Chart('Members', points, (p) => p['members'] as num?, label, footer: _Footer.last),
      _Chart(
        'Joined and left ($per)',
        points,
        (p) => p['joins'] as num?,
        label,
        second: (p) => p['leaves'] as num?,
        firstName: 'joined',
        secondName: 'left',
        footer: _Footer.sum,
      ),
      _Chart('Messages ($per)', points, (p) => p['messages'] as num?, label, footer: _Footer.sum),
      _Chart(
        'Voice hours ($per)',
        points,
        (p) => p['voiceHours'] as num?,
        label,
        footer: _Footer.sum,
        extra: (p) => '${_num(p['voiceUsers'])} ${p['voiceUsers'] == 1 ? 'person' : 'people'} in voice',
      ),
      _Chart('Most in voice at once ($per)', points, (p) => p['voicePeak'] as num?, label, footer: _Footer.most),
      _Chart(
        'Busiest hours (messages)',
        [
          for (var h = 0; h < 24; h++)
            {
              'hour': h,
              'messages': _list(_map(d['busiestHours'])['messages']).elementAtOrNull(h) ?? 0,
              'voice': _list(_map(d['busiestHours'])['voiceHours']).elementAtOrNull(h) ?? 0,
            },
        ],
        (p) => p['messages'] as num?,
        (p) => '${_two(p['hour'] as int)}:00',
        footer: _Footer.most,
        extra: (p) => '${_num(p['voice'])} voice hours',
      ),
      _Chart(
        'Busiest days (messages)',
        [
          for (var i = 0; i < 7; i++) {'day': i, 'messages': _list(d['busiestDays']).elementAtOrNull(i) ?? 0},
        ],
        (p) => p['messages'] as num?,
        (p) => _weekdays[p['day'] as int],
        footer: _Footer.most,
        allLabels: true,
      ),
      _Ranked(
        'Most active writers',
        [
          for (final p in _list(d['topChatters']).cast<Map<String, dynamic>>())
            _Rank(p['name'] as String? ?? '', p['messages'] as num? ?? 0, '${_num(p['messages'])} messages', person: p),
        ],
        empty: 'Nobody wrote anything then.',
        onPerson: open,
      ),
      _Ranked(
        'Most time in voice',
        [
          for (final p in _list(d['topVoice']).cast<Map<String, dynamic>>())
            _Rank(p['name'] as String? ?? '', p['voiceHours'] as num? ?? 0, '${_num(p['voiceHours'])} h', person: p),
        ],
        empty: 'Nobody was in voice then.',
        onPerson: open,
      ),
      _Ranked('Busiest channels', [
        for (final c in _list(d['channels']).cast<Map<String, dynamic>>())
          _Rank('# ${c['name']}', c['messages'] as num? ?? 0, '${_num(c['messages'])} messages'),
      ], empty: 'No messages then.'),
      _Ranked('Busiest voice rooms', [
        for (final r in _list(d['rooms']).cast<Map<String, dynamic>>())
          _Rank(r['name'] as String? ?? '', r['voiceHours'] as num? ?? 0, '${_num(r['voiceHours'])} h'),
      ], empty: 'Nobody was in voice then.'),
      _Ranked('How people joined', [
        for (final s in _list(d['joinSources']).cast<Map<String, dynamic>>())
          _Rank(_via(s['via'] as String?), s['joins'] as num? ?? 0, _num(s['joins'])),
      ], empty: 'Nobody joined then.'),
      _Tiles('Moderation', [
        _Tile(Icons.person_remove_outlined, 'Kicks', now['kicks'], before: before['kicks'], lowerIsBetter: true),
        _Tile(Icons.gavel, 'Bans', now['bans'], before: before['bans'], lowerIsBetter: true),
        _Tile(Icons.lock_open, 'Unbans', now['unbans'], before: before['unbans']),
        _Tile(Icons.volume_off_outlined, 'Mutes', now['mutes'], before: before['mutes'], lowerIsBetter: true),
      ]),
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 4, 20),
        child: Text(
          [
            'Joins and members go back to the start. ',
            if (d['recordedSince'] case final num since)
              'Leaves, moderation and voice are recorded since ${_date(since.toInt())}. '
            else
              'Leaves, moderation and voice are recorded from now on. ',
            'Messages count back to the start. Updated every minute; times are in your time zone.',
          ].join(),
          style: const TextStyle(color: mutedText, fontSize: 12),
        ),
      ),
    ];
  }
}

/// Opens someone's profile card when they're still in the server.
void _openPerson(BuildContext context, AppState state, Map<String, dynamic> person) {
  final group = state.group;
  final id = person['id'] as String?;
  final user = id == null ? null : group?.memberById(id);
  if (group == null || user == null) return;
  showProfile(context, state, user, server: group);
}

Map<String, dynamic> _map(Object? v) => v is Map<String, dynamic> ? v : const {};
List<Object?> _list(Object? v) => v is List ? v : const [];

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
String _two(int n) => n.toString().padLeft(2, '0');
DateTime _at(num ms) => DateTime.fromMillisecondsSinceEpoch(ms.toInt());
String _date(int ms) => '${_months[_at(ms).month - 1]} ${_at(ms).day}';
String _hour(Map<String, dynamic> p) => '${_two(_at(p['from'] as num).hour)}:00';
String _day(Map<String, dynamic> p) => _date((p['from'] as num).toInt());
String _week(Map<String, dynamic> p) => 'week of ${_date((p['from'] as num).toInt())}';

String _num(Object? v) {
  if (v is! num) return '–';
  if (v == v.roundToDouble()) {
    final whole = v.round();
    return whole.abs() >= 10000 ? '${(whole / 1000).toStringAsFixed(whole.abs() >= 100000 ? 0 : 1)}k' : '$whole';
  }
  return v.toStringAsFixed(1);
}

/// How someone joined, in words.
String _via(String? via) => switch (via) {
  null || 'other' => 'Other',
  'added' => 'Added by a friend',
  'auto' => 'Put in automatically',
  'created' => 'Made the server',
  'before' => 'Before the dashboard',
  final String v when v.startsWith('invite:') => 'Invite ${v.substring(7)}',
  final String v => v,
};

/// How long ago [ms] was, shortly.
String _ago(int ms) {
  final gone = DateTime.now().difference(_at(ms));
  if (gone.inMinutes < 1) return 'just now';
  if (gone.inHours < 1) return '${gone.inMinutes} min ago';
  if (gone.inDays < 1) return '${gone.inHours} h ago';
  if (gone.inDays < 7) return '${gone.inDays} d ago';
  final t = _at(ms);
  return t.year == DateTime.now().year ? _date(ms) : '${_date(ms)} ${t.year}';
}

/// How old an account was, in words.
String _age(int ms) {
  final days = ms ~/ 86400000;
  if (days < 1) return 'under a day';
  if (days < 60) return '$days day${days == 1 ? '' : 's'}';
  if (days < 730) return '${days ~/ 30} months';
  return '${days ~/ 365} years';
}

/// A number, what it counts, and how it changed since the stretch before.
class _Tile {
  const _Tile(
    this.icon,
    this.label,
    this.value, {
    this.before,
    this.color,
    this.note,
    this.lowerIsBetter = false,
    this.signed = false,
  });
  final IconData icon;
  final String label;
  final Object? value, before;
  final Color? color;
  final String? note;
  final bool lowerIsBetter, signed;
}

class _Tiles extends StatelessWidget {
  const _Tiles(this.title, this.tiles);
  final String title;
  final List<_Tile> tiles;

  @override
  Widget build(BuildContext context) => SettingsSection(title, [
    LayoutBuilder(
      builder: (context, box) {
        // Four go two by two, so none is left alone under the others.
        final columns = box.maxWidth >= 560 && tiles.length != 4 ? 3 : 2;
        return Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            spacing: 10,
            children: [
              // Every row is filled, with all its tiles as tall as the tallest.
              for (var i = 0; i < tiles.length; i += columns)
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 10,
                    children: [for (final t in tiles.skip(i).take(columns)) Expanded(child: _TileView(t))],
                  ),
                ),
            ],
          ),
        );
      },
    ),
  ]);
}

class _TileView extends StatelessWidget {
  const _TileView(this.tile);
  final _Tile tile;

  @override
  Widget build(BuildContext context) {
    final t = tile;
    final value = t.value;
    final shown = t.signed && value is num && value > 0 ? '+${_num(value)}' : _num(value);
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: .04),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: lineColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(t.icon, size: t.icon == Icons.circle ? 10 : 16, color: t.color ?? mutedText),
              const SizedBox(width: 6),
              Expanded(
                // Shown whole on a phone too, a little smaller when it has to be.
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(t.label, maxLines: 1, style: const TextStyle(color: mutedText, fontSize: 12.5)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Flexible(
                child: Text(
                  shown,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
                ),
              ),
              const SizedBox(width: 8),
              if (_change() case final Widget change) Padding(padding: const EdgeInsets.only(bottom: 3), child: change),
            ],
          ),
          if (t.note != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(t.note!, style: const TextStyle(color: mutedText, fontSize: 11)),
            ),
        ],
      ),
    );
  }

  Widget? _change() {
    final now = tile.value, before = tile.before;
    if (now is! num || before is! num) return null;
    final diff = now - before;
    if (diff == 0) return const Text('same', style: TextStyle(color: mutedText, fontSize: 12));
    final amount = before == 0 || tile.signed ? _num(diff.abs()) : '${(100 * diff.abs() / before.abs()).round()}%';
    final good = tile.lowerIsBetter ? diff < 0 : diff > 0;
    return Text(
      '${diff > 0 ? '▲' : '▼'} $amount',
      style: TextStyle(color: good ? speakingGreen : danger, fontSize: 12, fontWeight: FontWeight.w600),
    );
  }
}

/// What a chart says under it, in the middle: the last value, everything added up, or the most.
enum _Footer { last, sum, most }

/// A bar per stretch of time (with [second], two side by side: joined in the accent, left in red); hover or hold one
/// for its time and numbers.
class _Chart extends StatelessWidget {
  const _Chart(
    this.title,
    this.points,
    this.value,
    this.label, {
    this.second,
    this.firstName,
    this.secondName,
    this.extra,
    this.footer = _Footer.sum,
    this.allLabels = false,
  });
  final String title;
  final List<Object?> points;
  final num? Function(Map<String, dynamic>) value;
  final num? Function(Map<String, dynamic>)? second;
  final String? firstName, secondName;
  final String Function(Map<String, dynamic>) label;
  final String? Function(Map<String, dynamic>)? extra;
  final _Footer footer;

  /// A label under every bar (for a few of them), instead of only the first and last.
  final bool allLabels;

  @override
  Widget build(BuildContext context) {
    final ps = points.cast<Map<String, dynamic>>();
    final firsts = [for (final p in ps) value(p)];
    final seconds = [for (final p in ps) second?.call(p)];
    num most = 0;
    for (final v in [...firsts, ...seconds]) {
      if (v != null && v > most) most = v;
    }
    final known = firsts.whereType<num>().toList();
    const height = 120.0;
    final thin = ps.length > 40;
    final summary = switch (footer) {
      _Footer.last => known.isEmpty ? null : 'now ${_num(known.last)}',
      _Footer.sum =>
        second == null
            ? 'in all ${_num(known.fold<num>(0, (a, v) => a + v))}'
            : '${_num(known.fold<num>(0, (a, v) => a + v))} $firstName, '
                  '${_num(seconds.whereType<num>().fold<num>(0, (a, v) => a + v))} $secondName',
      _Footer.most => 'most ${_num(most)}',
    };

    Widget bar(num? v, Color color) => Expanded(
      child: Container(
        height: v == null || most == 0 ? 2 : math.max(2, (height - 2) * v / most),
        margin: EdgeInsets.symmetric(horizontal: thin ? 0.3 : 0.8),
        decoration: BoxDecoration(
          color: v == null
              ? mutedText.withValues(alpha: .15)
              : v == 0
              ? mutedText.withValues(alpha: .3)
              : color,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(3)),
        ),
      ),
    );

    return SettingsSection(title, [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 14, 16, 12),
        child: Column(
          children: [
            SizedBox(
              height: height,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    width: 34,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(_num(most), style: const TextStyle(color: mutedText, fontSize: 11)),
                        const Text('0', style: TextStyle(color: mutedText, fontSize: 11)),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Container(
                      decoration: const BoxDecoration(
                        border: Border(
                          bottom: BorderSide(color: lineColor),
                          top: BorderSide(color: lineColor),
                        ),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          for (var i = 0; i < ps.length; i++)
                            Expanded(
                              child: Tooltip(
                                message: [
                                  second == null
                                      ? '${label(ps[i])}: ${_num(firsts[i])}'
                                      : '${label(ps[i])}: ${_num(firsts[i])} $firstName, ${_num(seconds[i])} $secondName',
                                  if (extra?.call(ps[i]) case final String more) more,
                                ].join('\n'),
                                child: Container(
                                  // The whole column answers the hover, not just the bar.
                                  color: Colors.transparent,
                                  padding: EdgeInsets.symmetric(horizontal: thin ? 0.3 : 1),
                                  child: Row(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [bar(firsts[i], accent), if (second != null) bar(seconds[i], danger)],
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            if (allLabels)
              Row(
                children: [
                  const SizedBox(width: 42),
                  for (final p in ps)
                    Expanded(
                      child: Text(
                        label(p),
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: mutedText, fontSize: 11),
                      ),
                    ),
                ],
              )
            else if (ps.isNotEmpty)
              SizedBox(
                width: double.infinity,
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  spacing: 8,
                  children: [
                    Text(label(ps.first), style: const TextStyle(color: mutedText, fontSize: 11)),
                    if (summary != null) Text(summary, style: const TextStyle(color: mutedText, fontSize: 11)),
                    Text(label(ps.last), style: const TextStyle(color: mutedText, fontSize: 11)),
                  ],
                ),
              ),
            if (allLabels && summary != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(summary, style: const TextStyle(color: mutedText, fontSize: 11)),
              ),
          ],
        ),
      ),
    ]);
  }
}

/// One row of a ranked list: what it is, how much (for its bar), and the number as shown.
class _Rank {
  const _Rank(this.name, this.amount, this.shown, {this.person});
  final String name;
  final num amount;
  final String shown;

  /// For people: their id, name and whether they're still in the server.
  final Map<String, dynamic>? person;
}

class _Ranked extends StatelessWidget {
  const _Ranked(this.title, this.rows, {required this.empty, this.onPerson, this.showRank = true});
  final bool showRank;
  final String title;
  final List<_Rank> rows;
  final String empty;
  final void Function(Map<String, dynamic>)? onPerson;

  @override
  Widget build(BuildContext context) {
    final most = rows.fold<num>(0, (a, r) => r.amount > a ? r.amount : a);
    final shown = [
      if (rows.isEmpty)
        Padding(
          padding: const EdgeInsets.all(16),
          child: Text(empty, style: const TextStyle(color: mutedText)),
        )
      else
        for (final (i, r) in rows.indexed)
          InkWell(
            onTap: r.person != null && r.person!['member'] == true && onPerson != null
                ? () => onPerson!(r.person!)
                : null,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
              child: Row(
                children: [
                  if (showRank)
                    SizedBox(
                      width: 22,
                      child: Text(
                        '${i + 1}',
                        style: const TextStyle(color: mutedText, fontWeight: FontWeight.w600),
                      ),
                    ),
                  if (r.person != null) ...[
                    Avatar(r.person!['username'] as String? ?? r.name, size: 28),
                    const SizedBox(width: 10),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                r.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  color: r.person != null && r.person!['member'] != true ? mutedText : null,
                                ),
                              ),
                            ),
                            if (r.person != null && r.person!['member'] != true)
                              const Padding(
                                padding: EdgeInsets.only(right: 8),
                                child: Text('left', style: TextStyle(color: mutedText, fontSize: 12)),
                              ),
                            Text(r.shown, style: const TextStyle(color: mutedText, fontSize: 12.5)),
                          ],
                        ),
                        const SizedBox(height: 5),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: LinearProgressIndicator(
                            value: most == 0 ? 0 : r.amount / most,
                            minHeight: 5,
                            color: accent,
                            backgroundColor: Colors.white.withValues(alpha: .06),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
    ];
    // The section's lines start after a place number: without one, the bars are enough to tell rows apart.
    return SettingsSection(title, showRank ? shown : [Column(children: shown)]);
  }
}

/// Every join, leave, kick, ban and mute, newest first: filtered, searchable, 50 at a time.
class _MemberLog extends StatefulWidget {
  const _MemberLog({required this.groupId});
  final String groupId;

  @override
  State<_MemberLog> createState() => _MemberLogState();
}

class _MemberLogState extends State<_MemberLog> {
  static const filters = [('all', 'All'), ('joins', 'Joins'), ('leaves', 'Leaves'), ('moderation', 'Moderation')];
  String filter = 'all';
  String search = '';
  final List<Map<String, dynamic>> events = [];
  int? next;
  bool loading = false, ended = false;
  Object? error;
  final searchBox = TextEditingController();
  int asked = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load(fresh: true);
    });
  }

  @override
  void dispose() {
    searchBox.dispose();
    super.dispose();
  }

  Future<void> _load({bool fresh = false}) async {
    final ask = ++asked;
    setState(() {
      loading = true;
      if (fresh) {
        events.clear();
        next = null;
        ended = false;
        error = null;
      }
    });
    try {
      final page = await AppScope.of(context).api
          .serverMemberLog(widget.groupId, filter: filter, before: fresh ? null : next, search: search);
      if (!mounted || ask != asked) return;
      setState(() {
        events.addAll(_list(page['events']).cast<Map<String, dynamic>>());
        next = (page['next'] as num?)?.toInt();
        ended = next == null;
      });
    } catch (e) {
      if (mounted && ask == asked) setState(() => error = e);
    } finally {
      if (mounted && ask == asked) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return SettingsSection('Member log', [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (value, label) in filters)
                  ChoiceChip(
                    label: Text(label),
                    showCheckmark: false,
                    selected: filter == value,
                    onSelected: (selected) {
                      if (!selected || filter == value) return;
                      setState(() => filter = value);
                      _load(fresh: true);
                    },
                  ),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              controller: searchBox,
              decoration: InputDecoration(
                isDense: true,
                prefixIcon: const Icon(Icons.search, size: 20),
                hintText: 'Search by name',
                suffixIcon: search.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear',
                        icon: const Icon(Icons.close, size: 18),
                        onPressed: () {
                          searchBox.clear();
                          setState(() => search = '');
                          _load(fresh: true);
                        },
                      ),
              ),
              textInputAction: TextInputAction.search,
              onSubmitted: (text) {
                setState(() => search = text.trim());
                _load(fresh: true);
              },
            ),
          ],
        ),
      ),
      if (error != null)
        ListTile(
          title: Text('$error', style: const TextStyle(color: danger)),
          trailing: TextButton(
            onPressed: () => _load(fresh: events.isEmpty),
            child: const Text('Try again'),
          ),
        )
      else if (events.isEmpty && loading)
        const Padding(
          padding: EdgeInsets.all(20),
          child: Center(child: CircularProgressIndicator()),
        )
      else if (events.isEmpty)
        Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            search.isNotEmpty ? 'Nothing found for “$search”.' : 'Nothing here yet.',
            style: const TextStyle(color: mutedText),
          ),
        ),
      for (final e in events) _LogRow(e, onTap: () => _openPerson(context, state, _map(e['user']))),
      if (!ended && events.isNotEmpty)
        Padding(
          padding: const EdgeInsets.all(8),
          child: Center(
            child: loading
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : TextButton(onPressed: _load, child: const Text('Show older')),
          ),
        ),
    ]);
  }
}

class _LogRow extends StatelessWidget {
  const _LogRow(this.event, {required this.onTap});
  final Map<String, dynamic> event;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final e = event;
    final user = _map(e['user']);
    final by = _map(e['by']);
    final byName = by['name'] as String?;
    final kind = e['kind'] as String? ?? '';
    final detail = e['detail'] as String?;
    final (IconData icon, Color color, String what) = switch (kind) {
      'join' => (Icons.login, speakingGreen, _joinWords(e['via'] as String?, byName)),
      'leave' => (Icons.logout, mutedText, 'left'),
      'kick' => (
        Icons.person_remove_outlined,
        danger,
        byName != null ? 'was kicked by $byName' : 'was kicked ${detail ?? ''}',
      ),
      'ban' => (Icons.gavel, danger, byName != null ? 'was banned by $byName' : 'was banned ${detail ?? ''}'),
      'unban' => (Icons.lock_open, mutedText, byName != null ? 'was unbanned by $byName' : 'was unbanned'),
      'mute' => (
        Icons.volume_off_outlined,
        const Color(0xFFF59E0B),
        byName != null ? 'was muted by $byName for ${detail ?? ''}' : 'was muted for ${detail ?? ''}',
      ),
      'unmute' => (Icons.volume_up_outlined, mutedText, byName != null ? 'was unmuted by $byName' : 'was unmuted'),
      _ => (Icons.info_outline, mutedText, kind),
    };
    final age = (user['accountAge'] as num?)?.toInt();
    final young = kind == 'join' && e['via'] != 'before' && age != null && age < 7 * 86400000;
    final member = user['member'] == true;
    return ListTile(
      dense: true,
      onTap: member ? onTap : null,
      leading: Stack(
        clipBehavior: Clip.none,
        children: [
          Avatar(user['username'] as String? ?? user['name'] as String? ?? '?', size: 34),
          Positioned(
            right: -4,
            bottom: -4,
            child: Container(
              padding: const EdgeInsets.all(2.5),
              decoration: BoxDecoration(color: panelColor, shape: BoxShape.circle),
              child: Icon(icon, size: 12, color: color),
            ),
          ),
        ],
      ),
      title: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: user['name'] as String? ?? 'someone',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            TextSpan(text: ' ${what.trim()}'),
          ],
        ),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        [
          if (e['at'] case final num at) _ago(at.toInt()),
          if (kind == 'join' && age != null && e['via'] != 'before') 'account ${_age(age)} old',
          if (!member && kind == 'join') 'no longer here',
        ].join(' · '),
        style: TextStyle(color: young ? const Color(0xFFF59E0B) : mutedText, fontSize: 12),
      ),
      trailing: young
          ? const Tooltip(
              message: 'A new account: made less than a week before joining',
              child: Icon(Icons.fiber_new_outlined, color: Color(0xFFF59E0B)),
            )
          : null,
    );
  }

  static String _joinWords(String? via, String? by) => switch (via) {
    'added' => by != null ? 'was added by $by' : 'was added by a friend',
    'auto' => 'was put in automatically',
    'created' => 'made the server',
    'before' => 'joined',
    final String v when v.startsWith('invite:') => 'joined with invite ${v.substring(7)}',
    _ => 'joined',
  };
}
