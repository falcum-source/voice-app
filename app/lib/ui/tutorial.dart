// The welcome tour a new account sees when Destinova first opens: a few short pages on how things work, then the
// community guidelines, which have to be agreed to before carrying on. It can be opened again from Settings.
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../main.dart';
import 'motion.dart';
import 'theme.dart';

class _Page {
  const _Page(this.icon, this.title, this.points);
  final IconData icon;
  final String title;
  final List<(IconData, String)> points;
}

const _pages = <_Page>[
  _Page(Icons.waving_hand_outlined, 'Welcome to $appName', [
    (Icons.forum_outlined, 'Chat, talk and stream with your friends, all in one place.'),
    (Icons.timer_outlined, 'This quick tour shows you around. It takes about a minute.'),
  ]),
  _Page(Icons.dns_outlined, 'Servers and channels', [
    (Icons.add_rounded, 'Tap + in the server list to make your own server or join one with an invite link.'),
    (Icons.tag_rounded, 'Text channels are for messages, pictures, GIFs and polls.'),
    (Icons.volume_up_outlined, 'Voice rooms are for talking. Tap one to join, tap Leave to hang up.'),
  ]),
  _Page(Icons.headset_mic_outlined, 'In a voice room', [
    (Icons.mic_off_outlined, 'Mute your mic or deafen yourself with the buttons at the bottom.'),
    (Icons.screen_share_outlined, 'Share your screen or a game, or turn on your camera.'),
    (Icons.tune_rounded, 'Set your mic, noise suppression and sounds in Settings.'),
  ]),
  _Page(Icons.people_outline, 'Friends and messages', [
    (Icons.person_add_alt_1_outlined, 'Add friends by their username, or from their profile.'),
    (Icons.lock_outline, 'Direct messages are end-to-end encrypted: only you and them can read them.'),
    (Icons.call_outlined, 'Call a friend straight from your messages.'),
  ]),
  _Page(Icons.palette_outlined, 'Make it yours', [
    (Icons.account_circle_outlined, 'Add a profile picture, a display name and a status.'),
    (Icons.color_lens_outlined, 'Pick your colours and look in Settings.'),
    (Icons.notifications_none_rounded, 'Choose which notifications you get, per server and channel.'),
  ]),
];

const _rules = <(IconData, String)>[
  (Icons.favorite_border_rounded, 'Be kind. No harassment, bullying, threats or sharing someone’s personal info.'),
  (Icons.block_rounded, 'No hate speech, and no attacking people for who they are.'),
  (Icons.no_adult_content_outlined, 'No sexual content, and never anything involving minors.'),
  (Icons.gavel_rounded, 'Nothing illegal, and nothing that isn’t yours to share.'),
  (Icons.report_gmailerrorred_rounded, 'No spam, scams, fake accounts, malware or phishing links.'),
  (Icons.flag_outlined, 'See something wrong? Report the message or person from its menu. We look at every report.'),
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
          _heading(Icons.shield_outlined, 'Community guidelines'),
          const Padding(
            padding: EdgeInsets.only(bottom: 14),
            child: Text('To keep $appName a good place for everyone:', style: TextStyle(color: mutedText)),
          ),
          for (final (icon, text) in _rules) _point(icon, text),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => launchUrl(AppScope.of(context).api.page('/terms'), mode: LaunchMode.externalApplication),
              child: const Text('Read the full terms of use'),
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
                    title: const Text('I’ll follow these guidelines'),
                  ),
                const SizedBox(height: 12),
                _dots(),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Flexible(
                      child: page > 0
                          ? TextButton(onPressed: () => _go(page - 1), child: const Text('Back'))
                          : TextButton(onPressed: () => _go(_last), child: const Text('Skip')),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: _onRules
                          ? FilledButton(onPressed: agreed ? _finish : null, child: const Text('Let’s go'))
                          : FilledButton(onPressed: () => _go(page + 1), child: const Text('Next')),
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
