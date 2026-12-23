// Settings → Admin → Cards: every card style in the app, and how each is offered. Only the owners change anything;
// Destinova's admins see it read-only (as with Feature switches). Hidden (only the owners and admins see and use it;
// new batches start so), free, paid (price, shop window), seasonal (free to claim
// until a date), not for sale or for beta testers only (free for the app's testers, nobody else ever gets it; with the
// 'beta-claims' feature switch); and the bundles. Changes apply at once for everyone, with no build or release
// (server/card-catalog.mjs). What someone already got stays theirs whatever is changed here.
import 'dart:async';

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../mobile_store.dart';
import '../main.dart' show AppScope;
import 'beta_cards_view.dart' show CardOnMyProfile;
import 'card_styles.dart';
import 'dialogs.dart';
import 'shop_view.dart' show euros;
import 'theme.dart';

class CardCatalogScreen extends StatefulWidget {
  const CardCatalogScreen({super.key});

  @override
  State<CardCatalogScreen> createState() => _CardCatalogScreenState();
}

const _statusNames = {
  'hidden': 'Hidden',
  'free': 'Free',
  'paid': 'Paid',
  'seasonal': 'Seasonal',
  'off': 'Not for sale',
  'beta': 'Beta testers only',
};

const _statusDetails = {
  'hidden': 'Only you and the admins see and use it. Nobody else, not testers or app reviewers.',
  'free': 'Free for everyone.',
  'paid': 'For sale in the shop, while its shop window lasts.',
  'seasonal': 'Free to claim until a date, kept for good once claimed.',
  'off': 'Not for sale. Whoever has it keeps it.',
  'beta':
      'A thank-you for testers: free for them to claim (with the "Beta tester free cards" switch on for them), '
      'never sold or shown to anyone else. Others see it on a tester\'s card. Whoever claimed it keeps it.',
};

const _statusColors = {
  'hidden': Color(0xFF8A8FA0),
  'free': Color(0xFF5CF0A0),
  'paid': Color(0xFFFFC857),
  'seasonal': Color(0xFF5AA8FF),
  'off': Color(0xFFFF6F6F),
  'beta': Color(0xFFC08BFF),
};

const _banner = Color(0xFF3A4A7A);

String _day(DateTime at) {
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${at.day} ${months[at.month - 1]} ${at.year}';
}

DateTime? _at(Object? ms) => ms is num ? DateTime.fromMillisecondsSinceEpoch(ms.toInt()) : null;

/// The last day of a window that ends at [until] (the start of the day after it).
String _lastDay(DateTime until) => _day(until.subtract(const Duration(minutes: 1)));

class _CardCatalogScreenState extends State<CardCatalogScreen> {
  Map<String, dynamic>? data;
  Object? error;
  String filter = 'all';
  String search = '';

  /// The products found in the phone store; null when not asked.
  Set<String>? storeFound;

  Api get _api => AppScope.of(context).api;

  /// Only the owners change the cards; admins look.
  bool get _canManage => data?['canManage'] == true;

  List<Map<String, dynamic>> get _styles => [
    for (final s in (data?['styles'] as List?) ?? const []) s as Map<String, dynamic>,
  ];
  List<Map<String, dynamic>> get _bundles => [
    for (final b in (data?['bundles'] as List?) ?? const []) b as Map<String, dynamic>,
  ];
  DateTime get _now => _at(data?['now']) ?? DateTime.now();

  /// The statuses the server takes (every one but 'beta' when it doesn't say).
  Set<String> get _knownStatuses => {
    for (final st in (data?['statuses'] as List?) ?? const ['hidden', 'free', 'paid', 'seasonal', 'off'])
      if (st is String) st,
  };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    try {
      // Tells the server which styles this app has first (a new batch comes in hidden).
      final json = _api.owner
          ? await _api.registerCards(cardRegistry()).catchError((Object _) => _api.cardCatalog())
          : await _api.cardCatalog();
      if (!mounted) return;
      setState(() {
        data = json;
        error = null;
      });
      unawaited(_askStore());
    } catch (e) {
      if (mounted) setState(() => error = e);
    }
  }

  Future<void> _askStore() async {
    if (!MobileStore.available) return;
    final ids = {for (final s in _styles) ?s['apple'] as String?, for (final b in _bundles) ?b['apple'] as String?};
    try {
      final found = await MobileStore.prices(ids);
      if (mounted) setState(() => storeFound = found.keys.toSet());
    } catch (_) {}
  }

  Future<bool> _change(Future<Map<String, dynamic>> Function() action, {String? done}) async {
    try {
      final json = await action();
      if (mounted) setState(() => data = json);
      if (!mounted) return true;
      if (done != null) showMessage(context, done);
      unawaited(AppScope.of(context).loadShop());
      return true;
    } catch (e) {
      if (mounted) showError(context, e);
      return false;
    }
  }

  static final _byId = {for (final style in allCardStyles) style.id: style};
  CardStyle _look(String id) => _byId[id] ?? cardStyleOf(id);
  String _name(String id) => _byId[id]?.name ?? id;
  bool _inApp(String id) => _byId.containsKey(id);

  /// One line on how a style is offered: '€0.99 · until 3 Jan 2027', 'Winter · claim until 31 Jan 2027'...
  String _summary(Map<String, dynamic> s) {
    final from = _at(s['from']);
    final until = _at(s['until']);
    final when = [
      if (from != null && from.isAfter(_now)) 'from ${_day(from)}',
      if (until != null) 'until ${_lastDay(until)}',
    ].join(' ');
    return switch (s['status']) {
      'paid' => [
        euros((s['price'] as num?)?.toInt() ?? 0),
        if (until != null && !until.isAfter(_now)) 'ended' else if (when.isNotEmpty) when,
      ].join(' · '),
      'seasonal' =>
        '${s['seasonName'] ?? 'Seasonal'} · ${until != null && !until.isAfter(_now) ? 'over' : 'claim $when'}',
      final String status => _statusNames[status] ?? status,
      _ => '',
    };
  }

  @override
  Widget build(BuildContext context) {
    final d = data;
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Cards'),
          actions: [
            if (d?['storeDrafts'] != null)
              IconButton(tooltip: 'Refresh store drafts', onPressed: _load, icon: const Icon(Icons.refresh)),
          ],
          bottom: const TabBar(
            tabs: [
              Tab(text: 'Cards'),
              Tab(text: 'Bundles'),
              Tab(text: 'In the shop now'),
            ],
          ),
        ),
        body: error != null && d == null
            ? Center(
                child: Text('$error', style: const TextStyle(color: mutedText)),
              )
            : d == null
            ? const Center(child: CircularProgressIndicator())
            : TabBarView(
                children: [
                  LayoutBuilder(builder: (context, box) => _cardsTab(box.maxWidth)),
                  _bundlesTab(),
                  _shopTab(),
                ],
              ),
      ),
    );
  }

  // ---------- Cards ----------

  Widget _cardsTab(double width) {
    final styles = _styles;
    final batches = {
      for (final s in styles)
        if (s['batch'] case final String b) b,
    };
    final filters = <(String, String, bool Function(Map<String, dynamic>))>[
      ('all', 'All', (_) => true),
      for (final status in _statusNames.keys) (status, _statusNames[status]!, (s) => s['status'] == status),
      ('sale', 'In the shop now', (s) => s['forSale'] == true || s['claimable'] == true),
      for (final b in batches) ('batch:$b', 'New: $b', (s) => s['batch'] == b),
      if (styles.any((s) => !_inApp(s['id'] as String)))
        ('missing', 'Not in this app', (s) => !_inApp(s['id'] as String)),
    ];
    final pick = filters.where((f) => f.$1 == filter).firstOrNull ?? filters.first;
    final words = search.trim().toLowerCase();
    bool found(Map<String, dynamic> s) =>
        words.isEmpty ||
        _name(s['id'] as String).toLowerCase().contains(words) ||
        (s['id'] as String).contains(words) ||
        (s['batch'] as String? ?? '').toLowerCase().contains(words);
    final shown = styles.where((s) => pick.$3(s) && found(s)).toList();
    // In sections: the cards that are out, then each new batch, so a batch is easy to find.
    final groups = <(String, List<Map<String, dynamic>>)>[
      (
        'Main collection',
        [
          for (final s in shown)
            if (s['batch'] == null) s,
        ],
      ),
      for (final b in batches)
        (
          'New batch: $b',
          [
            for (final s in shown)
              if (s['batch'] == b) s,
          ],
        ),
    ].where((g) => g.$2.isNotEmpty).toList();
    // Keep the preview order identical to the grid, even when batches arrive interleaved.
    final previews = [
      for (final (_, cards) in groups)
        for (final card in cards) ?_byId[card['id']],
    ];
    final hidden = [
      for (final card in styles)
        if (card['status'] == 'hidden') ?_byId[card['id']],
    ];
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (hidden.isNotEmpty) ...[
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.icon(
                onPressed: () => _preview(hidden),
                icon: const Icon(Icons.visibility_outlined, size: 18),
                label: Text('Preview all hidden cards (${hidden.length})'),
              ),
            ),
            const SizedBox(height: 8),
          ],
          Text(
            _canManage
                ? 'Tap a card to edit it. Saves apply immediately. Previews are private.'
                : 'Tap a card for details or preview it privately.',
            style: const TextStyle(color: mutedText, fontSize: 13),
          ),
          if (!_canManage)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text(
                'Only the owner can change the cards. You see them as they are, hidden ones too.',
                style: TextStyle(color: Color(0xFFFFB14A), fontSize: 13),
              ),
            ),
          const SizedBox(height: 12),
          TextField(
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search_rounded),
              hintText: 'Search by card name, ID or batch',
              isDense: true,
            ),
            onChanged: (value) => setState(() => search = value),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final f in filters)
                ChoiceChip(
                  label: Text('${f.$2} (${styles.where(f.$3).length})'),
                  selected: f == pick,
                  onSelected: (_) => setState(() => filter = f.$1),
                ),
            ],
          ),
          const SizedBox(height: 16),
          if (shown.isEmpty)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Center(
                child: Text('No cards here.', style: TextStyle(color: mutedText)),
              ),
            ),
          for (final (title, cards) in groups) ...[
            Padding(
              padding: const EdgeInsets.only(top: 8, bottom: 10),
              child: Text(
                '${title.toUpperCase()} (${cards.length})',
                style: const TextStyle(color: mutedText, fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: .6),
              ),
            ),
            // A row at a time, so that only the ones on screen are made.
            ...cardRows(
              [for (final s in cards) _tile(s, previews)],
              width: width - 32,
              tile: 104,
              spacing: 10,
              runSpacing: 14,
            ),
            const SizedBox(height: 4),
          ],
        ],
      ),
    );
  }

  Future<void> _preview(List<CardStyle> cards, {int start = 0}) async {
    var index = start;
    var replay = 0;
    void move(int delta) => index = (index + delta) % cards.length;

    await showAppDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, set) => AlertDialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          title: Row(
            children: [
              const Expanded(child: Text('Profile preview')),
              IconButton(tooltip: 'Close', onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close)),
            ],
          ),
          content: SizedBox(
            width: 320,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  GestureDetector(
                    onHorizontalDragEnd: (details) {
                      final velocity = details.primaryVelocity ?? 0;
                      if (velocity.abs() > 100) set(() => move(velocity < 0 ? 1 : -1));
                    },
                    child: CardOnMyProfile(cards[index], key: ValueKey(replay)),
                  ),
                  const SizedBox(height: 12),
                  Text('${index + 1} of ${cards.length}', style: const TextStyle(color: mutedText)),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      IconButton(
                        tooltip: 'Previous card',
                        onPressed: cards.length == 1 ? null : () => set(() => move(-1)),
                        icon: const Icon(Icons.chevron_left_rounded),
                      ),
                      IconButton(
                        tooltip: 'Replay animation',
                        onPressed: () => set(() => replay++),
                        icon: const Icon(Icons.replay_rounded),
                      ),
                      IconButton(
                        tooltip: 'Next card',
                        onPressed: cards.length == 1 ? null : () => set(() => move(1)),
                        icon: const Icon(Icons.chevron_right_rounded),
                      ),
                    ],
                  ),
                  const Text('Only you can see this preview.', style: TextStyle(color: mutedText, fontSize: 13)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _tile(Map<String, dynamic> s, List<CardStyle> previews) {
    final id = s['id'] as String;
    final status = s['status'] as String? ?? 'free';
    return SizedBox(
      width: 104,
      child: Column(
        children: [
          CardStyleSample(
            still: true,
            style: _look(id),
            label: _name(id),
            banner: _banner,
            selected: false,
            onTap: () => _editStyle(s),
          ),
          const SizedBox(height: 2),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: (_statusColors[status] ?? mutedText).withValues(alpha: .16),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              _summary(s),
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: _statusColors[status] ?? mutedText, fontSize: 11, fontWeight: FontWeight.w600),
            ),
          ),
          if (_byId[id] case final style?)
            TextButton(
              onPressed: () => _preview(previews, start: previews.indexOf(style)),
              child: const Text('Preview'),
            )
          else
            const Text('Not in this app', style: TextStyle(color: mutedText, fontSize: 11)),
        ],
      ),
    );
  }

  /// A date button: picks a day ([end]: the window ends when that day does), or clears it.
  Widget _dateRow(
    String label,
    DateTime? value,
    ValueChanged<DateTime?> onChanged, {
    bool end = false,
    bool clearable = true,
  }) {
    return Row(
      children: [
        SizedBox(
          width: 64,
          child: Text(label, style: const TextStyle(color: mutedText)),
        ),
        Expanded(
          child: OutlinedButton.icon(
            icon: const Icon(Icons.event_outlined, size: 18),
            label: Text(value == null ? 'No date' : (end ? _lastDay(value) : _day(value))),
            onPressed: () async {
              final now = DateTime.now();
              final shown = value == null ? now : (end ? value.subtract(const Duration(minutes: 1)) : value);
              final picked = await showDatePicker(
                context: context,
                initialDate: shown,
                firstDate: DateTime(now.year - 2),
                lastDate: DateTime(now.year + 5),
              );
              if (picked == null) return;
              // Up to midnight after it (by the calendar: a day the clocks change isn't 24 hours).
              onChanged(DateTime(picked.year, picked.month, picked.day + (end ? 1 : 0)));
            },
          ),
        ),
        if (clearable && value != null)
          IconButton(tooltip: 'No date', onPressed: () => onChanged(null), icon: const Icon(Icons.close)),
      ],
    );
  }

  /// The product ID shared by both phone stores and its availability on this device.
  Widget _storeProduct(String product, {required bool bundle}) {
    final found = storeFound;
    final drafts = (data?['storeDrafts'] as Map?)?[product] as List?;
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: Colors.white.withValues(alpha: .05), borderRadius: BorderRadius.circular(10)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.shopping_bag_outlined, size: 18),
              const SizedBox(width: 6),
              Expanded(
                child: SelectableText(product, style: const TextStyle(fontFamily: 'monospace')),
              ),
              IconButton(
                tooltip: 'Copy',
                visualDensity: VisualDensity.compact,
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: product));
                  if (mounted) showMessage(context, 'Copied.');
                },
                icon: const Icon(Icons.copy, size: 18),
              ),
            ],
          ),
          if (drafts != null)
            for (final line in drafts)
              Text('$line', style: const TextStyle(fontSize: 13)),
          if (drafts != null)
            const Text('Refresh for updates. Check prices and availability in each store before publishing.',
                style: TextStyle(color: mutedText, fontSize: 12)),
          if (drafts == null || found != null)
            Text(
              found == null
                  ? 'Use this ID for a non-consumable in App Store Connect and a one-time product in Google Play Console.'
                  : found.contains(product)
                  ? 'Available on ${MobileStore.name}.'
                  : 'This ${bundle ? 'bundle' : 'card'} is unavailable on ${MobileStore.name}.',
              style: TextStyle(
                color: found != null && !found.contains(product) ? const Color(0xFFFFB14A) : mutedText,
                fontSize: 12,
              ),
            ),
        ],
      ),
    );
  }

  static int? _cents(String text) {
    final t = text.trim().replaceAll('€', '').replaceAll(',', '.');
    final v = double.tryParse(t);
    if (v == null) return null;
    return (v * 100).round();
  }

  /// Puts the card on your own profile, to try it (hidden ones too, for the owners and admins).
  Future<void> _useOnProfile(String id) async {
    try {
      await _api.setCardStyle(id);
      if (mounted) showMessage(context, '${_name(id)} is on your profile now. Open your profile to see it.');
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _editStyle(Map<String, dynamic> s) async {
    final id = s['id'] as String;
    var status = s['status'] as String? ?? 'free';
    final cents = (s['price'] as num?)?.toInt() ?? ((data?['prices'] as Map?)?['style'] as num? ?? 99).toInt();
    final price = TextEditingController(text: (cents / 100).toStringAsFixed(2));
    final season = TextEditingController(text: s['seasonName'] as String? ?? '');
    var from = _at(s['from']);
    var until = _at(s['until']);
    final before = {
      for (final b in _bundles)
        if (!(b['removed'] == true) && (b['styles'] as List).contains(id)) b['id'] as String,
    };
    final inBundles = {...before};
    final apple = 'style_${id.replaceAll('-', '_')}';
    final saved = await showAppDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, set) => AlertDialog(
          title: Text(_name(id)),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: AbsorbPointer(
                absorbing: !_canManage,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: CardStyleSample(
                        style: _look(id),
                        label: _name(id),
                        banner: _banner,
                        selected: false,
                        onTap: () {},
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      [
                        id,
                        if (s['batch'] != null) 'new batch: ${s['batch']}',
                        if (!_inApp(id)) 'not in this app',
                        '${s['owners'] ?? 0} ${s['owners'] == 1 ? 'person has' : 'people have'} it from the shop',
                      ].join(' · '),
                      style: const TextStyle(color: mutedText, fontSize: 12),
                    ),
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        // Only the statuses this server knows ('beta' is newer than some).
                        for (final st in _statusNames.keys.where((st) => _knownStatuses.contains(st) || status == st))
                          ChoiceChip(
                            label: Text(_statusNames[st]!),
                            selected: status == st,
                            onSelected: (_) => set(() => status = st),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(_statusDetails[status] ?? '', style: const TextStyle(color: mutedText, fontSize: 12)),
                    if (status == 'paid') ...[
                      const SizedBox(height: 12),
                      TextField(
                        controller: price,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(labelText: 'Price in euro', prefixText: '€ '),
                      ),
                    ],
                    if (status == 'seasonal') ...[
                      const SizedBox(height: 12),
                      TextField(
                        controller: season,
                        maxLength: 40,
                        decoration: const InputDecoration(labelText: 'Season (shown in the shop)', hintText: 'Winter'),
                      ),
                    ],
                    if (status == 'paid' || status == 'seasonal') ...[
                      const SizedBox(height: 12),
                      Text(
                        status == 'paid' ? 'In the shop' : 'Free to claim',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 6),
                      _dateRow('From', from, (v) => set(() => from = v)),
                      const SizedBox(height: 6),
                      _dateRow('Until', until, (v) => set(() => until = v), end: true, clearable: status == 'paid'),
                      Text(
                        status == 'paid'
                            ? 'No dates: always in the shop. Outside the dates it can\'t be bought; whoever has it keeps it.'
                            : 'It needs a last day. Once claimed it\'s kept for good.',
                        style: const TextStyle(color: mutedText, fontSize: 12),
                      ),
                    ],
                    if (status == 'paid') _storeProduct(apple, bundle: false),
                    if (status != 'free' && _bundles.any((b) => b['removed'] != true)) ...[
                      const SizedBox(height: 12),
                      const Text('Bundles', style: TextStyle(fontWeight: FontWeight.w600)),
                      for (final b in _bundles.where((b) => b['removed'] != true))
                        CheckboxListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          value: inBundles.contains(b['id']),
                          title: Text(b['name'] as String? ?? ''),
                          subtitle: Text(
                            '${(b['styles'] as List).length} cards · ${euros((b['price'] as num).toInt())}',
                          ),
                          onChanged: (on) =>
                              set(() => on == true ? inBundles.add(b['id'] as String) : inBundles.remove(b['id'])),
                        ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          actions: [
            // The owners and admins can wear any card, hidden ones too: to see it on a real profile.
            if (_inApp(id))
              TextButton.icon(
                onPressed: () => _useOnProfile(id),
                icon: const Icon(Icons.person_rounded, size: 18),
                label: const Text('Use on my profile'),
              ),
            TextButton(onPressed: () => Navigator.pop(context, false), child: Text(_canManage ? 'Cancel' : 'Close')),
            if (_canManage) FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Save')),
          ],
        ),
      ),
    );
    if (saved != true || !mounted) return;
    final newCents = _cents(price.text);
    if (status == 'paid' && (newCents == null || newCents < 1)) {
      showError(context, 'Type a price, like 0.99.');
      return;
    }
    if (status == 'seasonal' && until == null) {
      showError(context, 'A seasonal card needs a last day to claim it.');
      return;
    }
    final ok = await _change(
      () => _api.setCard(id, {
        'status': status,
        if (status == 'paid') 'price': newCents,
        'from': from?.millisecondsSinceEpoch,
        'until': until?.millisecondsSinceEpoch,
        if (status == 'seasonal') 'seasonName': season.text.trim(),
      }),
    );
    if (!ok) return;
    for (final b in _bundles) {
      final bid = b['id'] as String;
      if (before.contains(bid) == inBundles.contains(bid)) continue;
      final list = [for (final x in b['styles'] as List) x as String];
      final next = inBundles.contains(bid)
          ? [...list, id]
          : [
              for (final x in list)
                if (x != id) x,
            ];
      if (!await _change(() => _api.setCardBundle(bid, {'styles': next}))) return;
    }
    if (mounted) showMessage(context, 'Saved.');
  }

  // ---------- Bundles ----------

  Widget _bundlesTab() {
    final bundles = _bundles..sort((a, b) => (a['removed'] == true ? 1 : 0).compareTo(b['removed'] == true ? 1 : 0));
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Each bundle shows exactly what\'s in it. Changing what\'s in one doesn\'t take anything from people who '
            'bought it before. A removed bundle only leaves the shop.',
            style: TextStyle(color: mutedText, fontSize: 13),
          ),
          if (_canManage) ...[
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.icon(
                onPressed: () => _editBundle(null),
                icon: const Icon(Icons.add),
                label: const Text('New bundle'),
              ),
            ),
          ],
          const SizedBox(height: 12),
          for (final b in bundles) _bundleCard(b),
        ],
      ),
    );
  }

  String _bundleState(Map<String, dynamic> b) {
    if (b['removed'] == true) return 'Removed';
    final from = _at(b['from']);
    final until = _at(b['until']);
    if (until != null && !until.isAfter(_now)) return 'Ended ${_lastDay(until)}';
    if (from != null && from.isAfter(_now)) {
      return 'From ${_day(from)}${until == null ? '' : ' until ${_lastDay(until)}'}';
    }
    return until == null ? 'In the shop' : 'In the shop until ${_lastDay(until)}';
  }

  Widget _bundleCard(Map<String, dynamic> b) {
    final removed = b['removed'] == true;
    final id = b['id'] as String;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    b['name'] as String? ?? id,
                    style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15, color: removed ? mutedText : null),
                  ),
                ),
                Text(euros((b['price'] as num).toInt()), style: const TextStyle(fontWeight: FontWeight.w600)),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '${_bundleState(b)} · ${b['owners'] ?? 0} bought · Store ID: ${b['apple']}',
              style: const TextStyle(color: mutedText, fontSize: 12),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final s in b['styles'] as List)
                  IgnorePointer(
                    child: CardStyleSample(
                      still: true,
                      style: _look(s as String),
                      label: _name(s),
                      banner: _banner,
                      selected: false,
                      onTap: () {},
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                OutlinedButton(onPressed: () => _editBundle(b), child: Text(_canManage ? 'Edit' : 'Details')),
                if (!_canManage)
                  ...[]
                else if (removed)
                  OutlinedButton(
                    onPressed: () => _change(() => _api.setCardBundle(id, {'removed': false})),
                    child: const Text('Put back'),
                  )
                else
                  TextButton(
                    onPressed: () async {
                      if (await confirm(
                        context,
                        title: 'Remove ${b['name']}?',
                        message: 'It leaves the shop. Whoever bought it keeps its cards.',
                        action: 'Remove',
                      )) {
                        await _change(() => _api.removeCardBundle(id));
                      }
                    },
                    child: const Text('Remove'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _editBundle(Map<String, dynamic>? b) async {
    final name = TextEditingController(text: b?['name'] as String? ?? '');
    final cents = (b?['price'] as num?)?.toInt() ?? ((data?['prices'] as Map?)?['bundle'] as num? ?? 299).toInt();
    final price = TextEditingController(text: (cents / 100).toStringAsFixed(2));
    var from = _at(b?['from']);
    var until = _at(b?['until']);
    final picked = <String>[for (final s in (b?['styles'] as List?) ?? const []) s as String];
    final choices = [
      for (final s in _styles)
        if (s['status'] != 'free') s,
    ]..sort((x, y) => (x['status'] == 'paid' ? 0 : 1).compareTo(y['status'] == 'paid' ? 0 : 1));
    final saved = await showAppDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, set) => AlertDialog(
          title: Text(b == null ? 'New bundle' : 'Edit ${b['name']}'),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: AbsorbPointer(
                absorbing: !_canManage,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: name,
                      maxLength: 40,
                      decoration: const InputDecoration(labelText: 'Name', hintText: 'Glow pack'),
                    ),
                    TextField(
                      controller: price,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(labelText: 'Price in euro', prefixText: '€ '),
                    ),
                    const SizedBox(height: 12),
                    const Text('In the shop', style: TextStyle(fontWeight: FontWeight.w600)),
                    const SizedBox(height: 6),
                    _dateRow('From', from, (v) => set(() => from = v)),
                    const SizedBox(height: 6),
                    _dateRow('Until', until, (v) => set(() => until = v), end: true),
                    if (b != null)
                      _storeProduct(b['apple'] as String, bundle: true)
                    else
                      const Padding(
                        padding: EdgeInsets.only(top: 8),
                        child: Text(
                          'Its store product ID is shown once it\'s made (bundle_ and its name).',
                          style: TextStyle(color: mutedText, fontSize: 12),
                        ),
                      ),
                    const SizedBox(height: 12),
                    Text('Cards in it (${picked.length})', style: const TextStyle(fontWeight: FontWeight.w600)),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 10,
                      children: [
                        for (final s in choices)
                          CardStyleSample(
                            still: true,
                            style: _look(s['id'] as String),
                            label:
                                '${_name(s['id'] as String)}${s['status'] == 'paid' ? '' : ' (${_statusNames[s['status']]})'}',
                            banner: _banner,
                            selected: picked.contains(s['id']),
                            onTap: () => set(
                              () => picked.contains(s['id']) ? picked.remove(s['id']) : picked.add(s['id'] as String),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: Text(_canManage ? 'Cancel' : 'Close')),
            if (_canManage)
              FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(b == null ? 'Make it' : 'Save')),
          ],
        ),
      ),
    );
    if (saved != true || !mounted) return;
    final c = _cents(price.text);
    if (c == null || c < 1) {
      showError(context, 'Type a price, like 2.99.');
      return;
    }
    final body = <String, dynamic>{
      'name': name.text.trim(),
      'styles': picked,
      'price': c,
      'from': from?.millisecondsSinceEpoch,
      'until': until?.millisecondsSinceEpoch,
    };
    await _change(
      () => b == null ? _api.addCardBundle(body) : _api.setCardBundle(b['id'] as String, body),
      done: 'Saved.',
    );
  }

  // ---------- In the shop now ----------

  Widget _shopTab() {
    final now = _now;
    int byEnd(Map<String, dynamic> a, Map<String, dynamic> b) =>
        ((a['until'] as num?) ?? double.infinity).compareTo((b['until'] as num?) ?? double.infinity);
    final selling = _styles.where((s) => s['forSale'] == true).toList()..sort(byEnd);
    final claiming = _styles.where((s) => s['claimable'] == true).toList()..sort(byEnd);
    final bundles = _bundles.where((b) => b['forSale'] == true).toList()..sort(byEnd);
    bool later(Map<String, dynamic> x) => _at(x['from'])?.isAfter(now) ?? false;
    final coming = [
      for (final s in _styles)
        if ((s['status'] == 'paid' || s['status'] == 'seasonal') && later(s)) s,
    ];
    final comingBundles = [
      for (final b in _bundles)
        if (b['removed'] != true && later(b)) b,
    ];
    final hidden = _styles.where((s) => s['status'] == 'hidden').toList();
    final missingProducts = [
      for (final s in selling) s['apple'] as String,
      for (final b in bundles) b['apple'] as String,
    ].where((p) => storeFound != null && !storeFound!.contains(p)).toList();

    String ends(Object? until) {
      final at = _at(until);
      if (at == null) return 'no end set';
      final days = at.difference(now).inHours / 24;
      return 'until ${_lastDay(at)}${days < 8 ? ' (${days < 1 ? 'less than a day' : '${days.floor()} day${days.floor() == 1 ? '' : 's'}'} left)' : ''}';
    }

    Widget row(Map<String, dynamic> s, String line) => ListTile(
      leading: SizedBox(
        width: 64,
        child: IgnorePointer(
          child: FittedBox(
            child: CardStyleSample(
              still: true,
              style: _look(s['id'] as String),
              label: '',
              banner: _banner,
              selected: false,
              onTap: () {},
            ),
          ),
        ),
      ),
      title: Text(_name(s['id'] as String)),
      subtitle: Text(line),
      onTap: () => _editStyle(s),
    );

    Widget heading(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 4),
      child: Text(
        text.toUpperCase(),
        style: const TextStyle(color: mutedText, fontSize: 12, fontWeight: FontWeight.w600, letterSpacing: .4),
      ),
    );

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          heading('Cards for sale (${selling.length})'),
          if (selling.isEmpty)
            const ListTile(
              title: Text('None', style: TextStyle(color: mutedText)),
            ),
          for (final s in selling) row(s, '${euros((s['price'] as num).toInt())} · ${ends(s['until'])}'),
          heading('Bundles for sale (${bundles.length})'),
          if (bundles.isEmpty)
            const ListTile(
              title: Text('None', style: TextStyle(color: mutedText)),
            ),
          for (final b in bundles)
            ListTile(
              leading: const Icon(Icons.inventory_2_outlined),
              title: Text(b['name'] as String? ?? ''),
              subtitle: Text(
                '${(b['styles'] as List).length} cards · ${euros((b['price'] as num).toInt())} · ${ends(b['until'])}',
              ),
              onTap: () => _editBundle(b),
            ),
          heading('Free to claim (${claiming.length})'),
          if (claiming.isEmpty)
            const ListTile(
              title: Text('None', style: TextStyle(color: mutedText)),
            ),
          for (final s in claiming) row(s, '${s['seasonName'] ?? 'Seasonal'} · ${ends(s['until'])}'),
          if (coming.isNotEmpty || comingBundles.isNotEmpty) ...[
            heading('Coming later'),
            for (final s in coming) row(s, _summary(s)),
            for (final b in comingBundles)
              ListTile(
                leading: const Icon(Icons.inventory_2_outlined),
                title: Text(b['name'] as String? ?? ''),
                subtitle: Text(_bundleState(b)),
                onTap: () => _editBundle(b),
              ),
          ],
          heading('Hidden: only the owner and admins (${hidden.length})'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              hidden.isEmpty ? 'None' : hidden.map((s) => _name(s['id'] as String)).join(', '),
              style: const TextStyle(color: mutedText),
            ),
          ),
          if (missingProducts.isNotEmpty) ...[
            heading('Missing from ${MobileStore.name}'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                'Check these product IDs in ${MobileStore.name}: ${missingProducts.join(', ')}',
                style: const TextStyle(color: Color(0xFFFFB14A)),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
