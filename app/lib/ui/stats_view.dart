// For Destinova's admins: how many people signed up, are online, in voice and active, the sign-ups of the last 30
// days, and growth charts over time (growth_view.dart). Refreshes itself every 15 seconds while open.

import 'package:material_ui/material_ui.dart';

import '../main.dart';
import '../visible_timer.dart';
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
          if (s['machine'] case final Map<String, dynamic> m) ..._machine(m, s['voiceServer'] as String?),
          _Tiles('Right now', [
            ('Online', s['online'], Icons.circle, speakingGreen),
            ('In voice', s['voice']?['people'] ?? '?', Icons.headset_mic_rounded, accent),
            ('Voice rooms in use', s['voice']?['rooms'] ?? '?', Icons.graphic_eq_rounded, accent),
          ]),
          _Tiles('Accounts', [
            ('Registered', s['users']['total'], Icons.people_alt_rounded, accent),
            ('New today', s['users']['today'], Icons.person_add_alt_1_rounded, accent),
            ('New this week', s['users']['week'], Icons.date_range_rounded, accent),
            ('New this month', s['users']['month'], Icons.calendar_month_rounded, accent),
            ('Signing up (code not entered)', s['users']['unverified'], Icons.mark_email_unread_outlined, mutedText),
            ('Suspended', s['users']['suspended'], Icons.block, danger),
          ]),
          _Tiles('Using it', [
            ('Active today', s['active']['day'], Icons.today_rounded, accent),
            ('Active this week', s['active']['week'], Icons.view_week_rounded, accent),
            ('Active this month', s['active']['month'], Icons.insights_rounded, accent),
            ('Messages today', s['messages']['today'], Icons.chat_bubble_outline_rounded, accent),
            ('Messages in all', s['messages']['total'], Icons.forum_outlined, accent),
            ('Servers', s['servers'], Icons.dns_rounded, accent),
            ('Group chats', s['groupChats'], Icons.groups_rounded, accent),
            ('DMs', s['dms'], Icons.person_rounded, accent),
          ]),
          SettingsSection('Sign-ups, last 30 days', [
            _SignupChart([
              for (final d in s['signupsPerDay'] as List) (d['day'] as String, (d['count'] as num).toInt()),
            ]),
          ]),
          const GrowthSection(),
          SettingsSection('Newest accounts', [
            for (final u in s['newest'] as List)
              ListTile(
                dense: true,
                leading: const Icon(Icons.person_outline),
                title: Text(u['username'] as String),
                trailing: Text(_ago((u['joinedAt'] as num).toInt()), style: const TextStyle(color: mutedText)),
              ),
          ]),
          const Text(
            '“Online” is whose app is open now. “Active” is who used Destinova in that time (to within an hour).',
            style: TextStyle(color: mutedText, fontSize: 12),
          ),
        ],
      ],
    );
  }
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

/// The server section: warnings first (or that all is well), then its numbers.
List<Widget> _machine(Map<String, dynamic> m, String? voiceServer) {
  final warnings = [
    ...(m['warnings'] as List? ?? const []).cast<String>(),
    if (voiceServer != null && voiceServer != 'ok') 'The voice server isn’t working: $voiceServer.',
  ];
  final traffic = m['traffic'] as Map<String, dynamic>?;
  final speed = m['speed'] as Map<String, dynamic>?;
  final memory = m['memory'] as Map<String, dynamic>;
  final disk = m['disk'] as Map<String, dynamic>?;
  int percent(num used, num total) => total == 0 ? 0 : (used / total * 100).round();
  return [
    Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: warnings.isEmpty ? cardColor : danger.withValues(alpha: .18),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (warnings.isEmpty)
            const Row(
              children: [
                Icon(Icons.check_circle_rounded, color: speakingGreen),
                SizedBox(width: 10),
                Expanded(child: Text('Everything looks fine.', style: TextStyle(fontWeight: FontWeight.w600))),
              ],
            )
          else
            for (final w in warnings)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.warning_amber_rounded, color: danger, size: 20),
                    const SizedBox(width: 10),
                    Expanded(child: Text(w, style: const TextStyle(fontWeight: FontWeight.w600))),
                  ],
                ),
              ),
        ],
      ),
    ),
    _Tiles('Server', [
      if (traffic != null) ...[
        (
          'Traffic left this month (${_bytes(traffic['out'] as num)} of ${_bytes(traffic['limit'] as num)} used)',
          _bytes(((traffic['limit'] as num) - (traffic['out'] as num)).clamp(0, double.infinity)),
          Icons.data_usage_rounded,
          accent,
        ),
        (
          'Traffic by the month’s end, at this pace',
          _bytes(traffic['expected'] as num),
          Icons.trending_up_rounded,
          (traffic['expected'] as num) > (traffic['limit'] as num) ? danger : accent,
        ),
      ],
      if (speed != null) ...[
        ('Sending now (Mbit/s)', speed['outMbps'], Icons.upload_rounded, accent),
        ('Receiving now (Mbit/s)', speed['inMbps'], Icons.download_rounded, accent),
      ],
      // Older servers only send `cpu` (the last 5 seconds).
      if (m['cpuMinute'] case final num minute)
        ('Processor, last minute (${m['cores']} cores; now ${m['cpu']}%)', '$minute%', Icons.memory_rounded, minute > 85 ? danger : accent)
      else
        ('Processor (${m['cores']} cores)', '${m['cpu']}%', Icons.memory_rounded, (m['cpu'] as num) > 85 ? danger : accent),
      if (m['cpuBackground'] case final num background)
        ('Background work now (videos; gives way to voice)', '$background%', Icons.hourglass_bottom_rounded, accent),
      if (m['load'] case [final num one, final num five, final num fifteen])
        (
          'Load, 1 / 5 / 15 min (${m['cores']} = all cores busy)',
          '${_loadText(one)} / ${_loadText(five)} / ${_loadText(fifteen)}',
          Icons.speed_rounded,
          five > (m['cores'] as num) ? danger : accent,
        ),
      (
        'Memory (${_bytes(memory['used'] as num)} of ${_bytes(memory['total'] as num)})',
        '${percent(memory['used'] as num, memory['total'] as num)}%',
        Icons.developer_board_rounded,
        accent,
      ),
      if (disk != null)
        (
          'Disk (${_bytes(disk['used'] as num)} of ${_bytes(disk['total'] as num)})',
          '${percent(disk['used'] as num, disk['total'] as num)}%',
          Icons.storage_rounded,
          accent,
        ),
      (
        'Voice server',
        voiceServer == 'ok' ? 'OK' : (voiceServer ?? '?'),
        Icons.graphic_eq_rounded,
        voiceServer == 'ok' ? speakingGreen : danger,
      ),
      ('Running for (machine)', _duration((m['uptime'] as num).toInt()), Icons.timer_outlined, accent),
      ('Since the last update', _duration((m['serverUptime'] as num).toInt()), Icons.update_rounded, accent),
    ]),
    if (m['programs'] case final List programs when programs.isNotEmpty)
      _Tiles('Busiest programs now (share of the whole processor)', [
        for (final p in programs.cast<Map<String, dynamic>>())
          (_programName(p['name'] as String), '${p['cpu']}%', Icons.apps_rounded, (p['cpu'] as num) > 70 ? danger : accent),
      ]),
    // When the processor stayed busy in the last two weeks, and what was busy then (older servers don't send it).
    if (m['busyTimes'] case final List busy when busy.isNotEmpty)
      _Tiles('Busy times, last two weeks (processor average; busiest programs then)', [
        for (final b in busy.cast<Map<String, dynamic>>())
          (
            _busyLabel(b),
            '${b['cpu']}%',
            b['to'] == null ? Icons.warning_amber_rounded : Icons.history_rounded,
            b['to'] == null ? danger : accent,
          ),
      ]),
  ];
}

/// "Dec 11, 23:22 to 23:39 (17 min): Test site server (node) 48%, Voice server (livekit-server) 30%".
String _busyLabel(Map<String, dynamic> b) {
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  String two(int n) => n.toString().padLeft(2, '0');
  final from = DateTime.fromMillisecondsSinceEpoch((b['from'] as num).toInt());
  final toMs = b['to'] as num?;
  final to = toMs == null ? null : DateTime.fromMillisecondsSinceEpoch(toMs.toInt());
  final minutes = (to ?? DateTime.now()).difference(from).inMinutes;
  final when = '${months[from.month - 1]} ${from.day}, ${two(from.hour)}:${two(from.minute)} '
      '${to == null ? 'until now' : 'to ${two(to.hour)}:${two(to.minute)}'} ($minutes min)';
  final programs = [
    for (final p in ((b['programs'] as List?) ?? const []).cast<Map<String, dynamic>>().take(3))
      '${_programName(p['name'] as String)} ${p['cpu']}%',
  ];
  return programs.isEmpty ? when : '$when: ${programs.join(', ')}';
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

class _Tiles extends StatelessWidget {
  const _Tiles(this.title, this.tiles);
  final String title;
  final List<(String, Object?, IconData, Color)> tiles;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 20),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
          child: Text(
            title,
            style: const TextStyle(color: mutedText, fontWeight: FontWeight.w600),
          ),
        ),
        LayoutBuilder(
          builder: (context, box) {
            final columns = box.maxWidth > 560 ? 3 : 2;
            final width = (box.maxWidth - 10 * (columns - 1)) / columns;
            return Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final (label, value, icon, color) in tiles)
                  Container(
                    width: width,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(14)),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(icon, size: 18, color: color),
                        const SizedBox(height: 8),
                        Text('$value', style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800)),
                        Text(label, style: const TextStyle(color: mutedText, fontSize: 12)),
                      ],
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    ),
  );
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
          Row(
            children: [
              Text(days.first.$1.substring(5), style: const TextStyle(color: mutedText, fontSize: 11)),
              const Spacer(),
              Text('most in a day: $most', style: const TextStyle(color: mutedText, fontSize: 11)),
              const Spacer(),
              Text('today', style: const TextStyle(color: mutedText, fontSize: 11)),
            ],
          ),
        ],
      ),
    );
  }
}
