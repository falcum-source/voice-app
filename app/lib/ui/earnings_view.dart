// Earnings in Statistics, for the owners only (GET /api/admin/earnings; server/earnings.mjs): what the shop sold,
// today, this week, this month and ever; what reaches the owner after the stores' and processors' fees and the VAT on
// web sales (estimates); by place, by kind and by item; a bar per day for the last 30 days; members; refunds; and the
// newest sales. Refreshes every minute while open.
import 'package:material_ui/material_ui.dart';

import '../main.dart';
import '../visible_timer.dart';
import 'settings_screen.dart';
import 'theme.dart';
import 'window_active.dart' show windowShown;

class EarningsSection extends StatefulWidget {
  const EarningsSection({super.key});

  @override
  State<EarningsSection> createState() => _EarningsSectionState();
}

class _EarningsSectionState extends State<EarningsSection> {
  Map<String, dynamic>? data;
  Object? error;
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
    try {
      final fresh = await AppScope.of(context).api.adminEarnings();
      if (mounted) {
        setState(() {
          data = fresh;
          error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = data;
    if (d == null) {
      return error != null
          ? Text('$error', style: const TextStyle(color: danger))
          : const Center(
              child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()),
            );
    }
    final all = d['all'] as Map<String, dynamic>;
    final members = (d['members'] as Map?)?.cast<String, dynamic>() ?? const {};
    final paidMembers = members.entries
        .where((e) => _places.containsKey(e.key))
        .fold<int>(0, (a, e) => a + (e.value as num).toInt());
    final launched = d['shopLaunchedAt'] as num?;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (error != null) const Text('Refresh failed. Showing the last figures.', style: TextStyle(color: danger)),
        SettingsSection('Earned', [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            // Four in a row where there's room, two by two on a phone.
            child: LayoutBuilder(
              builder: (context, box) {
                final tiles = [
                  _Big('Today', d['today']),
                  _Big('7 days', d['week']),
                  _Big('30 days', d['month']),
                  _Big('All time', all),
                ];
                if (box.maxWidth >= 560) return Row(children: tiles);
                return Column(
                  children: [
                    Row(children: tiles.sublist(0, 2)),
                    const SizedBox(height: 18),
                    Row(children: tiles.sublist(2)),
                  ],
                );
              },
            ),
          ),
          const _Note('What buyers paid, VAT included. Below each: what reaches you after fees and VAT (estimated).'),
        ]),
        SettingsSection('Last 30 days', [
          _DayChart([
            for (final day in (d['perDay'] as List).cast<Map<String, dynamic>>())
              (day['day'] as String, (day['gross'] as num).toInt(), (day['sales'] as num).toInt()),
          ]),
        ]),
        SettingsSection('All time', [
          _Row('Sales', '${all['sales']}'),
          _Row('Buyers', '${all['buyers']}'),
          _Row('Paid by buyers', _eur(all['gross'])),
          _Row('Store and payment fees', '− ${_eur(all['fees'])}', detail: 'Estimated'),
          _Row(
            'VAT on web sales',
            '− ${_eur(all['vat'])}',
            detail:
                'Estimated at ${((d['webVat'] as num) * 100).round()}% on Stripe and PayPal sales: set it aside for '
                'your VAT return. Apple and Google pay the VAT on their own sales.',
          ),
          _Row('Yours', _eur(all['net']), strong: true),
          _Row(
            'Average per buyer',
            (all['buyers'] as num) > 0 ? _eur((all['gross'] as num) / (all['buyers'] as num)) : '—',
          ),
          _Row('Refunds', '${all['refunds']} · ${_eur(all['refunded'])}', alert: (all['refunds'] as num) > 0),
        ]),
        if ((d['months'] as List).isNotEmpty)
          SettingsSection('By month', [
            for (final m in (d['months'] as List).cast<Map<String, dynamic>>())
              _Row(
                _month(m['key'] as String),
                _eur(m['gross']),
                detail: '${m['sales']} sales · yours ${_eur(m['net'])}',
              ),
          ]),
        SettingsSection('Where it was paid', [
          for (final s in (d['bySource'] as List).cast<Map<String, dynamic>>())
            _Row(
              _places[s['key']] ?? '${s['key']}',
              _eur(s['gross']),
              detail: '${s['sales']} sales · fee ${_eur(s['fees'])} · yours ${_eur(s['net'])}',
            ),
          if ((d['bySource'] as List).isEmpty) const _Row('No sales yet', ''),
        ]),
        SettingsSection('What sold', [
          for (final k in (d['byKind'] as List).cast<Map<String, dynamic>>())
            _Row(_kinds[k['key']] ?? '${k['key']}', _eur(k['gross']), detail: '${k['sales']} sales'),
          if ((d['byKind'] as List).isEmpty) const _Row('No sales yet', ''),
        ]),
        if ((d['byItem'] as List).any((i) => _cardItem(i['key'])))
          SettingsSection('Best-selling cards and packs', [
            for (final i
                in (d['byItem'] as List).cast<Map<String, dynamic>>().where((i) => _cardItem(i['key'])).take(10))
              _Row(_item(i['key'] as String), _eur(i['gross']), detail: '${i['sales']} sales'),
          ]),
        SettingsSection('Subscriptions and shop', [
          _Row('Paid Streamer plans', '$paidMembers'),
          if (d['supporters'] != null) _Row('Paying Supporters now', '${d['supporters']}'),
          if ((members['gift'] as num? ?? 0) > 0) _Row('Streamer gifts', '${members['gift']}'),
          _Row('Shop launched', launched == null ? 'Not yet' : _date(launched.toInt())),
        ]),
        SettingsSection('Newest sales', [
          for (final s in (d['latest'] as List).cast<Map<String, dynamic>>())
            _Row(
              _item('${s['kind']}:${s['item']}'),
              '${s['currency'] == 'EUR' ? _eur(s['amount']) : '${((s['amount'] as num) / 100).toStringAsFixed(2)} ${s['currency']}'}'
              '${s['refunded'] == true ? ' · refunded' : ''}',
              detail:
                  '${_places[s['source']] ?? s['source']} · ${_date((s['at'] as num).toInt())}'
                  '${s['estimated'] == true ? ' · list price' : ''}',
              alert: s['refunded'] == true,
            ),
          if ((d['latest'] as List).isEmpty) const _Row('No sales yet', ''),
        ]),
        _Note(
          'Fees used: ${(d['fees'] as List).join('; ')}. '
          '${(d['estimated'] as num) > 0 ? '${d['estimated']} sales show the list price because the store didn\'t report one. ' : ''}'
          '${(d['otherCurrencies'] as num) > 0 ? '${d['otherCurrencies']} sales in other currencies are only in Newest sales. ' : ''}'
          'Payouts and exact fees are in App Store Connect, Play Console, Stripe and PayPal.',
        ),
      ],
    );
  }
}

const _places = {'stripe': 'Stripe (card)', 'paypal': 'PayPal', 'apple': 'App Store', 'google': 'Google Play'};
const _kinds = {'style': 'Card styles', 'bundle': 'Card packs', 'membership': 'Streamer', 'supporter': 'Supporter'};

bool _cardItem(String key) => key.startsWith('style:') || key.startsWith('bundle:');

String _eur(Object? cents) {
  // (whole cents first: an average can be anything between, and 199,7 cents is €2,00, not €1,00)
  final v = ((cents as num?) ?? 0).round();
  final whole = (v.abs() ~/ 100).toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+$)'), (_) => '.');
  final rest = (v.abs() % 100).toString().padLeft(2, '0');
  return '${v < 0 ? '−' : ''}€$whole,$rest';
}

String _item(String key) {
  final parts = key.split(':');
  if (parts.first == 'membership') return 'Streamer';
  if (parts.first == 'supporter') return 'Supporter';
  final name = parts.last
      .split(RegExp('[-_]'))
      .map((w) => w.isEmpty ? w : w[0].toUpperCase() + w.substring(1))
      .join(' ');
  return parts.first == 'bundle' ? '$name pack' : '$name card';
}

const _months = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

String _month(String key) {
  final p = key.split('-');
  return '${_months[int.parse(p[1]) - 1]} ${p[0]}';
}

String _date(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  String two(int n) => n.toString().padLeft(2, '0');
  return '${d.day} ${_months[d.month - 1].substring(0, 3)} ${d.year}, ${two(d.hour)}:${two(d.minute)}';
}

class _Big extends StatelessWidget {
  const _Big(this.label, this.figures);
  final String label;
  final Object? figures;

  @override
  Widget build(BuildContext context) {
    final f = (figures as Map?)?.cast<String, dynamic>() ?? const {};
    return Expanded(
      child: Column(
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(_eur(f['gross']), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
          ),
          const SizedBox(height: 2),
          Text(label, style: const TextStyle(color: mutedText, fontSize: 13)),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              'yours ${_eur(f['net'])} · ${f['sales'] ?? 0}',
              style: const TextStyle(color: speakingGreen, fontSize: 11),
            ),
          ),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row(this.label, this.value, {this.detail, this.alert = false, this.strong = false});
  final String label;
  final String value;
  final String? detail;
  final bool alert;
  final bool strong;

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
            Text(label, style: TextStyle(fontWeight: strong ? FontWeight.w700 : null)),
            Text(
              value,
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: alert
                    ? danger
                    : strong
                    ? speakingGreen
                    : null,
              ),
            ),
          ],
        ),
        if (detail != null) ...[
          const SizedBox(height: 4),
          Text(detail!, style: const TextStyle(fontSize: 12, color: mutedText)),
        ],
      ],
    ),
  );
}

class _Note extends StatelessWidget {
  const _Note(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(14, 4, 14, 14),
    child: Text(text, style: const TextStyle(color: mutedText, fontSize: 12)),
  );
}

/// A bar per day (what buyers paid); hover or hold a bar for its date, amount and number of sales.
class _DayChart extends StatelessWidget {
  const _DayChart(this.days);
  final List<(String, int, int)> days;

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
                for (final (day, cents, sales) in days)
                  Expanded(
                    child: Tooltip(
                      message: '$day: ${_eur(cents)} · $sales sales',
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 1.5),
                        child: Container(
                          height: most == 0 ? 2 : 2 + 118 * cents / most,
                          decoration: BoxDecoration(
                            color: cents == 0 ? mutedText.withValues(alpha: .25) : speakingGreen,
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
              Text('Best day ${_eur(most)}', style: const TextStyle(color: mutedText, fontSize: 11)),
              const Text('today', style: TextStyle(color: mutedText, fontSize: 11)),
            ],
          ),
        ],
      ),
    );
  }
}
