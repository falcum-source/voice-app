// For the owners only (Settings → Admin → Feature switches): new features that are in the apps but only on for some
// people (see features.dart and server/features.mjs). Each switch is Off, on for the owners, admins and the people
// chosen for it, or on for everyone; turning one on for everyone asks first. The app review accounts only ever get
// switches that are on for everyone.
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../main.dart';
import 'dialogs.dart';
import 'theme.dart';

class FeatureSwitchesScreen extends StatefulWidget {
  const FeatureSwitchesScreen({super.key});

  @override
  State<FeatureSwitchesScreen> createState() => _FeatureSwitchesScreenState();
}

const _stateNames = {'off': 'Off', 'testers': 'Owner, admins and chosen people', 'everyone': 'Everyone'};

const _stateDetails = {
  'off': 'Nobody has it.',
  'testers': 'Only the owners, Destinova’s admins and the people added below.',
  'everyone': 'Everyone who has an app with it. App reviewers too.',
};

class _FeatureSwitchesScreenState extends State<FeatureSwitchesScreen> {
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
      final json = await _api.featureSwitches();
      if (mounted) {
        setState(() {
          data = json;
          error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => error = e);
    }
  }

  /// Runs a change, shows the new list and takes in your own switches again.
  Future<void> _change(Future<Map<String, dynamic>> Function() action) async {
    try {
      final json = await action();
      if (mounted) setState(() => data = json);
      await _api.refreshFeatures().catchError((Object _) {});
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _stopNewTesters(bool stop) async {
    final sure = await confirm(
      context,
      title: stop ? 'Is 0.1.41 fully released?' : 'Reopen tester enrollment?',
      message: stop
          ? 'Confirm that 0.1.41 is available to everyone on all platforms. Accounts created after this will no '
              'longer get the Tester badge or five free banners automatically.'
          : 'Everyone who joined while enrollment was closed will also become a tester.',
      action: stop ? 'Confirm and stop' : 'Reopen',
    );
    if (sure && mounted) await _change(() => _api.stopNewTesters(stop));
  }

  Future<void> _pickState(Map<String, dynamic> feature) async {
    final key = feature['key'] as String;
    final name = feature['name'] as String;
    final now = feature['state'] as String?;
    final states = [for (final s in (data?['states'] as List?) ?? _stateNames.keys) s as String];
    final pick = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(name),
        children: [
          for (final s in states)
            ListTile(
              leading: Icon(s == now ? Icons.radio_button_checked : Icons.radio_button_unchecked),
              title: Text(_stateNames[s] ?? s),
              subtitle: Text(_stateDetails[s] ?? '', style: const TextStyle(color: mutedText)),
              onTap: () => Navigator.pop(context, s),
            ),
        ],
      ),
    );
    if (pick == null || pick == now || !mounted) return;
    if (pick == 'everyone' &&
        !await confirm(
          context,
          title: 'Turn on $name for everyone?',
          message: 'Everyone with an app that has it gets it straight away, the app reviewers too.',
          action: 'Turn on',
        )) {
      return;
    }
    await _change(() => _api.setFeatureState(key, pick));
  }

  Future<void> _addPerson(Map<String, dynamic> feature) async {
    final name = await askText(context, title: 'Add someone', label: 'Their name (like name#1234)', action: 'Add');
    if (name == null || !mounted) return;
    await _change(() => _api.addFeaturePerson(feature['key'] as String, name));
  }

  Future<void> _removePerson(Map<String, dynamic> feature, Map<String, dynamic> person) async {
    await _change(() => _api.removeFeaturePerson(feature['key'] as String, person['id'] as String));
  }

  @override
  Widget build(BuildContext context) {
    final d = data;
    final canManage = d?['canManage'] == true;
    final features = [for (final f in (d?['features'] as List?) ?? const []) f as Map<String, dynamic>];
    return Scaffold(
      appBar: AppBar(title: const Text('Feature switches')),
      body: error != null && d == null
          ? Center(
              child: Text('$error', style: const TextStyle(color: mutedText)),
            )
          : d == null
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.only(bottom: 32),
                children: [
                  const Padding(
                    padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
                    child: Text(
                      'New features can be in the apps but only on for you, the admins and people you add. Turn one '
                      'on for everyone when it’s ready: no new update needed.',
                      style: TextStyle(color: mutedText),
                    ),
                  ),
                  if (features.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(16),
                      child: Text('No feature switches right now.', style: TextStyle(color: mutedText)),
                    ),
                  for (final f in features) ...[
                    const Divider(height: 24),
                    if (f['key'] == 'stop-new-testers')
                      SwitchListTile(
                        title: Text(f['name'] as String),
                        subtitle: Text(f['description'] as String, style: const TextStyle(color: mutedText)),
                        value: f['state'] == 'everyone',
                        onChanged: canManage ? _stopNewTesters : null,
                      )
                    else ...[
                      ListTile(
                        title: Text(f['name'] as String, style: const TextStyle(fontWeight: FontWeight.w600)),
                        subtitle: (f['description'] as String?)?.isNotEmpty == true
                            ? Text(f['description'] as String, style: const TextStyle(color: mutedText))
                            : null,
                      ),
                      ListTile(
                        leading: Icon(switch (f['state']) {
                          'everyone' => Icons.public_rounded,
                          'off' => Icons.toggle_off_outlined,
                          _ => Icons.group_outlined,
                        }),
                        title: Text(_stateNames[f['state']] ?? '${f['state']}'),
                        trailing: canManage ? const Icon(Icons.expand_more_rounded) : null,
                        onTap: canManage ? () => _pickState(f) : null,
                      ),
                    ],
                    if (f['state'] == 'testers') ...[
                      for (final p in (f['people'] as List).cast<Map<String, dynamic>>())
                        ListTile(
                          contentPadding: const EdgeInsets.only(left: 56, right: 16),
                          title: Text(p['username'] as String),
                          trailing: canManage
                              ? IconButton(
                                  tooltip: 'Remove',
                                  icon: const Icon(Icons.close_rounded),
                                  onPressed: () => _removePerson(f, p),
                                )
                              : null,
                        ),
                      if (canManage)
                        ListTile(
                          contentPadding: const EdgeInsets.only(left: 56, right: 16),
                          leading: const Icon(Icons.person_add_alt_1_outlined),
                          title: const Text('Add people'),
                          onTap: () => _addPerson(f),
                        ),
                    ],
                  ],
                ],
              ),
            ),
    );
  }
}
