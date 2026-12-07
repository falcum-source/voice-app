// For Destinova's admins: how many people signed up, are online, in voice and active, and the sign-ups of the last
// 30 days. Refreshes itself every 15 seconds while open.
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../main.dart';
import 'settings_screen.dart';
import 'theme.dart';

class StatsScreen extends StatefulWidget {
  const StatsScreen({super.key});

  @override
  State<StatsScreen> createState() => _StatsScreenState();
}

class _StatsScreenState extends State<StatsScreen> {
  Map<String, dynamic>? stats;
  Object? error;
  Timer? timer;

  @override
  void initState() {
    super.initState();
    // After the first frame: _load looks up AppScope, which can't be done during initState.
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
    timer = Timer.periodic(const Duration(seconds: 15), (_) => _load());
  }

  @override
  void dispose() {
    timer?.cancel();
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
