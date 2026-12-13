// Growth charts in Statistics, for Destinova's admins: how many were online and in voice, active people per day,
// sign-ups, accounts and messages over the last 24 hours, 7 days, 30 days, 90 days or year, each compared with the
// same stretch before it. Online and voice are only known from when the server started recording them.
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../main.dart';
import '../visible_timer.dart';
import 'settings_screen.dart';
import 'theme.dart';
import 'window_active.dart' show windowShown;

class GrowthSection extends StatefulWidget {
  const GrowthSection({super.key});

  @override
  State<GrowthSection> createState() => _GrowthSectionState();
}

class _GrowthSectionState extends State<GrowthSection> {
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
      final fresh = await AppScope.of(context).api.adminStatsHistory(asked);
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

  @override
  Widget build(BuildContext context) {
    final d = data;
    final points = [for (final p in (d?['points'] as List? ?? const [])) p as Map<String, dynamic>];
    final now = d?['summary']?['now'] as Map<String, dynamic>?;
    final before = d?['summary']?['before'] as Map<String, dynamic>?;
    final byDay = range != '24h' && range != '7d';
    final label = switch (range) {
      '24h' => _hour,
      '7d' => _sixHours,
      '365d' => _week,
      _ => _day,
    };
    final per = switch (range) {
      '24h' => 'per hour',
      '7d' => 'per 6 hours',
      '365d' => 'per week',
      _ => 'per day',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
          child: Row(
            children: [
              const Expanded(
                child: Text(
                  'Growth',
                  style: TextStyle(color: mutedText, fontWeight: FontWeight.w600),
                ),
              ),
              if (loading) const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
            ],
          ),
        ),
        Wrap(
          spacing: 8,
          children: [
            for (final (value, label) in ranges)
              ChoiceChip(
                label: Text(label),
                showCheckmark: false,
                selected: range == value,
                onSelected: (selected) {
                  if (!selected) return;
                  setState(() {
                    range = value;
                    data = null;
                    error = null;
                  });
                  _load();
                },
              ),
          ],
        ),
        const SizedBox(height: 14),
        if (d == null)
          error != null
              ? Padding(
                  padding: const EdgeInsets.only(bottom: 20),
                  child: Text('$error', style: const TextStyle(color: danger)),
                )
              : const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()),
                )
        else ...[
          _Compare('Compared with the ${(d['label'] as String).replaceFirst('last', 'previous')}', [
            ('Peak online', now?['onlinePeak'], before?['onlinePeak'], false),
            ('Average online', now?['onlineAvg'], before?['onlineAvg'], false),
            ('Peak in voice', now?['voicePeak'], before?['voicePeak'], false),
            ('Voice hours', now?['voiceHours'], before?['voiceHours'], false),
            ('Daily active users (avg)', now?['active'], before?['active'], false),
            ('Daily voice users (avg)', now?['voiceUsers'], before?['voiceUsers'], false),
            ('Sign-ups', now?['signups'], before?['signups'], false),
            ('Messages', now?['messages'], before?['messages'], false),
            ('Accounts', now?['accounts'], before?['accounts'], true),
          ]),
          _Chart(
            'Peak online ($per)',
            points,
            'onlinePeak',
            label,
            extra: (p) => p['onlineAvg'] == null ? null : 'average ${_num(p['onlineAvg'])}',
          ),
          _Chart(
            'Peak in voice ($per)',
            points,
            'voicePeak',
            label,
            extra: (p) => p['voiceAvg'] == null
                ? null
                : 'average ${_num(p['voiceAvg'])}, up to ${p['roomsPeak']} room${p['roomsPeak'] == 1 ? '' : 's'}',
          ),
          _Chart('Voice hours ($per)', points, 'voiceHours', label),
          if (byDay)
            _Chart(
              range == '365d' ? 'Active people a day (average per week)' : 'Active people per day',
              points,
              'active',
              label,
              extra: (p) => p['activeWeek'] == null
                  ? null
                  : '${_num(p['voiceUsers'])} in voice; ${p['activeWeek']} in the week, ${p['activeMonth']} in the month',
            ),
          _Chart('Sign-ups ($per)', points, 'signups', label),
          _Chart('Accounts', points, 'accounts', label),
          _Chart('Messages ($per)', points, 'messages', label),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 20),
            child: Text(
              [
                'Online and voice are looked at every minute; ',
                if (d['recordedSince'] case final num since)
                  'recorded since ${_date(since.toInt())}. '
                else
                  'not recorded yet (the server starts now). ',
                if (d['activeSince'] case final String since)
                  'Active people are counted from $since. '
                else
                  'Active people are counted from today. ',
                'Sign-ups, accounts and messages go back to the start. Faint bars: not recorded then. Times in Belgian days.',
              ].join(),
              style: const TextStyle(color: mutedText, fontSize: 12),
            ),
          ),
        ],
      ],
    );
  }
}

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
String _two(int n) => n.toString().padLeft(2, '0');
DateTime _at(num ms) => DateTime.fromMillisecondsSinceEpoch(ms.toInt());
String _date(int ms) => '${_months[_at(ms).month - 1]} ${_at(ms).day}';
String _hour(Map<String, dynamic> p) => '${_two(_at(p['from'] as num).hour)}:00';
String _sixHours(Map<String, dynamic> p) {
  final t = _at(p['from'] as num);
  return '${_weekdays[t.weekday - 1]} ${_two(t.hour)}:00';
}

String _day(Map<String, dynamic> p) => _date((p['from'] as num).toInt());
String _week(Map<String, dynamic> p) =>
    '${_date((p['from'] as num).toInt())} – ${_date((p['to'] as num).toInt() - 3600000)}';

String _num(Object? v) {
  if (v is! num) return '–';
  if (v == v.roundToDouble()) {
    final whole = v.round();
    return whole >= 10000 ? '${(whole / 1000).toStringAsFixed(whole >= 100000 ? 0 : 1)}k' : '$whole';
  }
  return v.toStringAsFixed(1);
}

/// Each number with how it changed since the stretch before (or, for a running total, how much it grew).
class _Compare extends StatelessWidget {
  const _Compare(this.title, this.items);
  final String title;
  final List<(String, Object?, Object?, bool)> items;

  @override
  Widget build(BuildContext context) => SettingsSection(title, [
    Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      child: Table(
        columnWidths: const {
          0: FlexColumnWidth(2),
          1: FlexColumnWidth(),
          2: FlexColumnWidth(),
          3: FlexColumnWidth(1.2),
        },
        defaultVerticalAlignment: TableCellVerticalAlignment.middle,
        border: const TableBorder(horizontalInside: BorderSide(color: Colors.white10)),
        children: [
          const TableRow(
            children: [
              Text('Metric'),
              Text('Now', textAlign: TextAlign.end),
              Text('Prior', textAlign: TextAlign.end),
              Padding(
                padding: EdgeInsets.symmetric(vertical: 10),
                child: Text('Change', textAlign: TextAlign.end),
              ),
            ],
          ),
          for (final (label, now, before, total) in items)
            TableRow(
              children: [
                Padding(padding: const EdgeInsets.symmetric(vertical: 10), child: Text(label)),
                Text(
                  _num(now),
                  textAlign: TextAlign.end,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                Text(
                  _num(before),
                  textAlign: TextAlign.end,
                  style: const TextStyle(color: mutedText),
                ),
                _change(now, before, total),
              ],
            ),
        ],
      ),
    ),
  ]);

  Widget _change(Object? now, Object? before, bool total) {
    if (now is! num || before is! num) return const Text('–', textAlign: TextAlign.end);
    final diff = now - before;
    final absolute = total || before == 0;
    final amount = absolute ? _num(diff.abs()) : '${(100 * diff.abs() / before).round()}%';
    final sign = diff > 0 ? '+' : '−';
    final unchanged = diff == 0 || amount == '0%';
    return Text(
      unchanged ? amount : '$sign$amount',
      textAlign: TextAlign.end,
      style: TextStyle(
        color: unchanged
            ? mutedText
            : diff > 0
            ? speakingGreen
            : danger,
      ),
    );
  }
}

/// A bar per stretch of time; hover or hold a bar for its time and number. Stretches with nothing recorded show as a
/// faint stub.
class _Chart extends StatelessWidget {
  const _Chart(this.title, this.points, this.field, this.label, {this.extra});
  final String title;
  final List<Map<String, dynamic>> points;
  final String field;
  final String Function(Map<String, dynamic>) label;
  final String? Function(Map<String, dynamic>)? extra;

  @override
  Widget build(BuildContext context) {
    final values = [for (final p in points) p[field] as num?];
    final most = values.fold<num>(0, (a, v) => v != null && v > a ? v : a);
    final known = values.whereType<num>().toList();
    const height = 120.0;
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
                  // The scale: the most at the top, 0 at the bottom.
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
                          for (var i = 0; i < points.length; i++)
                            Expanded(
                              child: Tooltip(
                                message: [
                                  '${label(points[i])}: ${values[i] == null ? 'not recorded' : _num(values[i])}',
                                  if (values[i] == null ? null : extra?.call(points[i]) case final String more) more,
                                ].join('\n'),
                                child: Container(
                                  // The whole column answers the hover, not just the bar.
                                  color: Colors.transparent,
                                  alignment: Alignment.bottomCenter,
                                  padding: EdgeInsets.symmetric(horizontal: points.length > 40 ? 0.5 : 1.5),
                                  child: Container(
                                    height: values[i] == null || most == 0
                                        ? 2
                                        : math.max(2, (height - 2) * values[i]! / most),
                                    decoration: BoxDecoration(
                                      color: values[i] == null
                                          ? mutedText.withValues(alpha: .15)
                                          : values[i] == 0
                                          ? mutedText.withValues(alpha: .3)
                                          : accent,
                                      borderRadius: const BorderRadius.vertical(top: Radius.circular(3)),
                                    ),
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
            if (points.isNotEmpty)
              SizedBox(
                width: double.infinity,
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  spacing: 8,
                  children: [
                    Text(label(points.first), style: const TextStyle(color: mutedText, fontSize: 11)),
                    if (known.isNotEmpty)
                      Text(switch (field) {
                        'accounts' => 'now ${_num(known.last)}',
                        'voiceHours' ||
                        'signups' ||
                        'messages' => 'in all ${_num(known.fold<num>(0, (a, v) => a + v))}',
                        _ => 'most ${_num(most)}',
                      }, style: const TextStyle(color: mutedText, fontSize: 11)),
                    Text(label(points.last), style: const TextStyle(color: mutedText, fontSize: 11)),
                  ],
                ),
              ),
          ],
        ),
      ),
    ]);
  }
}
