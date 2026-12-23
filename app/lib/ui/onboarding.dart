// A server's onboarding: what someone joining sees first. A welcome (title, text, colour), the server's rules to
// accept, and questions whose answers give roles (and so open the channels those roles see). Until they've gone
// through it they can read but not write. Server settings → Onboarding sets it all up, with a preview.
import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../main.dart';
import '../state.dart';
import 'emoji_picker.dart' show pickEmoji;
import 'home_screen.dart' show openChannel;
import 'role_name.dart';
import 'server_settings.dart' show roleColors, roleColor;
import 'settings_screen.dart';
import 'theme.dart';
import 'unsaved_work.dart';

/// The servers whose onboarding was offered this run, so closing it with "Later" doesn't bring it straight back.
final _offered = <String>{};

/// Opens the open server's onboarding once, if you joined it and haven't gone through it yet.
void offerOnboarding(BuildContext context, AppState state) {
  final group = state.group;
  if (group == null || !group.onboardingPending || !group.hasOnboarding || state.tutorialPending) return;
  if (!_offered.add(group.id)) return;
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (context.mounted) unawaited(showOnboarding(context, state, group));
  });
}

/// Shows [group]'s onboarding to go through (or, with [preview], what it would look like, saving nothing).
Future<void> showOnboarding(BuildContext context, AppState state, Group group, {Onboarding? preview}) {
  final onboarding = preview ?? group.onboarding;
  if (onboarding == null) return Future.value();
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _OnboardingFlow(state: state, group: group, onboarding: onboarding, preview: preview != null),
  );
}

/// Text that reads well on [color].
Color _inkOn(Color color) => color.computeLuminance() > .45 ? const Color(0xFF111111) : Colors.white;

class _OnboardingFlow extends StatefulWidget {
  const _OnboardingFlow({required this.state, required this.group, required this.onboarding, required this.preview});
  final AppState state;
  final Group group;
  final Onboarding onboarding;
  final bool preview;

  @override
  State<_OnboardingFlow> createState() => _OnboardingFlowState();
}

class _OnboardingFlowState extends State<_OnboardingFlow> {
  int page = 0;
  bool busy = false;
  // Going through it again: the rules were already accepted and the answers are the ones picked before (those that
  // are still there to pick).
  late bool agreed = !widget.preview && !widget.group.onboardingPending;
  late final picks = <String, Set<String>>{
    if (!widget.preview)
      for (final q in o.questions)
        q.id: {
          for (final id in widget.group.onboardingAnswers[q.id] ?? const <String>[])
            if (q.options.any((option) => option.id == id)) id,
        },
  };

  Onboarding get o => widget.onboarding;
  bool get _hasRules => o.rules.isNotEmpty;

  /// The "Start here" channels that are still there.
  late final List<TextChannel> _start = [
    for (final id in o.channels) ?widget.group.channels.where((c) => c.id == id).firstOrNull,
  ];

  /// Welcome, then the rules (if any), one page per question, and "Start here" (if it has channels).
  int get _pages => 1 + (_hasRules ? 1 : 0) + o.questions.length + (_start.isEmpty ? 0 : 1);
  bool get _onStart => _start.isNotEmpty && page == _pages - 1;
  bool get _onRules => _hasRules && page == 1;
  OnboardingQuestion? get _question {
    final i = page - 1 - (_hasRules ? 1 : 0);
    return i >= 0 && i < o.questions.length ? o.questions[i] : null;
  }

  bool get _last => page == _pages - 1;
  Color get _color => o.color != null ? roleColor(o.color!) : accent;

  bool get _canGoOn {
    if (_onRules) return agreed;
    final q = _question;
    if (q != null && q.required) return picks[q.id]?.isNotEmpty == true;
    return true;
  }

  // Everything up to here has to be done too (a later page can't be reached past a rule or a required question).
  bool get _allDone =>
      (!_hasRules || agreed) && o.questions.every((q) => !q.required || picks[q.id]?.isNotEmpty == true);

  Future<void> _finish({TextChannel? open}) async {
    if (widget.preview) {
      Navigator.pop(context);
      return;
    }
    setState(() => busy = true);
    try {
      final answers = {
        for (final q in o.questions)
          if (picks[q.id]?.isNotEmpty == true) q.id: picks[q.id]!.toList(),
      };
      final fresh = await widget.state.api.finishOnboarding(widget.group.id, answers);
      widget.state.setGroup(fresh);
      if (!mounted) return;
      final state = widget.state, navigator = Navigator.of(context);
      showMessage(context, widget.group.onboardingPending ? 'Welcome to ${widget.group.name}!' : 'Your answers were saved');
      navigator.pop();
      if (open != null && state.group?.id == widget.group.id && navigator.mounted) {
        openChannel(navigator.context, state, open);
      }
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void _pick(OnboardingQuestion q, OnboardingOption option) => setState(() {
    final set = picks.putIfAbsent(q.id, () => <String>{});
    if (set.contains(option.id)) {
      set.remove(option.id);
    } else {
      if (!q.multiple) set.clear();
      set.add(option.id);
    }
  });

  Widget _welcome() {
    final server = widget.group.name;
    final title = Onboarding.filled(o.title.isEmpty ? 'Welcome to {server}!' : o.title, server);
    final text = Onboarding.filled(o.text, server);
    final steps = [
      if (_hasRules) 'read the rules',
      if (o.questions.isNotEmpty) 'answer ${o.questions.length == 1 ? 'a question' : '${o.questions.length} questions'}',
    ];
    return Column(
      key: const ValueKey('welcome'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
        if (text.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(text, style: const TextStyle(height: 1.4)),
        ],
        if (steps.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(
            'Before you start writing, ${steps.join(' and ')}.',
            style: const TextStyle(color: mutedText),
          ),
        ],
      ],
    );
  }

  Widget _rules() => Column(
    key: const ValueKey('rules'),
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text('Rules', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
      const SizedBox(height: 4),
      Text('Everyone in ${widget.group.name} follows these.', style: const TextStyle(color: mutedText)),
      const SizedBox(height: 14),
      for (final (i, rule) in o.rules.indexed)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 24,
                height: 24,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: _color.withValues(alpha: .22), borderRadius: BorderRadius.circular(7)),
                child: Text('${i + 1}', style: TextStyle(color: _color, fontWeight: FontWeight.w800, fontSize: 12)),
              ),
              const SizedBox(width: 12),
              Expanded(child: Text(rule, style: const TextStyle(height: 1.35))),
            ],
          ),
        ),
    ],
  );

  Widget _questionPage(OnboardingQuestion q) {
    final chosen = picks[q.id] ?? const <String>{};
    return Column(
      key: ValueKey('q-${q.id}'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(q.title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        Text(
          [
            if (q.description.isNotEmpty) q.description,
            q.multiple ? 'Pick as many as you like.' : 'Pick one.',
            if (!q.required) 'You can skip this.',
          ].join(' '),
          style: const TextStyle(color: mutedText),
        ),
        const SizedBox(height: 14),
        for (final option in q.options)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _OptionTile(
              option: option,
              selected: chosen.contains(option.id),
              multiple: q.multiple,
              color: _color,
              onTap: () => _pick(q, option),
            ),
          ),
      ],
    );
  }

  Widget _startHere() => Column(
    key: const ValueKey('start'),
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Text('Start here', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
      const SizedBox(height: 4),
      const Text('Pick a channel to begin in.', style: TextStyle(color: mutedText)),
      const SizedBox(height: 14),
      for (final channel in _start)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Material(
            color: surfaceColor,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: const BorderSide(color: lineColor),
            ),
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              leading: Icon(Icons.tag, color: _color),
              title: Text(channel.name, style: const TextStyle(fontWeight: FontWeight.w600)),
              trailing: const Icon(Icons.chevron_right, color: mutedText),
              enabled: !busy && _allDone,
              onTap: () => _finish(open: channel),
            ),
          ),
        ),
    ],
  );

  Widget _dots() => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (var i = 0; i < _pages; i++)
        AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          margin: const EdgeInsets.symmetric(horizontal: 3),
          width: i == page ? 18 : 7,
          height: 7,
          decoration: BoxDecoration(color: i == page ? _color : lineColor, borderRadius: BorderRadius.circular(4)),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final q = _question;
    final color = _color;
    final button = o.color == null
        ? null
        : FilledButton.styleFrom(backgroundColor: color, foregroundColor: _inkOn(color));
    final canClose = widget.preview || !widget.group.onboardingPending;
    return PopScope(
      canPop: canClose,
      child: Dialog(
        insetPadding: const EdgeInsets.all(16),
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // The server's colour across the top.
              Container(
                height: 64,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                decoration: BoxDecoration(
                  gradient: LinearGradient(colors: [color, color.withValues(alpha: .35)]),
                ),
                child: Row(
                  children: [
                    Icon(Icons.waving_hand_rounded, color: _inkOn(color)),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        widget.preview ? 'Preview: ${widget.group.name}' : widget.group.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: _inkOn(color), fontWeight: FontWeight.w700, fontSize: 16),
                      ),
                    ),
                    if (canClose)
                      IconButton(
                        tooltip: 'Close',
                        icon: Icon(Icons.close, color: _inkOn(color)),
                        onPressed: () => Navigator.pop(context),
                      ),
                  ],
                ),
              ),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(24, 20, 24, 8),
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 180),
                    child: page == 0
                        ? _welcome()
                        : (_onRules ? _rules() : (_onStart ? _startHere() : _questionPage(q!))),
                  ),
                ),
              ),
              if (_onRules)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: CheckboxListTile(
                    value: agreed,
                    activeColor: color,
                    onChanged: (v) => setState(() => agreed = v ?? false),
                    controlAffinity: ListTileControlAffinity.leading,
                    title: const Text('I’ve read the rules and will follow them'),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: Column(
                  children: [
                    if (_pages > 1) _dots(),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Flexible(
                          child: page > 0
                              ? TextButton(
                                  style: TextButton.styleFrom(foregroundColor: color),
                                  onPressed: () => setState(() => page--),
                                  child: const Text('Back'),
                                )
                              : (!canClose
                                    ? TextButton(
                                        style: TextButton.styleFrom(foregroundColor: color),
                                        onPressed: () => Navigator.pop(context),
                                        child: const Text('Later'),
                                      )
                                    : const SizedBox()),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: FilledButton(
                            style: button,
                            onPressed: busy || !_canGoOn || (_last && !_allDone)
                                ? null
                                : (_last ? _finish : () => setState(() => page++)),
                            child: Text(
                              _last ? (o.button.isEmpty ? 'Finish' : o.button) : (page == 0 ? 'Get started' : 'Next'),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _OptionTile extends StatelessWidget {
  const _OptionTile({
    required this.option,
    required this.selected,
    required this.multiple,
    required this.color,
    required this.onTap,
  });
  final OnboardingOption option;
  final bool selected;
  final bool multiple;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: selected ? color.withValues(alpha: .16) : surfaceColor,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
      side: BorderSide(color: selected ? color : lineColor, width: selected ? 1.5 : 1),
    ),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            if (option.emoji case final emoji? when emoji.isNotEmpty) ...[
              Text(emoji, style: const TextStyle(fontSize: 24)),
              const SizedBox(width: 12),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(option.label, style: const TextStyle(fontWeight: FontWeight.w600)),
                  if (option.description.isNotEmpty)
                    Text(option.description, style: const TextStyle(color: mutedText, fontSize: 13)),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              selected
                  ? (multiple ? Icons.check_box_rounded : Icons.radio_button_checked_rounded)
                  : (multiple ? Icons.check_box_outline_blank_rounded : Icons.radio_button_off_rounded),
              color: selected ? color : mutedText,
            ),
          ],
        ),
      ),
    ),
  );
}

// ---------- Setting it up (Server settings → Onboarding) ----------

var _idCount = 0;
String _newId() => '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}${_idCount++}';

class _OptionDraft {
  _OptionDraft(OnboardingOption o)
    : id = o.id,
      label = TextEditingController(text: o.label),
      description = TextEditingController(text: o.description),
      emoji = o.emoji,
      roleIds = [...o.roleIds];
  final String id;
  final TextEditingController label;
  final TextEditingController description;
  String? emoji;
  List<String> roleIds;
  OnboardingOption get value => OnboardingOption(
    id: id,
    label: label.text.trim(),
    description: description.text.trim(),
    emoji: emoji,
    roleIds: roleIds,
  );
  void dispose() {
    label.dispose();
    description.dispose();
  }
}

class _QuestionDraft {
  _QuestionDraft(OnboardingQuestion q)
    : id = q.id,
      title = TextEditingController(text: q.title),
      description = TextEditingController(text: q.description),
      multiple = q.multiple,
      required = q.required,
      options = [for (final o in q.options) _OptionDraft(o)];
  final String id;
  final TextEditingController title;
  final TextEditingController description;
  bool multiple;
  bool required;
  final List<_OptionDraft> options;
  OnboardingQuestion get value => OnboardingQuestion(
    id: id,
    title: title.text.trim(),
    description: description.text.trim(),
    multiple: multiple,
    required: required,
    options: [for (final o in options) o.value],
  );
  void dispose() {
    title.dispose();
    description.dispose();
    for (final o in options) {
      o.dispose();
    }
  }
}

/// Server settings → Onboarding: turned on or off, the welcome, the rules and the questions, with a preview.
class OnboardingSettings extends StatefulWidget {
  const OnboardingSettings({super.key});

  @override
  State<OnboardingSettings> createState() => _OnboardingSettingsState();
}

class _OnboardingSettingsState extends State<OnboardingSettings> with UnsavedWork {
  AppState? _state;
  String? _groupId;
  bool enabled = false;
  final title = TextEditingController();
  final text = TextEditingController();
  final button = TextEditingController();
  int? color;
  final rules = <TextEditingController>[];
  final questions = <_QuestionDraft>[];
  var channels = <String>[];
  bool dirty = false;
  bool busy = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final state = _state = AppScope.of(context);
    final group = state.group;
    if (group != null && group.id != _groupId) _load(group);
  }

  void _load(Group group) {
    _groupId = group.id;
    final o = group.onboarding ?? const Onboarding();
    enabled = o.enabled;
    title.text = o.title;
    text.text = o.text;
    button.text = o.button;
    color = o.color;
    _clear();
    rules.addAll([for (final r in o.rules) TextEditingController(text: r)]);
    questions.addAll([for (final q in o.questions) _QuestionDraft(q)]);
    channels = [...o.channels];
    dirty = false;
  }

  void _clear() {
    for (final r in rules) {
      r.dispose();
    }
    for (final q in questions) {
      q.dispose();
    }
    rules.clear();
    questions.clear();
  }

  @override
  void dispose() {
    _clear();
    title.dispose();
    text.dispose();
    button.dispose();
    super.dispose();
  }

  void _change(VoidCallback change) => setState(() {
    change();
    dirty = true;
  });

  Onboarding _draft({bool? on}) => Onboarding(
    enabled: on ?? enabled,
    title: title.text.trim(),
    text: text.text.trim(),
    color: color,
    button: button.text.trim(),
    rules: [
      for (final r in rules)
        if (r.text.trim().isNotEmpty) r.text.trim(),
    ],
    questions: [for (final q in questions) q.value],
    channels: channels,
  );

  Future<void> _save({bool? on}) async {
    final state = _state!, id = _groupId!;
    final sent = _draft(on: on);
    final before = jsonEncode(sent.toJson());
    setState(() => busy = true);
    try {
      state.setGroup(await state.api.saveOnboarding(id, sent));
      if (!mounted) return;
      setState(() {
        if (on != null) enabled = on;
        dirty = jsonEncode(_draft().toJson()) != before; // (changed again since it was sent)
      });
      showMessage(context, on == null ? 'Onboarding saved' : (on ? 'Onboarding is on' : 'Onboarding is off'));
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  /// The roles an answer can give: below your own highest role and without permissions (anyone joining can pick
  /// them), plus those it gives already.
  Future<void> _pickRoles(Group group, _OptionDraft option) async {
    final me = _state?.user?.id ?? '';
    final canRoles = group.can(ServerPermission.manageRoles);
    final roles = [
      for (final r in group.roles)
        if (option.roleIds.contains(r.id) ||
            (canRoles && r.platform == null && r.permissions.isEmpty && group.canManageRole(me, r)))
          r,
    ];
    if (roles.isEmpty) {
      showError(
        context,
        canRoles
            ? 'There are no roles to give. Make one without permissions in Server settings → Roles first.'
            : 'Giving roles takes the Manage roles permission.',
      );
      return;
    }
    final picked = await showAppDialog<List<String>>(
      context: context,
      builder: (context) => _RolePicker(roles: roles, picked: option.roleIds, canChange: canRoles),
    );
    if (picked != null) _change(() => option.roleIds = picked);
  }

  /// Channels everyone can see (not private, not in a private category): only those can be a place to start.
  static bool _public(Group group, TextChannel c) =>
      c.kind != 'audit' &&
      c.viewRoles == null &&
      group.categories.where((k) => k.id == c.categoryId).firstOrNull?.viewRoles == null;

  Widget _startChannels(Group group) {
    final open = [for (final c in group.channels) if (_public(group, c)) c];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Up to three channels offered at the end, to open one. Only channels everyone can see.',
            style: TextStyle(color: mutedText),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final c in open)
                FilterChip(
                  label: Text('# ${c.name}'),
                  selected: channels.contains(c.id),
                  onSelected: !channels.contains(c.id) && channels.length >= 3
                      ? null
                      : (on) => _change(() => on ? channels.add(c.id) : channels.remove(c.id)),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _field(TextEditingController c, String label, {String? hint, int max = 100, int lines = 1, String? helper}) =>
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
        child: TextField(
          controller: c,
          maxLength: max,
          minLines: 1,
          maxLines: lines,
          decoration: InputDecoration(labelText: label, hintText: hint, helperText: helper, helperMaxLines: 2),
          onChanged: (_) => setState(() => dirty = true),
        ),
      );

  Widget _colors() => Container(
    width: double.infinity,
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Colour', style: TextStyle(color: mutedText, fontSize: 13)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final c in <int?>[null, 0x5865F2, ...roleColors])
              Tooltip(
                message: c == null ? 'The app’s colour' : '',
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: () => _change(() => color = c),
                  child: Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: c == null ? accent : roleColor(c),
                      border: Border.all(color: color == c ? Colors.white : Colors.transparent, width: 2.5),
                    ),
                    child: c == null ? Icon(Icons.auto_awesome, size: 16, color: accentInk) : null,
                  ),
                ),
              ),
          ],
        ),
      ],
    ),
  );

  List<Widget> _question(Group group, int i) {
    final q = questions[i];
    return [
      _field(q.title, 'Question', hint: 'What are you here for?'),
      _field(q.description, 'Description (optional)', max: 200),
      AppSwitchTile(
        value: q.multiple,
        title: const Text('People can pick more than one answer'),
        onChanged: (v) => _change(() => q.multiple = v),
      ),
      AppSwitchTile(
        value: q.required,
        title: const Text('Required'),
        subtitle: const Text('It has to be answered to finish.', style: TextStyle(color: mutedText)),
        onChanged: (v) => _change(() => q.required = v),
      ),
      for (final (j, option) in q.options.indexed) _optionRow(group, q, j, option),
      if (q.options.length < 12)
        ListTile(
          leading: const Icon(Icons.add),
          title: const Text('Add an answer'),
          onTap: () => _change(() => q.options.add(_OptionDraft(OnboardingOption(id: _newId())))),
        ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(
          children: [
            IconButton(
              tooltip: 'Move up',
              icon: const Icon(Icons.arrow_upward),
              onPressed: i == 0 ? null : () => _change(() => questions.insert(i - 1, questions.removeAt(i))),
            ),
            IconButton(
              tooltip: 'Move down',
              icon: const Icon(Icons.arrow_downward),
              onPressed: i == questions.length - 1
                  ? null
                  : () => _change(() => questions.insert(i + 1, questions.removeAt(i))),
            ),
            Expanded(
              child: Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  style: TextButton.styleFrom(foregroundColor: danger),
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Delete question'),
                  onPressed: () => _change(() => questions.removeAt(i).dispose()),
                ),
              ),
            ),
          ],
        ),
      ),
    ];
  }

  Widget _optionRow(Group group, _QuestionDraft q, int j, _OptionDraft option) {
    final given = [
      for (final id in option.roleIds)
        ?group.roles.where((r) => r.id == id).firstOrNull,
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          IconButton(
            tooltip: 'Emoji',
            onPressed: () async {
              final emoji = await pickEmoji(context);
              if (emoji != null) _change(() => option.emoji = emoji);
            },
            onLongPress: () => _change(() => option.emoji = null),
            icon: option.emoji?.isNotEmpty == true
                ? Text(option.emoji!, style: const TextStyle(fontSize: 22))
                : const Icon(Icons.add_reaction_outlined),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: option.label,
                  maxLength: 60,
                  decoration: InputDecoration(labelText: 'Answer ${j + 1}', counterText: ''),
                  onChanged: (_) => setState(() => dirty = true),
                ),
                TextField(
                  controller: option.description,
                  maxLength: 120,
                  decoration: const InputDecoration(labelText: 'Description (optional)', counterText: ''),
                  onChanged: (_) => setState(() => dirty = true),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    for (final role in given)
                      Chip(
                        visualDensity: VisualDensity.compact,
                        label: RoleName.of(role.name, role),
                      ),
                    ActionChip(
                      visualDensity: VisualDensity.compact,
                      avatar: const Icon(Icons.sell_outlined, size: 16),
                      label: Text(given.isEmpty ? 'Give roles' : 'Change roles'),
                      onPressed: () => _pickRoles(group, option),
                    ),
                  ],
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Remove answer',
            icon: const Icon(Icons.close, color: mutedText),
            onPressed: () => _change(() => q.options.removeAt(j).dispose()),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return PopScope(
      canPop: !dirty,
      onPopInvokedWithResult: (popped, _) async {
        if (popped) return;
        final leave = await showAppDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Leave without saving?'),
            content: const Text('Your changes to the onboarding aren’t saved yet.'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Keep editing')),
              FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Leave')),
            ],
          ),
        );
        if (leave == true && context.mounted) {
          setState(() => dirty = false);
          Navigator.pop(context);
        }
      },
      child: SettingsPage(
        title: 'Onboarding',
        actions: [
          if (state.group != null)
            TextButton(
              onPressed: () => showOnboarding(context, state, state.group!, preview: _draft()),
              child: const Text('Preview'),
            ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: FilledButton(onPressed: dirty && !busy ? _save : null, child: const Text('Save')),
          ),
        ],
        builder: () {
          final group = state.group;
          if (group == null || !group.can(ServerPermission.manageServer)) {
            return const [
              Padding(
                padding: EdgeInsets.all(32),
                child: Center(
                  child: Text('You aren’t allowed to change this.', style: TextStyle(color: mutedText)),
                ),
              ),
            ];
          }
          return [
            SettingsSection('Onboarding', [
              AppSwitchTile(
                value: enabled,
                secondary: const Icon(Icons.waving_hand_outlined),
                title: const Text('Onboarding'),
                subtitle: const Text(
                  'People who join see your welcome, accept the rules and answer your questions before they can '
                  'write. Answers can give roles, which opens the channels those roles see. People already here '
                  'aren’t asked.',
                  style: TextStyle(color: mutedText),
                ),
                onChanged: busy ? null : (on) => _save(on: on),
              ),
            ]),
            SettingsSection('Welcome', [
              _field(title, 'Title', hint: 'Welcome to {server}!', helper: '{server} becomes the server’s name.'),
              _field(text, 'Welcome text', hint: 'What this server is about', max: 2000, lines: 8),
              _field(button, 'Last button', hint: 'Finish', max: 40),
              _colors(),
            ]),
            SettingsSection('Rules', [
              for (final (i, rule) in rules.indexed)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
                  child: Row(
                    children: [
                      Text('${i + 1}.', style: const TextStyle(color: mutedText, fontWeight: FontWeight.w700)),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextField(
                          controller: rule,
                          maxLength: 300,
                          minLines: 1,
                          maxLines: 4,
                          decoration: const InputDecoration(hintText: 'A rule', counterText: ''),
                          onChanged: (_) => setState(() => dirty = true),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Remove rule',
                        icon: const Icon(Icons.close, color: mutedText),
                        onPressed: () => _change(() => rules.removeAt(i).dispose()),
                      ),
                    ],
                  ),
                ),
              if (rules.length < 20)
                ListTile(
                  leading: const Icon(Icons.add),
                  title: const Text('Add a rule'),
                  subtitle: rules.isEmpty
                      ? const Text('With rules, people tick that they’ll follow them.', style: TextStyle(color: mutedText))
                      : null,
                  onTap: () => _change(() => rules.add(TextEditingController())),
                ),
            ]),
            for (var i = 0; i < questions.length; i++) SettingsSection('Question ${i + 1}', _question(group, i)),
            if (questions.length < 10)
              SettingsSection('Questions', [
                ListTile(
                  leading: const Icon(Icons.add),
                  title: const Text('Add a question'),
                  subtitle: const Text(
                    'For example what games they play or what they’re here for. Each answer can give roles.',
                    style: TextStyle(color: mutedText),
                  ),
                  onTap: () => _change(
                    () => questions.add(
                      _QuestionDraft(
                        OnboardingQuestion(id: _newId(), options: [OnboardingOption(id: _newId())]),
                      ),
                    ),
                  ),
                ),
              ]),
            SettingsSection('Start here', [_startChannels(group)]),
          ];
        },
      ),
    );
  }
}

class _RolePicker extends StatefulWidget {
  const _RolePicker({required this.roles, required this.picked, required this.canChange});
  final List<Role> roles;
  final List<String> picked;
  final bool canChange;

  @override
  State<_RolePicker> createState() => _RolePickerState();
}

class _RolePickerState extends State<_RolePicker> {
  late final picked = {...widget.picked};

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Roles this answer gives'),
    content: SizedBox(
      width: 360,
      child: ListView(
        shrinkWrap: true,
        children: [
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Text(
              'Only roles without permissions, since anyone joining can pick them. A private channel opens for '
              'the roles it’s for.',
              style: TextStyle(color: mutedText),
            ),
          ),
          for (final role in widget.roles)
            CheckboxListTile(
              value: picked.contains(role.id),
              onChanged: widget.canChange
                  ? (v) => setState(() => v == true ? picked.add(role.id) : picked.remove(role.id))
                  : null,
              title: RoleName.of(role.name, role),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      if (widget.canChange)
        FilledButton(
          onPressed: () => Navigator.pop(context, [
            for (final r in widget.roles)
              if (picked.contains(r.id)) r.id,
          ]),
          child: const Text('Done'),
        ),
    ],
  );
}
