// For Destinova's admins: who the admins are. The owners (set on the server) add people as admins and remove them;
// an admin sees the statistics, moderation and crash reports like an owner, but can't make or remove admins.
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
                ],
              ),
            ),
    );
  }
}
