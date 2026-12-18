// Settings → Admin → Releases (see server/releases.mjs): a live release first reaches only the owners, Destinova's
// admins and people added for a platform. Each platform shows its newest live build and update notes, held or out
// for everyone; an owner releases a held one to everyone (asked first). Admins see the state. The website and the
// server themselves go live for everyone on release (use feature switches for new features there); the iPhone app is
// released in App Store Connect (only its update post is held here); store copies update through their stores.
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api.dart';
import '../main.dart';
import 'dialogs.dart';
import 'theme.dart';

class ReleasesScreen extends StatefulWidget {
  const ReleasesScreen({super.key});

  @override
  State<ReleasesScreen> createState() => _ReleasesScreenState();
}

const _whatIsHeld = {
  'web': 'The website is already live for everyone: only its update post is held.',
  'windows': 'The app update and its update post are held.',
  'android': 'The app update (the site’s download) and its update post are held. Google Play updates its own copy.',
  'ios': 'Release the app itself in App Store Connect: only its update post is held here.',
};

class _ReleasesScreenState extends State<ReleasesScreen> {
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
      final json = await _api.releases();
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

  Future<void> _change(Future<Map<String, dynamic>> Function() action) async {
    try {
      final json = await action();
      if (mounted) setState(() => data = json);
    } catch (e) {
      if (mounted) showError(context, e);
      await _load();
    }
  }

  Future<void> _release(Map<String, dynamic> p) async {
    final name = p['name'] as String;
    final build = p['build'] as Map<String, dynamic>?;
    final notes = p['notes'] as Map<String, dynamic>?;
    final what = [
      if (build != null) 'the ${build['name'] ?? 'new'} update is offered to everyone',
      if (notes?['held'] == true) 'its update post appears for everyone, with a notification',
    ].join(', and ');
    if (!await confirm(
      context,
      title: 'Release $name to everyone?',
      message: '${what.isEmpty ? 'It goes out' : '${what[0].toUpperCase()}${what.substring(1)}'}. This can’t be undone.',
      action: 'Release',
    )) {
      return;
    }
    await _change(
      () => _api.greenlightRelease(
        p['platform'] as String,
        build: build?['build'] as int?,
        notesId: notes?['id'] as String?,
      ),
    );
  }

  Future<void> _addPerson(Map<String, dynamic> p) async {
    final name = await askText(context, title: 'Add someone', label: 'Their name (like name#1234)', action: 'Add');
    if (name == null || !mounted) return;
    await _change(() => _api.addReleasePerson(p['platform'] as String, name));
  }

  @override
  Widget build(BuildContext context) {
    final d = data;
    final canManage = d?['canManage'] == true;
    final platforms = [for (final p in (d?['platforms'] as List?) ?? const []) p as Map<String, dynamic>];
    return Scaffold(
      appBar: AppBar(title: const Text('Releases')),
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
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                    child: Text(
                      'A live release first goes only to the owners, the admins and the people added below. '
                      '${canManage ? 'Release it to everyone when it’s tested.' : 'An owner releases it to everyone.'}',
                      style: const TextStyle(color: mutedText),
                    ),
                  ),
                  for (final p in platforms) ..._platform(p, canManage),
                ],
              ),
            ),
    );
  }

  List<Widget> _platform(Map<String, dynamic> p, bool canManage) {
    final held = p['held'] == true;
    final build = p['build'] as Map<String, dynamic>?;
    final released = p['released'] as Map<String, dynamic>?;
    final notes = p['notes'] as Map<String, dynamic>?;
    final people = [for (final x in (p['people'] as List?) ?? const []) x as Map<String, dynamic>];
    final url = build?['url'] as String?;
    return [
      const Divider(height: 24),
      ListTile(
        leading: Icon(held ? Icons.lock_clock_outlined : Icons.public_rounded),
        title: Text(p['name'] as String, style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text(
          [
            held ? 'Held: only for testers' : 'Out for everyone',
            if (build != null) 'new ${build['name']} (build ${build['build']})',
            if (released != null) 'everyone has ${released['name']} (build ${released['build']})',
            if (notes != null) 'notes ${notes['version'] ?? notes['id']}${notes['held'] == true ? ' held' : ''}',
          ].join(' · '),
          style: const TextStyle(color: mutedText),
        ),
        trailing: held && canManage
            ? FilledButton(onPressed: () => _release(p), child: const Text('Release to everyone'))
            : null,
      ),
      if (held)
        Padding(
          padding: const EdgeInsets.fromLTRB(72, 0, 16, 4),
          child: Text(_whatIsHeld[p['platform']] ?? '', style: const TextStyle(color: mutedText, fontSize: 12)),
        ),
      if (url != null)
        ListTile(
          contentPadding: const EdgeInsets.only(left: 56, right: 16),
          leading: const Icon(Icons.download_rounded),
          title: const Text('Download the held build'),
          subtitle: const Text(
            'For apps from before releases were held, which aren’t offered it.',
            style: TextStyle(color: mutedText),
          ),
          onTap: () => launchUrl(Uri.parse(url)),
        ),
      for (final person in people)
        ListTile(
          contentPadding: const EdgeInsets.only(left: 56, right: 16),
          title: Text(person['username'] as String),
          trailing: canManage
              ? IconButton(
                  tooltip: 'Remove',
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => _change(
                    () => _api.removeReleasePerson(p['platform'] as String, person['id'] as String),
                  ),
                )
              : null,
        ),
      if (canManage)
        ListTile(
          contentPadding: const EdgeInsets.only(left: 56, right: 16),
          leading: const Icon(Icons.person_add_alt_1_outlined),
          title: Text('Add people for ${p['name']}'),
          onTap: () => _addPerson(p),
        ),
    ];
  }
}
