// For Destinova's admins: who the admins are. The owners (set on the server) add people as admins and remove them;
// an admin sees the statistics, moderation and crash reports like an owner, but can't make or remove admins.
// Below them, the app's testers (everyone from before it went public, and whoever an admin adds): any admin adds or
// removes them. Then the supporters, whom any admin gives the Supporter badge. Admins, testers and supporters can
// show a badge on their profile card (Settings → Profile → Badges).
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
    return Scaffold(
      appBar: AppBar(title: const Text('Admins')),
      floatingActionButton: canManage
          ? FloatingActionButton.extended(onPressed: _add, icon: const Icon(Icons.add), label: const Text('Add admin'))
          : null,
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
                ],
              ),
            ),
    );
  }
}
