// For Destinova's admins (ADMIN_EMAILS on the server): the reports people sent and the ones the picture check made,
// with what was reported, and what to do about each: remove the message, suspend or ban the account, or dismiss it.
import 'dart:typed_data';
import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';

import '../main.dart';
import 'settings_screen.dart';
import 'theme.dart';

class ModerationScreen extends StatefulWidget {
  const ModerationScreen({super.key});

  @override
  State<ModerationScreen> createState() => _ModerationScreenState();
}

class _ModerationScreenState extends State<ModerationScreen> {
  bool all = false;
  late Future<List<Map<String, dynamic>>> reports = _load();

  Future<List<Map<String, dynamic>>> _load() => AppScope.of(context).api.moderationQueue(all: all);
  void _reload() => setState(() => reports = _load());

  @override
  Widget build(BuildContext context) => SettingsPage(
    title: 'Moderation',
    children: [
      Row(
        children: [
          const Expanded(
            child: Text(
              'Check reports soon, especially about children or threats. Content that may be child sexual abuse '
              'must be reported to the police or Child Focus (childfocus.be) and removed straight away.',
              style: TextStyle(color: mutedText, fontSize: 13),
            ),
          ),
          const SizedBox(width: 12),
          FilterChip(
            label: const Text('Handled too'),
            selected: all,
            onSelected: (v) {
              all = v;
              _reload();
            },
          ),
          IconButton(onPressed: _reload, icon: const Icon(Icons.refresh), tooltip: 'Refresh'),
        ],
      ),
      const SizedBox(height: 12),
      FutureBuilder(
        future: reports,
        builder: (context, snapshot) {
          if (snapshot.hasError) return Text('${snapshot.error}', style: const TextStyle(color: danger));
          final list = snapshot.data;
          if (list == null) return const Center(child: CircularProgressIndicator());
          if (list.isEmpty) {
            return const SettingsSection('Nothing to do', [
              ListTile(leading: Icon(Icons.check_circle_outline), title: Text('No open reports.')),
            ]);
          }
          return Column(children: [for (final r in list) _ReportCard(r, onDone: _reload)]);
        },
      ),
    ],
  );
}

class _ReportCard extends StatelessWidget {
  const _ReportCard(this.report, {required this.onDone});
  final Map<String, dynamic> report;
  final VoidCallback onDone;

  String _when(int ms) {
    final t = DateTime.fromMillisecondsSinceEpoch(ms);
    String two(int n) => n.toString().padLeft(2, '0');
    return '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
  }

  Future<void> _decide(BuildContext context) async {
    final api = AppScope.of(context).api;
    final hasMessage = report['messageId'] != null && report['messageThere'] == true;
    var remove = hasMessage;
    var days = 0;
    final note = TextEditingController();
    final go = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: Text('Act on the report about ${report['target']['username']}'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (hasMessage)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: remove,
                    onChanged: (v) => setState(() => remove = v ?? false),
                    title: const Text('Remove the message for everyone'),
                  ),
                const Text('Account', style: TextStyle(color: mutedText)),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final (d, label) in const [(0, 'Leave it'), (1, '1 day'), (7, '7 days'), (30, '30 days'), (-1, 'Ban')])
                      ChoiceChip(label: Text(label), selected: days == d, onSelected: (_) => setState(() => days = d)),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: note,
                  maxLength: 500,
                  decoration: const InputDecoration(labelText: 'Reason (the person sees it if suspended)'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(!remove && days == 0 ? 'Dismiss report' : 'Do it'),
            ),
          ],
        ),
      ),
    );
    if (go != true) return;
    try {
      await api.resolveReport(report['id'] as String, removeMessage: remove, suspendDays: days, note: note.text.trim());
      onDone();
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final target = report['target'] as Map<String, dynamic>;
    final where = report['where'] as Map<String, dynamic>?;
    final auto = report['source'] == 'auto';
    final suspendedUntil = target['suspendedUntil'] as num?;
    final place = where == null
        ? ''
        : switch (where['kind']) {
            'server' => ' in ${where['name']}',
            'dm' => ' in a DM',
            _ => ' in a group chat',
          };
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(auto ? Icons.image_search_rounded : Icons.flag_outlined, size: 18, color: auto ? accent : danger),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${target['username']}$place',
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
                  ),
                ),
                Text(_when((report['at'] as num).toInt()), style: const TextStyle(color: mutedText, fontSize: 12)),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '${auto ? 'Picture check' : 'Reported by ${report['reporter'] ?? 'a deleted account'}'} · '
              '${target['reports']} report${target['reports'] == 1 ? '' : 's'} about them in all'
              '${suspendedUntil != null ? ' · suspended now' : ''}',
              style: const TextStyle(color: mutedText, fontSize: 12),
            ),
            const SizedBox(height: 10),
            Text(report['reason'] as String),
            if (report['content'] != null) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: surfaceColor, borderRadius: BorderRadius.circular(10)),
                child: Text(report['content'] as String),
              ),
            ],
            if (report['hasPicture'] == true) ...[const SizedBox(height: 10), _Evidence(report['id'] as String)],
            const SizedBox(height: 10),
            if (report['resolvedAt'] != null)
              Text(
                'Handled: ${report['action']}${report['note'] != null ? ' (${report['note']})' : ''}',
                style: const TextStyle(color: mutedText),
              )
            else
              Row(
                children: [
                  FilledButton.icon(
                    onPressed: () => _decide(context),
                    icon: const Icon(Icons.gavel_rounded, size: 18),
                    label: const Text('Decide'),
                  ),
                  if (suspendedUntil != null) ...[
                    const SizedBox(width: 8),
                    TextButton(
                      onPressed: () async {
                        await AppScope.of(context).api.unsuspend(target['id'] as String);
                        onDone();
                      },
                      child: const Text('Lift suspension'),
                    ),
                  ],
                ],
              ),
          ],
        ),
      ),
    );
  }
}

/// The reported picture, blurred until tapped: it may be something nobody should have to see by surprise.
class _Evidence extends StatefulWidget {
  const _Evidence(this.reportId);
  final String reportId;
  @override
  State<_Evidence> createState() => _EvidenceState();
}

class _EvidenceState extends State<_Evidence> {
  late final Future<Uint8List?> bytes = AppScope.of(context).api.reportedPicture(widget.reportId);
  bool shown = false;

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: bytes,
    builder: (context, snapshot) {
      final data = snapshot.data;
      if (data == null) return Text(snapshot.hasError ? 'Couldn’t load the picture.' : 'Loading picture…');
      return GestureDetector(
        onTap: () => setState(() => shown = !shown),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 260),
            child: Stack(
              alignment: Alignment.center,
              children: [
                ImageFiltered(
                  imageFilter: shown ? ImageFilter.blur() : ImageFilter.blur(sigmaX: 30, sigmaY: 30),
                  child: Image.memory(data, fit: BoxFit.contain),
                ),
                if (!shown)
                  const Chip(avatar: Icon(Icons.visibility_outlined, size: 18), label: Text('Tap to look')),
              ],
            ),
          ),
        ),
      );
    },
  );
}
