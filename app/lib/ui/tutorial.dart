// The welcome tour a new account sees when Destinova first opens: a few short pages on how things work, then the
// community guidelines, which have to be agreed to before carrying on. It can be opened again from Settings.
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/language.dart';
import '../main.dart';
import 'theme.dart';

class _Page {
  const _Page(this.icon, this.title, this.points);
  final IconData icon;
  final String title;
  final List<(IconData, String)> points;
}

List<_Page> _tour(AppLocalizations strings) => [
  _Page(Icons.waving_hand_outlined, strings.welcome(appName), [
    (Icons.forum_outlined, strings.tourIntro),
    (Icons.timer_outlined, strings.tourMinute),
  ]),
  _Page(Icons.dns_outlined, strings.tourServers, [
    (Icons.add_rounded, strings.tourCreate),
    (Icons.tag_rounded, strings.tourChannels),
    (Icons.volume_up_outlined, strings.tourRooms),
  ]),
  _Page(Icons.headset_mic_outlined, strings.tourVoice, [
    (Icons.mic_off_outlined, strings.tourMute),
    (Icons.screen_share_outlined, strings.tourShare),
    (Icons.tune_rounded, strings.tourMic),
  ]),
  _Page(Icons.people_outline, strings.tourFriends, [
    (Icons.person_add_alt_1_outlined, strings.tourAdd),
    (Icons.lock_outline, strings.tourPrivate),
    (Icons.call_outlined, strings.tourCall),
  ]),
  _Page(Icons.palette_outlined, strings.tourPersonal, [
    (Icons.account_circle_outlined, strings.tourProfile),
    (Icons.color_lens_outlined, strings.tourColors),
    (Icons.notifications_none_rounded, strings.tourAlerts),
  ]),
];

List<(IconData, String)> _rules(AppLocalizations strings) => [
  (Icons.favorite_border_rounded, strings.beKind),
  (Icons.block_rounded, strings.noHate),
  (Icons.no_adult_content_outlined, strings.noAdult),
  (Icons.gavel_rounded, strings.legalContent),
  (Icons.report_gmailerrorred_rounded, strings.noSpam),
  (Icons.flag_outlined, strings.reportIssues),
];

/// Shows the tour. Done once it closes ([AppState.tutorialDone]).
Future<void> showTutorial(BuildContext context) =>
    showDialog<void>(context: context, barrierDismissible: false, builder: (_) => const _Tutorial());

class _Tutorial extends StatefulWidget {
  const _Tutorial();
  @override
  State<_Tutorial> createState() => _TutorialState();
}

class _TutorialState extends State<_Tutorial> {
  int page = 0;
  bool agreed = false;

  late List<_Page> _pages;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _pages = _tour(context.l10n);
  }

  int get _last => _pages.length; // the guidelines come after the tour's pages
  bool get _onRules => page == _last;

  void _go(int next) => setState(() => page = next.clamp(0, _last));

  void _finish() {
    AppScope.of(context).tutorialDone();
    Navigator.pop(context);
  }

  Widget _point(IconData icon, String text) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 20, color: accent),
        const SizedBox(width: 12),
        Expanded(child: Text(text, style: const TextStyle(height: 1.35))),
      ],
    ),
  );

  Widget _body() {
    if (_onRules) {
      return Column(
        key: const ValueKey('rules'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _heading(Icons.shield_outlined, context.l10n.guidelines),
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: Text(context.l10n.rulesIntro(appName), style: TextStyle(color: mutedText)),
          ),
          for (final (icon, text) in _rules(context.l10n)) _point(icon, text),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => launchUrl(AppScope.of(context).api.page('/terms'), mode: LaunchMode.externalApplication),
              child: Text(context.l10n.fullTerms),
            ),
          ),
        ],
      );
    }
    final p = _pages[page];
    return Column(
      key: ValueKey(page),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [_heading(p.icon, p.title), for (final (icon, text) in p.points) _point(icon, text)],
    );
  }

  Widget _heading(IconData icon, String title) => Padding(
    padding: const EdgeInsets.only(bottom: 18),
    child: Row(
      children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(12)),
          child: Icon(icon, color: accent),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Text(title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
        ),
      ],
    ),
  );

  Widget _dots() => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (var i = 0; i <= _last; i++)
        AnimatedContainer(
          duration: Motion.time(context, 200),
          curve: Motion.enter,
          margin: const EdgeInsets.symmetric(horizontal: 3),
          width: i == page ? 18 : 7,
          height: 7,
          decoration: BoxDecoration(color: i == page ? accent : lineColor, borderRadius: BorderRadius.circular(4)),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: Dialog(
        insetPadding: const EdgeInsets.all(16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: SingleChildScrollView(
                    child: MotionSize(child: MotionIn(change: page, onMount: false, child: _body())),
                  ),
                ),
                // Outside the scrolling part, so it's never hidden below the guidelines on a small screen.
                if (_onRules)
                  CheckboxListTile(
                    value: agreed,
                    onChanged: (v) => setState(() => agreed = v ?? false),
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: Text(context.l10n.agreeRules),
                  ),
                const SizedBox(height: 12),
                _dots(),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Flexible(
                      child: page > 0
                          ? TextButton(onPressed: () => _go(page - 1), child: Text(context.l10n.back))
                          : TextButton(onPressed: () => _go(_last), child: Text(context.l10n.skip)),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: _onRules
                          ? FilledButton(onPressed: agreed ? _finish : null, child: Text(context.l10n.letsGo))
                          : FilledButton(onPressed: () => _go(page + 1), child: Text(context.l10n.next)),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
