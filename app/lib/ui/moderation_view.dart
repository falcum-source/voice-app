// For Destinova's admins (ADMIN_EMAILS on the server): the reports people sent and the ones the picture check made,
// with what was reported, and what to do about each: remove the message, suspend or ban the account, or dismiss it.
// Each reported person's log (every report about them, their servers and recent messages there) is a tap away.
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
  late Future<List<Map<String, dynamic>>> invites = AppScope.of(context).api.inviteRequests();
  final reviewing = <String>{};

  Future<void> _reviewInvite(String id, bool approve) async {
    if (!reviewing.add(id)) return;
    setState(() {});
    try {
      await AppScope.of(context).api.reviewInvite(id, approve: approve);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      reviewing.remove(id);
      if (mounted) {
        setState(() {
          invites = AppScope.of(context).api.inviteRequests();
        });
      }
    }
  }

  late Future<List<Map<String, dynamic>>> reports = _load();
  late Future<Map<String, dynamic>> reviewLogins = AppScope.of(context).api.reviewLogins();

  Future<List<Map<String, dynamic>>> _load() => AppScope.of(context).api.moderationQueue(all: true);
  void _reload() => setState(() {
    invites = AppScope.of(context).api.inviteRequests();
    reports = _load();
    reviewLogins = AppScope.of(context).api.reviewLogins();
  });

  @override
  Widget build(BuildContext context) => SettingsPage(
    title: 'Moderation',
    actions: [IconButton(onPressed: _reload, icon: const Icon(Icons.refresh), tooltip: 'Refresh')],
    children: [
      const Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.shield_outlined, color: mutedText, size: 20),
          SizedBox(width: 10),
          Expanded(
            child: Text(
              'Review child safety, threats and self-harm first. Immediately report suspected child sexual abuse '
              'content to police or Child Focus (childfocus.be) and remove it.',
              style: TextStyle(color: mutedText, fontSize: 13),
            ),
          ),
        ],
      ),
      const SizedBox(height: 16),
      FutureBuilder(
        future: invites,
        builder: (context, snapshot) {
          if (snapshot.hasError) return Text('${snapshot.error}', style: const TextStyle(color: danger));
          final requests = snapshot.data;
          if (requests == null || requests.isEmpty) return const SizedBox.shrink();
          return ExpansionTile(
            title: Text('Custom link requests (${requests.length})'),
            children: [
              for (final request in requests)
                ListTile(
                  title: Text('/invite/${request['code']}'),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text("${request['name']} · ${request['members']} members · requested by ${request['username']}"),
                      Wrap(
                        spacing: 8,
                        children: [
                          for (final approve in [true, false])
                            TextButton(
                              onPressed: reviewing.contains(request['id']) || snapshot.connectionState != ConnectionState.done
                                  ? null
                                  : () => _reviewInvite(request['id'] as String, approve),
                              child: Text(approve ? 'Approve' : 'Decline'),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
      FutureBuilder(
        future: reports,
        builder: (context, snapshot) {
          if (snapshot.hasError) return Text('${snapshot.error}', style: const TextStyle(color: danger));
          final list = snapshot.data;
          if (list == null) return const Center(child: CircularProgressIndicator());
          return ReportQueue(list, onDone: _reload);
        },
      ),
      _ReviewLogins(reviewLogins),
    ],
  );
}

enum _Filter {
  open('Open'),
  priority('Priority'),
  appeals('Appeals'),
  automatic('Picture checks'),
  handled('Handled');

  const _Filter(this.label);
  final String label;

  bool includes(Map<String, dynamic> report) {
    if (report['resolvedAt'] != null) return this == handled;
    return switch (this) {
      _Filter.open => true,
      _Filter.priority => _priority(report),
      _Filter.appeals => report['appeal'] != null,
      _Filter.automatic => report['source'] == 'auto',
      _Filter.handled => false,
    };
  }
}

bool _priority(Map<String, dynamic> report) =>
    report['childSafety'] != null || const {'child', 'threats', 'selfharm'}.contains(report['category']);

class ReportQueue extends StatefulWidget {
  const ReportQueue(this.reports, {super.key, required this.onDone});
  final List<Map<String, dynamic>> reports;
  final VoidCallback onDone;

  @override
  State<ReportQueue> createState() => _ReportQueueState();
}

class _ReportQueueState extends State<ReportQueue> {
  final search = TextEditingController();
  var filter = _Filter.open;

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final query = search.text.trim().toLowerCase();
    final matches = widget.reports
        .where(
          (r) =>
              query.isEmpty ||
              [
                r['target']['username'],
                r['reporter'],
                r['where']?['name'],
                r['reason'],
                r['content'],
                r['appeal']?['text'],
                r['action'],
                r['note'],
              ].any((field) => field is String && field.toLowerCase().contains(query)),
        )
        .toList();
    final visible = matches.where(filter.includes).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: search,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            hintText: 'Search people, servers or text',
            prefixIcon: const Icon(Icons.search),
            suffixIcon: search.text.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Clear search',
                    icon: const Icon(Icons.close),
                    onPressed: () => setState(search.clear),
                  ),
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          children: [
            for (final option in _Filter.values)
              ChoiceChip(
                showCheckmark: false,
                label: Text('${option.label}  ${matches.where(option.includes).length}'),
                selected: option == filter,
                onSelected: (_) => setState(() => filter = option),
              ),
          ],
        ),
        if (widget.reports.length >= 200)
          const Text(
            'Search and counts cover the first 200 reports. Open reports come first.',
            style: TextStyle(color: mutedText, fontSize: 13),
          ),
        const SizedBox(height: 12),
        if (visible.isEmpty)
          ListTile(
            leading: Icon(query.isEmpty ? Icons.inbox_outlined : Icons.search_off),
            title: Text(
              query.isNotEmpty
                  ? 'No matches in this view.'
                  : switch (filter) {
                      _Filter.open => 'No open reports.',
                      _Filter.priority => 'No open priority reports.',
                      _Filter.appeals => 'No open appeals.',
                      _Filter.automatic => 'No open picture checks.',
                      _Filter.handled => 'No handled reports in this list.',
                    },
            ),
          ),
        // Keep expansion and evidence state attached to the same report across searches.
        for (final r in visible) _ReportCard(r, key: ValueKey(r['id']), onDone: widget.onDone),
      ],
    );
  }
}

/// When the app review account (the one Apple's reviewers sign in with) signed in, and from which app.
class _ReviewLogins extends StatelessWidget {
  const _ReviewLogins(this.future);
  final Future<Map<String, dynamic>> future;

  static String _app(String? platform) => switch (platform) {
    'ios' => 'iOS',
    'android' => 'Android',
    'windows' => 'Windows',
    'macos' => 'Mac',
    'web' || 'browser' => 'Browser',
    _ => 'Unknown app',
  };

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: future,
    builder: (context, snapshot) {
      final data = snapshot.data;
      // Older servers don't have it; nothing to show then.
      if (data == null || data['username'] == null) return const SizedBox.shrink();
      final logins = (data['logins'] as List).cast<Map<String, dynamic>>();
      return ExpansionTile(
        leading: const Icon(Icons.login),
        title: const Text('App review sign-ins'),
        subtitle: Text(data['username'] as String),
        children: [
          if (logins.isEmpty)
            const ListTile(leading: Icon(Icons.login), title: Text('Hasn’t signed in yet.'))
          else
            for (final l in logins)
              ListTile(
                leading: const Icon(Icons.login),
                title: Text('Signed in on ${_app(l['platform'] as String?)}'),
                subtitle: Text(_when(DateTime.parse(l['at'] as String).millisecondsSinceEpoch)),
              ),
        ],
      );
    },
  );
}

String _when(num ms) {
  final t = DateTime.fromMillisecondsSinceEpoch(ms.toInt());
  String two(int n) => n.toString().padLeft(2, '0');
  return '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
}

class _Tag extends StatelessWidget {
  const _Tag(this.icon, this.label, this.color);
  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon, size: 16, color: color),
      const SizedBox(width: 4),
      Flexible(
        child: Text(
          label,
          style: TextStyle(color: color, fontSize: 13, fontWeight: FontWeight.w700),
        ),
      ),
    ],
  );
}

class _ReportCard extends StatefulWidget {
  const _ReportCard(this.report, {super.key, required this.onDone, this.inLog = false});
  final Map<String, dynamic> report;
  final VoidCallback onDone;

  /// Shown in the person's own log: no button to open it again.
  final bool inLog;

  @override
  State<_ReportCard> createState() => _ReportCardState();
}

class _ReportCardState extends State<_ReportCard> {
  bool expanded = false;
  Map<String, dynamic> get report => widget.report;
  bool get inLog => widget.inLog;

  Future<void> _decide(BuildContext context) async {
    final onDone = widget.onDone;
    final api = AppScope.of(context).api;
    final hasMessage = report['messageId'] != null && report['messageThere'] == true;
    var remove = hasMessage;
    final profilePicture = report['profilePicture'] == true;
    // A profile picture the check refused: block it, or let them keep it after all (the check got it wrong).
    final refusedProfilePicture = report['refusedProfilePicture'] == true;
    // Their profile picture now (the check let it through but flagged it, or someone reported it): block it, or let them
    // keep it. One the check only flagged starts on keeping it; a refused one or one a person reported, on removing it.
    // The same for their profile banner.
    final refusedBanner = report['refusedBanner'] == true;
    final banner = report['banner'] == true && !profilePicture;
    final refused = refusedProfilePicture || refusedBanner;
    final pictureChoice = profilePicture || refusedProfilePicture || banner || refusedBanner;
    final flaggedOnly = (profilePicture || banner) && !refused && report['source'] == 'auto';
    final isBanner = (banner || refusedBanner) && !profilePicture && !refusedProfilePicture;
    final what = isBanner ? 'banner' : 'profile picture';
    var removePicture = pictureChoice && !flaggedOnly;
    var keepPicture = flaggedOnly;
    var days = 0;
    final childSafety = report['childSafety'] != null;
    var police = false;
    // An appeal against the picture check removing their picture or video: let it through, or keep it removed.
    final appeal = report['appeal'] != null;
    var allow = false;
    final note = TextEditingController();
    final go = await showAppDialog<bool>(
      context: context,
      builder: (context) => DisposeWith([note], child: StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          scrollable: true,
          title: Text('Review report about ${report['target']['username']}'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (appeal)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: allow,
                    onChanged: (v) => setState(() => allow = v ?? false),
                    title: const Text('Accept the appeal'),
                    subtitle: const Text('It’s fine: they can send it again. Left off, it stays removed. They’re emailed either way.'),
                  ),
                if (hasMessage)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: remove,
                    onChanged: (v) => setState(() => remove = v ?? false),
                    title: const Text('Remove the message for everyone'),
                  ),
                if (pictureChoice) ...[
                  Text(refused ? 'The refused $what' : 'Their $what',
                      style: const TextStyle(color: mutedText)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    children: [
                      ChoiceChip(
                        label: const Text('Remove and block it'),
                        selected: removePicture,
                        onSelected: (_) => setState(() {
                          removePicture = true;
                          keepPicture = false;
                        }),
                      ),
                      ChoiceChip(
                        label: const Text('Let them keep it'),
                        selected: keepPicture,
                        onSelected: (_) => setState(() {
                          removePicture = false;
                          keepPicture = true;
                        }),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    keepPicture
                        ? refused
                              ? 'It becomes their $what again, and they can put it up again.'
                              : 'It stays up, and the picture check won’t flag it for them again.'
                        : 'Nobody can put this picture up again.',
                    style: const TextStyle(color: mutedText, fontSize: 12),
                  ),
                  const SizedBox(height: 12),
                ],
                if (childSafety)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: police,
                    onChanged: (v) => setState(() => police = v ?? false),
                    title: const Text('I passed it to Child Focus or the police'),
                    subtitle: const Text('Bans the account for good. The kept pictures and videos stay for the police.'),
                  ),
                if (!police) ...[
                  const Text('Account', style: TextStyle(color: mutedText)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final (d, label) in const [(0, 'Leave it'), (1, '1 day'), (7, '7 days'), (30, '30 days'), (-1, 'Ban')])
                        ChoiceChip(label: Text(label), selected: days == d, onSelected: (_) => setState(() => days = d)),
                    ],
                  ),
                ],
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
              child: Text(
                appeal
                    ? (allow ? 'Accept appeal' : 'Keep it removed')
                    : !remove && !removePicture && !keepPicture && days == 0 && !police
                    ? 'Dismiss report'
                    : 'Apply decision',
              ),
            ),
          ],
        ),
      )),
    );
    final reason = note.text.trim(); // read now: the controller goes with the dialog
    if (go != true) return;
    try {
      await api.resolveReport(
        report['id'] as String,
        removeMessage: remove,
        removePicture: removePicture,
        keepPicture: keepPicture,
        suspendDays: police ? -1 : days,
        note: reason,
        police: police,
        allow: allow,
      );
      onDone();
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }

  Future<void> _revert(BuildContext context) async {
    final go = await showAppDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Revert this decision?'),
        content: Text(
          'This report will return to the open queue so you can decide again. The previous decision stays in the history. '
          'Removed content won’t be restored.'
          '${report['suspensionHere'] == true ? ' This report’s suspension or ban will be lifted.' : ''}'
          '${report['blockHere'] == true ? ' This report’s picture block will be lifted. Other blocks still apply.' : ''}'
          '${report['unlinkedSuspension'] == true ? ' The current suspension has no confirmed source and must be lifted separately.' : ''}'
          '${report['pictureAllowed'] == true ? ' This report’s media approval will be withdrawn.' : ''}'
          '${report['appeal'] != null ? ' A new decision will send another email.' : ''}',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Revert')),
        ],
      ),
    );
    if (go != true || !context.mounted) return;
    try {
      await AppScope.of(context).api.revertReport(report['id'] as String, report['resolvedAt'] as num);
      widget.onDone();
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }

  /// A picture blocked when this report was handled is fine after all: unblocked, and let through for them (a profile
  /// picture taken off is put back while they have none).
  Future<void> _unblock(BuildContext context) async {
    final onDone = widget.onDone;
    final go = await showAppDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Unblock the picture?'),
        content: const Text('Anyone can put it up again, and the picture check won’t flag it for them. '
            'If it was their profile picture or banner and they have none now, it goes back up.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Unblock')),
        ],
      ),
    );
    if (go != true || !context.mounted) return;
    try {
      await AppScope.of(context).api.resolveReport(report['id'] as String, keepPicture: true, note: report['note'] as String? ?? '');
      onDone();
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final onDone = widget.onDone;
    final target = report['target'] as Map<String, dynamic>;
    final where = report['where'] as Map<String, dynamic>?;
    final auto = report['source'] == 'auto';
    final handler = report['action'] == 'removed automatically'
        ? 'Picture check'
        : 'Handled by ${report['resolvedBy'] ?? 'unknown moderator'}';
    final suspendedUntil = target['suspendedUntil'] as num?;
    final place = where == null
        ? ''
        : switch (where['kind']) {
            'server' => ' in ${where['name']}',
            'dm' => ' in a DM',
            _ => ' in a group chat',
          };
    final handled = report['resolvedAt'] != null;
    final priority = !handled && _priority(report);
    final shots = (report['screenshots'] as num?) ?? 0;
    final statusColor = priority
        ? const Color(0xFFFF939E)
        : handled
        ? mutedText
        : accent;
    final reason = report['reason'] as String;
    final source = auto ? 'Picture check' : 'Reported by ${report['reporter'] ?? 'a deleted account'}';
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: priority ? danger.withValues(alpha: .65) : lineColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            button: true,
            expanded: expanded,
            child: InkWell(
              onTap: () => setState(() => expanded = !expanded),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Wrap(
                            spacing: 10,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              _Tag(
                                priority
                                    ? Icons.warning_amber_rounded
                                    : handled
                                    ? Icons.check_circle_outline
                                    : Icons.schedule,
                                priority
                                    ? 'Priority'
                                    : handled
                                    ? 'Handled'
                                    : 'Open',
                                statusColor,
                              ),
                              if (report['appeal'] != null) _Tag(Icons.undo_rounded, 'Appeal', const Color(0xFFFFD18B)),
                              if (suspendedUntil != null)
                                _Tag(
                                  Icons.block,
                                  suspendedUntil >= 8.64e15 ? 'Banned' : 'Suspended',
                                  const Color(0xFFFF939E),
                                ),
                              Text(_when(report['at'] as num), style: const TextStyle(color: mutedText, fontSize: 12)),
                            ],
                          ),
                        ),
                        Icon(expanded ? Icons.expand_less : Icons.expand_more, color: mutedText),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text('${target['username']}$place', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                    const SizedBox(height: 3),
                    Text(reason, maxLines: expanded ? null : 2, overflow: expanded ? null : TextOverflow.ellipsis),
                    const SizedBox(height: 6),
                    Text(
                      [
                        source,
                        '${target['reports']} total report${target['reports'] == 1 ? '' : 's'}',
                        if (report['hasPicture'] == true || (report['childSafety']?['media'] as List?)?.isNotEmpty == true)
                          'Media',
                        if (shots > 0) '$shots screenshot${shots == 1 ? '' : 's'}',
                      ].join('  ·  '),
                      style: const TextStyle(color: mutedText, fontSize: 13),
                    ),
                    if (handled) Text('Outcome · ${report['action']}', style: TextStyle(color: accent)),
                  ],
                ),
              ),
            ),
          ),
          if (expanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Divider(height: 1),
                  if (report['appeal'] case final Map<String, dynamic> appeal) ...[
                    const SizedBox(height: 10),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(color: surfaceColor, borderRadius: BorderRadius.circular(10)),
                      child: Text(
                        'Appealed ${_when(appeal['at'] as num)}: they say the picture check got it wrong.'
                        '${appeal['text'] != null ? '\n“${appeal['text']}”' : ''}',
                      ),
                    ),
                  ],
                  if (report['content'] != null) ...[
                    const SizedBox(height: 10),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(color: surfaceColor, borderRadius: BorderRadius.circular(10)),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Reported message', style: TextStyle(color: mutedText, fontSize: 12)),
                          Text(report['content'] as String),
                        ],
                      ),
                    ),
                  ],
                  if (report['childSafety'] case final Map<String, dynamic> safety) ...[
                    const SizedBox(height: 10),
                    _ChildSafety(report['id'] as String, safety),
                  ],
                  if (report['hasPicture'] == true && report['childSafety'] == null) ...[
                    const SizedBox(height: 10),
                    _Evidence(() => AppScope.of(context).api.reportedPicture(report['id'] as String)),
                  ],
                  if (shots > 0) ...[
                    const SizedBox(height: 10),
                    const Text(
                      'Screenshots from the reporter (tap one to look):',
                      style: TextStyle(color: mutedText, fontSize: 12),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (var n = 0; n < shots; n++)
                          SizedBox(
                            width: 200,
                            child: _Evidence(() => AppScope.of(context).api.reportScreenshotFor(report['id'] as String, n)),
                          ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 10),
                  if (handled)
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      children: [
                        Text(
                          '$handler · ${_when(report['resolvedAt'] as num)}${report['note'] != null ? ' (${report['note']})' : ''}',
                          style: const TextStyle(color: mutedText),
                        ),
                        if (!inLog && target['id'] != null) _LogButton(target, onDone),
                        if (report['canRevert'] == true)
                    TextButton.icon(
                      onPressed: () => _revert(context),
                      icon: const Icon(Icons.undo_rounded, size: 18),
                      label: const Text('Revert'),
                    ),
                  if (report['pictureBlocked'] == true)
                          TextButton.icon(
                            onPressed: () => _unblock(context),
                            icon: const Icon(Icons.undo_rounded, size: 18),
                            label: const Text('Unblock the picture'),
                          ),
                      ],
                    )
                  else
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilledButton.icon(
                          onPressed: () => _decide(context),
                          icon: const Icon(Icons.gavel_rounded, size: 18),
                          label: const Text('Review actions'),
                        ),
                        if (!inLog && target['id'] != null) _LogButton(target, onDone),
                        if (suspendedUntil != null)
                          TextButton(
                            onPressed: () async {
                              try {
                                await AppScope.of(context).api.unsuspend(target['id'] as String);
                                onDone();
                              } catch (e) {
                                if (context.mounted) showError(context, e);
                              }
                            },
                            child: const Text('Lift suspension'),
                          ),
                      ],
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// What a child-safety report needs: what to do, whether the message was hidden, the reported person's email (kept
/// even if they delete their account), and the pictures and videos kept as evidence.
class _ChildSafety extends StatelessWidget {
  const _ChildSafety(this.reportId, this.safety);
  final String reportId;
  final Map<String, dynamic> safety;

  @override
  Widget build(BuildContext context) {
    final media = (safety['media'] as List? ?? const []).cast<Map<String, dynamic>>();
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: danger.withValues(alpha: .12),
        border: Border.all(color: danger.withValues(alpha: .5)),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('A child may be at risk', style: TextStyle(color: danger, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text(safety['help'] as String? ?? ''),
          if (safety['hidden'] == true) ...[
            const SizedBox(height: 6),
            const Text('The message was hidden for everyone as soon as it was reported.', style: TextStyle(color: mutedText)),
          ],
          if (safety['email'] != null) ...[
            const SizedBox(height: 6),
            SelectableText('Their email: ${safety['email']}', style: const TextStyle(color: mutedText)),
          ],
          if (media.isNotEmpty) ...[
            const SizedBox(height: 8),
            const Text('Kept as evidence (tap a picture to look):', style: TextStyle(color: mutedText, fontSize: 12)),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final m in media)
                  if (m['video'] == true || m['encrypted'] == true)
                    Chip(
                      avatar: Icon(m['video'] == true ? Icons.videocam_outlined : Icons.lock_outline, size: 18),
                      label: Text(
                        m['encrypted'] == true ? 'Encrypted (the reporter’s copy is below, if sent)' : 'A video, kept on the server',
                      ),
                    )
                  else
                    SizedBox(
                      width: 200,
                      child: _Evidence(() => AppScope.of(context).api.reportMedia(reportId, (m['n'] as num).toInt())),
                    ),
              ],
            ),
          ],
          // An encrypted message's picture, as the reporter's app showed it.
          if (media.any((m) => m['encrypted'] == true)) ...[
            const SizedBox(height: 8),
            _Evidence(() => AppScope.of(context).api.reportedPicture(reportId)),
          ],
        ],
      ),
    );
  }
}

/// Opens a reported person's log.
class _LogButton extends StatelessWidget {
  const _LogButton(this.target, this.onReturn);
  final VoidCallback onReturn;
  final Map<String, dynamic> target;

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    onPressed: () async {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => PersonLogScreen(target['id'] as String, target['username'] as String)),
      );
      if (context.mounted) onReturn();
    },
    icon: const Icon(Icons.history_rounded, size: 18),
    label: Text('${target['username']}’s log'),
  );
}

/// A reported person's log, for the admins: their account, every report about them and what came of it, the servers
/// they're in, and their recent messages there. DMs and group chats are end-to-end encrypted, so those can't be shown.
class PersonLogScreen extends StatefulWidget {
  const PersonLogScreen(this.userId, this.username, {super.key});
  final String userId;
  final String username;

  @override
  State<PersonLogScreen> createState() => _PersonLogScreenState();
}

class _PersonLogScreenState extends State<PersonLogScreen> {
  late Future<Map<String, dynamic>> log = _load();

  Future<Map<String, dynamic>> _load() => AppScope.of(context).api.personLog(widget.userId);
  void _reload() => setState(() {
    log = _load();
  });

  @override
  Widget build(BuildContext context) => SettingsPage(
    title: '${widget.username}’s log',
    actions: [IconButton(onPressed: _reload, icon: const Icon(Icons.refresh), tooltip: 'Refresh')],
    children: [
      FutureBuilder(
        future: log,
        builder: (context, snapshot) {
          if (snapshot.hasError) return Text('${snapshot.error}', style: const TextStyle(color: danger));
          final data = snapshot.data;
          if (data == null) return const Center(child: CircularProgressIndicator());
          final user = data['user'] as Map<String, dynamic>;
          final reports = (data['reports'] as List).cast<Map<String, dynamic>>();
          final servers = (data['servers'] as List).cast<Map<String, dynamic>>();
          final messages = (data['messages'] as List).cast<Map<String, dynamic>>();
          final encrypted = (data['encryptedMessages'] as num?)?.toInt() ?? 0;
          final suspendedUntil = user['suspendedUntil'] as num?;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SettingsSection('Account', [
                ListTile(
                  leading: const Icon(Icons.person_outline),
                  title: Text(user['username'] as String),
                  subtitle: Text('Joined ${_when(user['joinedAt'] as num)} · made ${user['reportsMade']} report'
                      '${user['reportsMade'] == 1 ? '' : 's'} themselves'),
                ),
                if (suspendedUntil != null)
                  ListTile(
                    leading: const Icon(Icons.block, color: danger),
                    title: Text(suspendedUntil >= 8.64e15 ? 'Banned' : 'Suspended until ${_when(suspendedUntil)}'),
                    subtitle: user['suspendedReason'] != null ? Text(user['suspendedReason'] as String) : null,
                    trailing: TextButton(
                      onPressed: () async {
                        try {
                          await AppScope.of(context).api.unsuspend(user['id'] as String);
                          _reload();
                        } catch (e) {
                          if (context.mounted) showError(context, e);
                        }
                      },
                      child: const Text('Lift'),
                    ),
                  ),
              ]),
              const SizedBox(height: 8),
              Text(
                'Reports about them (${reports.length})',
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
              ),
              const SizedBox(height: 8),
              for (final r in reports) _ReportCard(r, key: ValueKey(r['id']), onDone: _reload, inLog: true),
              if (servers.isNotEmpty) ...[
                const SizedBox(height: 8),
                SettingsSection('Servers they’re in (${servers.length})', [
                  for (final g in servers)
                    ListTile(
                      dense: true,
                      leading: Icon(g['owner'] == true ? Icons.star_rounded : Icons.tag, size: 20),
                      title: Text(g['name'] as String),
                      subtitle: Text('${g['owner'] == true ? 'Owner · ' : ''}joined ${_when(g['joinedAt'] as num)}'),
                    ),
                ]),
              ],
              const SizedBox(height: 8),
              SettingsSection('Recent messages in servers (${messages.length})', [
                if (messages.isEmpty)
                  const ListTile(title: Text('No messages in servers.', style: TextStyle(color: mutedText))),
                for (final m in messages) _LogMessage(m),
              ]),
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 8, 4, 16),
                child: Text(
                  'DMs and group chats are end-to-end encrypted, so they can’t be shown here'
                  '${encrypted > 0 ? ' ($encrypted sent in the last 30 days)' : ''}. Reporters can add screenshots of them.',
                  style: const TextStyle(color: mutedText, fontSize: 12),
                ),
              ),
            ],
          );
        },
      ),
    ],
  );
}

class _LogMessage extends StatelessWidget {
  const _LogMessage(this.message);
  final Map<String, dynamic> message;

  @override
  Widget build(BuildContext context) {
    final where = message['where'] as Map<String, dynamic>;
    final deleted = message['deleted'] == true;
    final text = message['text'] as String;
    return ListTile(
      dense: true,
      title: Text(
        '${where['name']} · #${where['channel']} · ${_when(message['at'] as num)}'
        '${message['editedAt'] != null ? ' · edited' : ''}',
        style: const TextStyle(color: mutedText, fontSize: 12),
      ),
      subtitle: Text(
        deleted
            ? 'Deleted'
            : [if (text.isNotEmpty) text, if (message['picture'] == true) '[picture]'].join(' '),
        style: TextStyle(fontStyle: deleted ? FontStyle.italic : null, color: deleted ? mutedText : null),
      ),
    );
  }
}

/// A reported picture, blurred until tapped: it may be something nobody should have to see by surprise.
class _Evidence extends StatefulWidget {
  const _Evidence(this.load);
  final Future<Uint8List?> Function() load;
  @override
  State<_Evidence> createState() => _EvidenceState();
}

class _EvidenceState extends State<_Evidence> {
  late final Future<Uint8List?> bytes = widget.load();
  bool shown = false;

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: bytes,
    builder: (context, snapshot) {
      final data = snapshot.data;
      if (data == null) {
        // (done without one: it isn't on the server)
        return Text(snapshot.connectionState == ConnectionState.done ? 'Couldn’t load the picture.' : 'Loading picture…');
      }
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
                  // Decoded at most as tall as it's shown, not at full size.
                  child: Image.memory(
                    data,
                    fit: BoxFit.contain,
                    cacheHeight: (260 * MediaQuery.devicePixelRatioOf(context)).ceil(),
                  ),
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
