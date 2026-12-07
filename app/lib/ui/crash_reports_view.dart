// For Destinova's admins: why the apps closed unexpectedly, as the apps sent it (see crash_reports.dart), newest
// first. Tap one to see all of it and copy it.
import 'package:material_ui/material_ui.dart';

import '../crash_reports.dart';
import '../main.dart';
import 'theme.dart';

class CrashReportsScreen extends StatefulWidget {
  const CrashReportsScreen({super.key});

  @override
  State<CrashReportsScreen> createState() => _CrashReportsScreenState();
}

class _CrashReportsScreenState extends State<CrashReportsScreen> {
  List<Map<String, dynamic>>? reports;
  Object? error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    try {
      final json = await AppScope.of(context).api.adminCrashReports();
      if (mounted) setState(() => reports = json);
    } catch (e) {
      if (mounted) setState(() => error = e);
    }
  }

  static String _text(Map<String, dynamic> r) {
    final b = StringBuffer()
      ..writeln('From: ${r['username'] ?? 'not signed in'}')
      ..writeln('App: ${r['appVersion']} (${r['platform']})')
      ..writeln('Phone: ${r['device']}, ${r['os']}')
      ..writeln('Closed: ${r['crashedAt'] ?? '?'} (${r['reason']})');
    if (r['description'] != null) b.writeln('Details: ${r['description']}');
    if (r['trace'] != null) b.writeln((r['trace'] as String).trim());
    return b.toString();
  }

  @override
  Widget build(BuildContext context) {
    final list = reports;
    return Scaffold(
      appBar: AppBar(title: const Text('Crash reports')),
      body: error != null
          ? Center(child: Text('$error', style: const TextStyle(color: mutedText)))
          : list == null
          ? const Center(child: CircularProgressIndicator())
          : list.isEmpty
          ? const Center(child: Text('No crash reports.', style: TextStyle(color: mutedText)))
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView.separated(
                itemCount: list.length,
                separatorBuilder: (_, _) => const Divider(height: 1),
                itemBuilder: (context, i) {
                  final r = list[i];
                  final when = (r['crashedAt'] ?? r['at']) as String;
                  return ListTile(
                    leading: const Icon(Icons.bug_report_outlined, color: danger),
                    title: Text('${r['reason']} · ${r['appVersion']} · ${r['device'] ?? '?'}'),
                    subtitle: Text(
                      '${when.substring(0, 16).replaceFirst('T', ' ')} UTC · ${r['username'] ?? 'not signed in'}'
                      '${r['description'] == null ? '' : '\n${r['description']}'}',
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: mutedText),
                    ),
                    onTap: () => showCrashReport(context, _text(r), justHappened: false),
                  );
                },
              ),
            ),
    );
  }
}
