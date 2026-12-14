// For Destinova's admins: who the admins are. The owners (set on the server) add people as admins and remove them;
// an admin sees the statistics, moderation and crash reports like an owner, but can't make or remove admins.
// Below them, the app's testers (everyone from before it went public, and whoever an admin adds): any admin adds or
// removes them. Then the supporters, whom any admin gives the Supporter badge, and the developers, whom only an owner
// gives the Developer badge. Admins, testers and supporters can
// show a badge on their profile card (Settings → Profile → Badges). Last, memberships given without payment (while
// people can't pay everywhere): the same as a bought one, so no "Powered by Destinova" on their streams.
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../main.dart';
import 'dialogs.dart';
import 'theme.dart';

class AdminsScreen extends StatefulWidget {
  const AdminsScreen({super.key});

  @override
  State<AdminsScreen> createState() => _AdminsScreenState();
}

class _AdminsScreenState extends State<AdminsScreen> {
  Map<String, dynamic>? data;
  Map<String, dynamic>? members; // memberships given (null: not loaded, or a server without them)
  Object? error;

  Api get _api => AppScope.of(context).api;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    try {
      final json = await _api.siteAdmins();
      if (mounted) setState(() => data = json);
    } catch (e) {
      if (mounted) setState(() => error = e);
    }
    try {
      final json = await _api.givenMemberships();
      if (mounted) setState(() => members = json);
    } catch (_) {}
  }

  static String _date(DateTime at) {
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${at.day} ${months[at.month - 1]} ${at.year}';
  }

  static String _length(int days) => switch (days) {
    0 => 'No end',
    30 => '1 month',
    90 => '3 months',
    365 => '1 year',
    _ => '$days days',
  };

  Future<void> _giveMembership() async {
    final name = await askText(context, title: 'Give a membership', label: 'Their name (like name#1234)', action: 'Next');
    if (name == null || !mounted) return;
    final choices = [for (final d in (members?['days'] as List?) ?? const [30, 90, 365, 0]) (d as num).toInt()];
    final days = await showDialog<int>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text('Membership for $name'),
        children: [
          for (final d in choices)
            SimpleDialogOption(onPressed: () => Navigator.pop(context, d), child: Text(_length(d))),
        ],
      ),
    );
    if (days == null || !mounted) return;
    try {
      final json = await _api.giveMembership(name, days);
      if (mounted) setState(() => members = json);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _endMembership(Map<String, dynamic> person) async {
    final name = person['username'] as String;
    if (!await confirm(context, title: 'End $name’s membership?', message: 'The membership you gave ends now. One they paid for stays.', action: 'End')) {
      return;
    }
    try {
      final json = await _api.endMembership(person['id'] as String);
      if (mounted) setState(() => members = json);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _add() async {
    final name = await askText(context, title: 'Add an admin', label: 'Their name (like name#1234)', action: 'Add');
    if (name == null || !mounted) return;
    try {
      final json = await _api.addSiteAdmin(name);
      if (mounted) setState(() => data = json);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _addTester() async {
    final name = await askText(context, title: 'Add a tester', label: 'Their name (like name#1234)', action: 'Add');
    if (name == null || !mounted) return;
    try {
      final json = await _api.addTester(name);
      if (mounted) setState(() => data = json);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _removeTester(Map<String, dynamic> person) async {
    final name = person['username'] as String;
    if (!await confirm(context, title: 'Remove $name?', message: '$name won’t be a tester anymore.', action: 'Remove')) return;
    try {
      final json = await _api.removeTester(person['id'] as String);
      if (mounted) setState(() => data = json);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _addSupporter() async {
    final name = await askText(context, title: 'Give the Supporter badge', label: 'Their name (like name#1234)', action: 'Give');
    if (name == null || !mounted) return;
    try {
      final json = await _api.addSupporter(name);
      if (mounted) setState(() => data = json);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _removeSupporter(Map<String, dynamic> person) async {
    final name = person['username'] as String;
    if (!await confirm(context, title: 'Take the badge from $name?', message: '$name won’t be a supporter anymore.', action: 'Remove')) {
      return;
    }
    try {
      final json = await _api.removeSupporter(person['id'] as String);
      if (mounted) setState(() => data = json);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _addDeveloper() async {
    final name = await askText(context, title: 'Give the Developer badge', label: 'Their name (like name#1234)', action: 'Give');
    if (name == null || !mounted) return;
    try {
      final json = await _api.addDeveloper(name);
      if (mounted) setState(() => data = json);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _removeDeveloper(Map<String, dynamic> person) async {
    final name = person['username'] as String;
    if (!await confirm(context, title: 'Take the badge from $name?', message: '$name won’t be a developer anymore.', action: 'Remove')) {
      return;
    }
    try {
      final json = await _api.removeDeveloper(person['id'] as String);
      if (mounted) setState(() => data = json);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  /// The + button: pick a role to give (each only where you may give it), then who.
  Future<void> _addRole() async {
    final d = data;
    if (d == null) return;
    final owner = d['canManage'] == true;
    final roles = <(IconData, String, String, Future<void> Function())>[
      if (owner) (Icons.admin_panel_settings_outlined, 'Admin', 'Statistics, moderation and crash reports', _add),
      if (owner && d.containsKey('developers')) (Icons.code_rounded, 'Developer', 'The Developer badge', _addDeveloper),
      if (d.containsKey('testers')) (Icons.science_outlined, 'Tester', 'The Tester badge, and every style', _addTester),
      if (d.containsKey('supporters')) (Icons.favorite_outline_rounded, 'Supporter', 'The Supporter badge', _addSupporter),
      if (members != null)
        (Icons.card_membership_outlined, 'Membership', 'Without paying: no watermark, every style, 1440p', _giveMembership),
    ];
    final pick = await showModalBottomSheet<Future<void> Function()>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text('Add a role', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
            ),
            for (final (icon, title, detail, action) in roles)
              ListTile(
                leading: Icon(icon),
                title: Text(title),
                subtitle: Text(detail, style: const TextStyle(color: mutedText)),
                onTap: () => Navigator.pop(context, action),
              ),
          ],
        ),
      ),
    );
    if (pick != null && mounted) await pick();
  }

  Future<void> _remove(Map<String, dynamic> person) async {
    final name = person['username'] as String;
    if (!await confirm(context, title: 'Remove $name?', message: '$name won’t be an admin anymore.', action: 'Remove')) return;
    try {
      final json = await _api.removeSiteAdmin(person['id'] as String);
      if (mounted) setState(() => data = json);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = data;
    final canManage = d?['canManage'] == true;
    final admins = [for (final a in (d?['admins'] as List?) ?? const []) a as Map<String, dynamic>];
    final testers = [for (final t in (d?['testers'] as List?) ?? const []) t as Map<String, dynamic>];
    final supporters = [for (final s in (d?['supporters'] as List?) ?? const []) s as Map<String, dynamic>];
    final developers = [for (final v in (d?['developers'] as List?) ?? const []) v as Map<String, dynamic>];
    final given = [for (final m in (members?['members'] as List?) ?? const []) m as Map<String, dynamic>];
    return Scaffold(
      appBar: AppBar(title: const Text('Admins')),
      floatingActionButton: d == null
          ? null
          : FloatingActionButton.extended(onPressed: _addRole, icon: const Icon(Icons.add), label: const Text('Add role')),
      body: error != null
          ? Center(child: Text('$error', style: const TextStyle(color: mutedText)))
          : d == null
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.only(bottom: 88),
                children: [
                  const Padding(
                    padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
                    child: Text(
                      'Admins see the statistics, moderation and crash reports, and can make updates channels. '
                      'Only owners can add or remove admins.',
                      style: TextStyle(color: mutedText),
                    ),
                  ),
                  for (final name in (d['owners'] as List).cast<String>())
                    ListTile(
                      leading: const Icon(Icons.workspace_premium_outlined),
                      title: Text(name),
                      subtitle: const Text('Owner', style: TextStyle(color: mutedText)),
                    ),
                  for (final a in admins)
                    ListTile(
                      leading: const Icon(Icons.admin_panel_settings_outlined),
                      title: Text(a['username'] as String),
                      subtitle: const Text('Admin', style: TextStyle(color: mutedText)),
                      trailing: canManage
                          ? IconButton(
                              tooltip: 'Remove',
                              icon: const Icon(Icons.close_rounded),
                              onPressed: () => _remove(a),
                            )
                          : null,
                    ),
                  if (admins.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(16),
                      child: Text('No other admins yet.', style: TextStyle(color: mutedText)),
                    ),
                  const Divider(height: 32),
                  const Padding(
                    padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: Text(
                      'Testers: everyone who joined before Destinova went public, and anyone an admin adds. They (and '
                      'admins) can show a badge on their profile card in Settings → Profile. Any admin can add or '
                      'remove them.',
                      style: TextStyle(color: mutedText),
                    ),
                  ),
                  for (final t in testers)
                    ListTile(
                      leading: const Icon(Icons.science_outlined),
                      title: Text(t['username'] as String),
                      subtitle: const Text('Tester', style: TextStyle(color: mutedText)),
                      trailing: IconButton(
                        tooltip: 'Remove',
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () => _removeTester(t),
                      ),
                    ),
                  if (d.containsKey('testers'))
                    ListTile(
                      leading: const Icon(Icons.add),
                      title: const Text('Add tester'),
                      onTap: _addTester,
                    ),
                  // From servers with the Supporter badge.
                  if (d.containsKey('supporters')) ...[
                    const Divider(height: 32),
                    const Padding(
                      padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
                      child: Text(
                        'Supporters: people who support Destinova. Any admin can give or take the Supporter badge; '
                        'it shows on their profile card straight away, and they can hide it in Settings → Profile.',
                        style: TextStyle(color: mutedText),
                      ),
                    ),
                    for (final s in supporters)
                      ListTile(
                        leading: const Icon(Icons.favorite_outline_rounded),
                        title: Text(s['username'] as String),
                        subtitle: const Text('Supporter', style: TextStyle(color: mutedText)),
                        trailing: IconButton(
                          tooltip: 'Remove',
                          icon: const Icon(Icons.close_rounded),
                          onPressed: () => _removeSupporter(s),
                        ),
                      ),
                    ListTile(
                      leading: const Icon(Icons.add),
                      title: const Text('Give Supporter badge'),
                      onTap: _addSupporter,
                    ),
                  ],
                  // From servers with the Developer badge.
                  if (d.containsKey('developers')) ...[
                    const Divider(height: 32),
                    const Padding(
                      padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
                      child: Text(
                        'Developers: people who work on Destinova. Only owners can give or take the Developer badge; '
                        'it shows on their profile card straight away, and they can hide it in Settings → Profile.',
                        style: TextStyle(color: mutedText),
                      ),
                    ),
                    for (final v in developers)
                      ListTile(
                        leading: const Icon(Icons.code_rounded),
                        title: Text(v['username'] as String),
                        subtitle: const Text('Developer', style: TextStyle(color: mutedText)),
                        trailing: canManage
                            ? IconButton(
                                tooltip: 'Remove',
                                icon: const Icon(Icons.close_rounded),
                                onPressed: () => _removeDeveloper(v),
                              )
                            : null,
                      ),
                    if (canManage)
                      ListTile(
                        leading: const Icon(Icons.add),
                        title: const Text('Give Developer badge'),
                        onTap: _addDeveloper,
                      ),
                  ],
                  if (members != null) ...[
                    const Divider(height: 32),
                    const Padding(
                      padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
                      child: Text(
                        'Memberships: give someone the membership without paying, while payments aren’t open '
                        'everywhere. It works like a bought one: every paid style, 1440p streaming, and no “Powered by '
                        'Destinova” on their streams and replays. Any admin can give or end one.',
                        style: TextStyle(color: mutedText),
                      ),
                    ),
                    for (final m in given)
                      ListTile(
                        leading: const Icon(Icons.card_membership_outlined),
                        title: Text(m['username'] as String),
                        subtitle: Text(
                          switch (m['until']) {
                            final num until =>
                              'Until ${_date(DateTime.fromMillisecondsSinceEpoch(until.toInt()))}',
                            _ => 'No end',
                          },
                          style: const TextStyle(color: mutedText),
                        ),
                        trailing: IconButton(
                          tooltip: 'End',
                          icon: const Icon(Icons.close_rounded),
                          onPressed: () => _endMembership(m),
                        ),
                      ),
                    ListTile(
                      leading: const Icon(Icons.add),
                      title: const Text('Give membership'),
                      onTap: _giveMembership,
                    ),
                  ],
                ],
              ),
            ),
    );
  }
}
