// For Destinova's admins: how many people signed up, are online, in voice and active, the sign-ups of the last 30
// days, and growth charts over time (growth_view.dart). Refreshes itself every 15 seconds while open.

import 'package:material_ui/material_ui.dart';

import '../l10n/language.dart';
import '../main.dart';
import '../visible_timer.dart';
import 'earnings_view.dart';
import 'growth_view.dart';
import 'settings_screen.dart';
import 'theme.dart';
import 'window_active.dart' show windowShown;

class StatsScreen extends StatefulWidget {
  const StatsScreen({super.key});

  @override
  State<StatsScreen> createState() => _StatsScreenState();
}

class _StatsScreenState extends State<StatsScreen> {
  Map<String, dynamic>? stats;
  Object? error;
  late final VisibleTimer timer;

  @override
  void initState() {
    super.initState();
    // After the first frame: _load looks up AppScope, which can't be done during initState.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load();
    });
    timer = VisibleTimer(windowShown, const Duration(seconds: 15), _load, refreshOnResume: true);
  }

  @override
  void dispose() {
    timer.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final fresh = await AppScope.of(context).api.adminStats();
      if (mounted) {
        setState(() {
          stats = fresh;
          error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = stats;
    return SettingsPage(
      title: 'Statistics',
      actions: [IconButton(onPressed: _load, icon: const Icon(Icons.refresh), tooltip: 'Refresh')],
      children: [
        if (s == null)
          error != null
              ? Text('$error', style: const TextStyle(color: danger))
              : const Center(
                  child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()),
                )
        else ...[
          if (error != null)
            const Text('Refresh failed. Showing the last available figures.', style: TextStyle(color: danger)),
          StatsDashboard(stats: s),
        ],
      ],
    );
  }
}

class StatsDashboard extends StatefulWidget {
  const StatsDashboard({super.key, required this.stats});
  final Map<String, dynamic> stats;

  @override
  State<StatsDashboard> createState() => _StatsDashboardState();
}

enum _Page { overview, growth, earnings, server }

class _StatsDashboardState extends State<StatsDashboard> {
  _Page page = _Page.overview;

  @override
  Widget build(BuildContext context) {
    final s = widget.stats;
    final owner = AppScope.of(context).api.owner;
    final machine = s['machine'] as Map<String, dynamic>?;
    final voice = s['voiceServer'] as String?;
    final warnings = [
      ...(machine?['warnings'] as List? ?? const []).cast<String>(),
      if (voice != null && voice != 'ok') 'Voice server unavailable ($voice).',
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SegmentedButton<_Page>(
          showSelectedIcon: false,
          // Four on a narrow phone: closer to the edges, and smaller rather than a word broken in two.
          style: const ButtonStyle(padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 6))),
          segments: [
            for (final (value, label) in [
              (_Page.overview, 'Overview'),
              (_Page.growth, 'Growth'),
              // Only the owners: what the shop earns.
              if (owner) (_Page.earnings, 'Earnings'),
              (_Page.server, 'Server'),
            ])
              ButtonSegment(value: value, label: FittedBox(fit: BoxFit.scaleDown, child: Text(label, softWrap: false))),
          ],
          selected: {page},
          onSelectionChanged: (selection) => setState(() => page = selection.single),
        ),
        const SizedBox(height: 16),
        if (warnings.isNotEmpty)
          SettingsSection('Needs attention', [
            for (final warning in warnings)
              ListTile(
                leading: const Icon(Icons.warning_amber_rounded, color: danger),
                title: Text(warning),
                trailing: page == _Page.server ? null : const Icon(Icons.chevron_right),
                onTap: page == _Page.server ? null : () => setState(() => page = _Page.server),
              ),
          ])
        else if (page != _Page.growth && page != _Page.earnings)
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Row(
              children: [
                Icon(
                  machine == null || voice == null ? Icons.info_outline : Icons.check_circle_rounded,
                  size: 18,
                  color: machine == null || voice == null ? mutedText : speakingGreen,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    machine == null
                        ? 'Server metrics unavailable'
                        : voice == null
                        ? 'Voice status unavailable'
                        : 'Server healthy',
                  ),
                ),
              ],
            ),
          ),
        if (page == _Page.overview) ..._overview(s, context.l10n),
        if (page == _Page.growth) const GrowthSection(),
        if (page == _Page.earnings && owner) const EarningsSection(),
        if (page == _Page.server && machine != null) ..._machine(machine, voice),
      ],
    );
  }
}

List<Widget> _overview(Map<String, dynamic> s, AppLocalizations strings) {
  final users = s['users'];
  final active = s['active'];
  return [
    _Highlights([
      ('Online', s['online'], Icons.circle, speakingGreen),
      ('In voice', s['voice']?['people'], Icons.headset_mic_rounded, accent),
      ('Voice rooms', s['voice']?['rooms'], Icons.graphic_eq_rounded, accent),
    ]),
    SettingsSection('User activity', [
      _Metric('Active users · last 24 hours', active['day']),
      _Metric('Active users · last 7 days', active['week']),
      _Metric('Active users · last 30 days', active['month']),
      const Padding(
        padding: EdgeInsets.all(14),
        child: Text(
          'Online users have the app open. Active users used the app during the period shown, tracked to the nearest hour.',
          style: TextStyle(color: mutedText, fontSize: 12),
        ),
      ),
    ]),
    SettingsSection('Accounts', [
      _Metric('Registered', users['total']),
      _Metric('Awaiting verification', users['unverified']),
      _Metric('Suspended', users['suspended']),
    ]),
    if (s['apps'] is Map) SettingsSection('Apps', _apps((s['apps'] as Map).cast<String, dynamic>(), strings)),
    SettingsSection('Sign-ups', [
      _Metric('Today (UTC)', users['today']),
      _Metric('Last 7 days', users['week']),
      _Metric('Last 30 days', users['month']),
      if ((s['signupsPerDay'] as List).isNotEmpty)
        _SignupChart([for (final d in s['signupsPerDay'] as List) (d['day'] as String, (d['count'] as num).toInt())]),
    ]),
    if (s['signupsTodayByPlatform'] case final Map counts)
      SettingsSection(strings.signupsByApp, [
        for (final entry in _appNames(strings).entries) _Metric(entry.value, counts[entry.key] ?? 0),
        if (counts['unknown'] != 0 && counts['unknown'] != null) _Metric(strings.signupsUnknown, counts['unknown']),
      ]),
    SettingsSection('Messages and conversations', [
      _Metric('Messages today (UTC)', s['messages']['today']),
      _Metric('All messages', s['messages']['total']),
      _Metric('Servers', s['servers']),
      _Metric('Group chats', s['groupChats']),
      _Metric('Direct chats', s['dms']),
    ]),
    SettingsSection('Newest accounts', [
      for (final u in s['newest'] as List) _Metric(u['username'] as String, _ago((u['joinedAt'] as num).toInt())),
      if ((s['newest'] as List).isEmpty) const ListTile(title: Text('No accounts yet')),
    ]),
  ];
}

String _bytes(num n) {
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var v = n.toDouble();
  var i = 0;
  while (v >= 1000 && i < units.length - 1) {
    v /= 1000;
    i++;
  }
  return '${v < 10 && i > 0 ? v.toStringAsFixed(1) : v.round()} ${units[i]}';
}

String _duration(int seconds) {
  final d = Duration(seconds: seconds);
  if (d.inDays >= 1) return '${d.inDays} day${d.inDays == 1 ? '' : 's'}';
  if (d.inHours >= 1) return '${d.inHours} h';
  return '${d.inMinutes} min';
}

List<Widget> _machine(Map<String, dynamic> m, String? voiceServer) {
  final traffic = m['traffic'] as Map<String, dynamic>?;
  final speed = m['speed'] as Map<String, dynamic>?;
  final memory = m['memory'] as Map<String, dynamic>;
  final disk = m['disk'] as Map<String, dynamic>?;
  final cpu = (m['cpuMinute'] ?? m['cpu']) as num;
  return [
    SettingsSection('Resources', [
      _usage(
        'CPU',
        cpu,
        100,
        85,
        detail: m['cpuMinute'] == null
            ? "${m['cores']} cores · current usage"
            : "${m['cores']} cores · 1 min average · ${m['cpu']}% now",
      ),
      _usage('Memory', memory['used'], memory['total'], 90),
      if (disk != null) _usage('Disk', disk['used'], disk['total'], 85),
      if (m['cpuBackground'] case final num background)
        _Metric('Background CPU', '$background%', detail: 'Video processing yields to voice'),
      if (m['load'] case [final num one, final num five, final num fifteen])
        _Metric(
          'Load average',
          '${_loadText(one)} / ${_loadText(five)} / ${_loadText(fifteen)}',
          detail: "1 / 5 / 15 min · ${m['cores']} cores",
          alert: five > (m['cores'] as num),
        ),
    ]),
    if (traffic != null || speed != null)
      SettingsSection('Network', [
        if (traffic != null) ...[
          _usage('Monthly traffic used', traffic['out'], traffic['limit'], 80),
          _Metric(
            'Remaining this month',
            _bytes(((traffic['limit'] as num) - (traffic['out'] as num)).clamp(0, double.infinity)),
          ),
          _Metric(
            'Projected month-end usage',
            _bytes(traffic['expected']),
            alert: (traffic['expected'] as num) > (traffic['limit'] as num),
          ),
        ],
        if (speed != null) ...[
          _Metric('Sending', "${speed['outMbps']} Mbit/s"),
          _Metric('Receiving', "${speed['inMbps']} Mbit/s"),
        ],
      ]),
    SettingsSection('Services', [
      _Metric(
        'Voice server',
        voiceServer == 'ok' ? 'OK' : voiceServer,
        alert: voiceServer != null && voiceServer != 'ok',
      ),
      _Metric('Machine uptime', _duration((m['uptime'] as num).toInt())),
      _Metric('Since last update', _duration((m['serverUptime'] as num).toInt())),
    ]),
    if (m['programs'] case final List programs when programs.isNotEmpty)
      SettingsSection('CPU by program · now', [
        for (final p in programs) _Metric(_programName(p['name']), "${p['cpu']}%", alert: (p['cpu'] as num) > 70),
      ]),
    if (m['busyTimes'] case final List busy when busy.isNotEmpty)
      SettingsSection('Average CPU during spikes · last 14 days', [
        for (final b in busy.cast<Map<String, dynamic>>()) _busyEvent(b),
      ]),
  ];
}

Widget _usage(String label, num used, num total, int threshold, {String? detail}) {
  final ratio = total > 0 ? used / total : null;
  return _Metric(
    label,
    ratio == null ? null : '${(ratio * 100).round()}%',
    detail: detail ?? '${_bytes(used)} of ${_bytes(total)}',
    progress: ratio?.clamp(0.0, 1.0).toDouble(),
    alert: ratio != null && ratio * 100 > threshold,
  );
}

Map<String, String> _appNames(AppLocalizations strings) =>
    {'windows': 'Windows', 'android': 'Android', 'ios': 'iPhone / iPad', 'browser': strings.signupsBrowser};

/// How many people use each app (ever, and in the last 30 days), and where the Windows and Android copies came from.
List<Widget> _apps(Map<String, dynamic> apps, AppLocalizations strings) {
  final names = _appNames(strings);
  const sources = {
    'windows': {'microsoft': 'Microsoft Store', 'none': 'Installer (.exe)'},
    'android': {'google': 'Google Play', 'none': 'APK from the site'},
  };
  String count(Map<String, dynamic>? m) => '${m?['total'] ?? 0} · ${m?['month'] ?? 0} last 30 days';
  return [
    for (final MapEntry(key: platform, value: app as Map) in apps.entries) ...[
      _Metric(names[platform] ?? platform, count(app.cast<String, dynamic>())),
      if (sources[platform] case final from?)
        for (final (key, label) in [...from.entries.map((e) => (e.key, e.value)), ('unknown', 'Not known yet (older app)')])
          if (key != 'unknown' || (app['from'] as Map?)?[key] != null)
            Padding(
              padding: const EdgeInsets.only(left: 16),
              child: _Metric(label, count(((app['from'] as Map?)?[key] as Map?)?.cast<String, dynamic>())),
            ),
    ],
    const Padding(
      padding: EdgeInsets.all(14),
      child: Text(
        'Everyone who has used each app, and who used it in the last 30 days. Apps from before this update don\'t say '
        'where they came from until they update.',
        style: TextStyle(color: mutedText, fontSize: 12),
      ),
    ),
  ];
}

class _Metric extends StatelessWidget {
  const _Metric(this.label, this.value, {this.detail, this.progress, this.alert = false});
  final String label;
  final Object? value;
  final String? detail;
  final double? progress;
  final bool alert;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 12,
          children: [
            Text(label),
            Text(
              '${value ?? '—'}',
              textAlign: TextAlign.end,
              style: TextStyle(fontWeight: FontWeight.w700, color: alert ? danger : null),
            ),
          ],
        ),
        if (progress != null) ...[
          const SizedBox(height: 8),
          LinearProgressIndicator(value: progress, color: alert ? danger : accent, backgroundColor: Colors.white10),
        ],
        if (detail != null) ...[
          const SizedBox(height: 5),
          Text(detail!, style: const TextStyle(fontSize: 12, color: mutedText)),
        ],
      ],
    ),
  );
}

Widget _busyEvent(Map<String, dynamic> b) {
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  String two(int n) => n.toString().padLeft(2, '0');
  final from = DateTime.fromMillisecondsSinceEpoch((b['from'] as num).toInt());
  final toMs = b['to'] as num?;
  final to = toMs == null ? null : DateTime.fromMillisecondsSinceEpoch(toMs.toInt());
  final minutes = (to ?? DateTime.now()).difference(from).inMinutes;
  final when =
      '${months[from.month - 1]} ${from.day}, ${two(from.hour)}:${two(from.minute)} '
      '${to == null ? 'until now' : 'to ${two(to.hour)}:${two(to.minute)}'} ($minutes min)';
  final programs = [
    for (final p in ((b['programs'] as List?) ?? const []).cast<Map<String, dynamic>>().take(3))
      '${_programName(p['name'] as String)} ${p['cpu']}%',
  ];
  return _Metric(when, "${b['cpu']}%", detail: programs.isEmpty ? null : programs.join('\n'), alert: to == null);
}

String _loadText(num n) => n.toStringAsFixed(n >= 10 ? 0 : 1);

/// What each program on the server is, in plain words.
String _programName(String name) => switch (name) {
  'livekit-server' => 'Voice server (livekit-server)',
  'ffmpeg' => 'Making videos smaller (ffmpeg)',
  'caddy' => 'Web server (caddy)',
  'node (live site)' => 'Live site server (node)',
  'node (test site)' => 'Test site server (node)',
  _ => name,
};

String _ago(int ms) {
  final d = DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(ms));
  if (d.inMinutes < 1) return 'just now';
  if (d.inHours < 1) return '${d.inMinutes} min ago';
  if (d.inDays < 1) return '${d.inHours} h ago';
  return '${d.inDays} day${d.inDays == 1 ? '' : 's'} ago';
}

class _Highlights extends StatelessWidget {
  const _Highlights(this.tiles);

  final List<(String, Object?, IconData, Color)> tiles;

  @override
  Widget build(BuildContext context) => SettingsSection('Right now', [
    Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (label, value, icon, color) in tiles)
            Expanded(
              child: Column(
                children: [
                  Icon(icon, size: 18, color: color),
                  const SizedBox(height: 6),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text('${value ?? '—'}', style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800)),
                  ),
                  Text(
                    label,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: mutedText, fontSize: 13),
                  ),
                ],
              ),
            ),
        ],
      ),
    ),
  ]);
}

/// A bar per day; hover or hold a bar for its date and count.
class _SignupChart extends StatelessWidget {
  const _SignupChart(this.days);
  final List<(String, int)> days;

  @override
  Widget build(BuildContext context) {
    final most = days.fold(0, (a, d) => d.$2 > a ? d.$2 : a);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 120,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (final (day, count) in days)
                  Expanded(
                    child: Tooltip(
                      message: '$day: $count',
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 1.5),
                        child: Container(
                          height: most == 0 ? 2 : 2 + 118 * count / most,
                          decoration: BoxDecoration(
                            color: count == 0 ? mutedText.withValues(alpha: .25) : accent,
                            borderRadius: const BorderRadius.vertical(top: Radius.circular(3)),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 8,
            children: [
              Text(days.first.$1.substring(5), style: const TextStyle(color: mutedText, fontSize: 11)),
              Text('Peak $most', style: const TextStyle(color: mutedText, fontSize: 11)),
              Text('today', style: const TextStyle(color: mutedText, fontSize: 11)),
            ],
          ),
        ],
      ),
    );
  }
}
