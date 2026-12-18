// Beta testers' free cards (see beta_claims.dart): a banner where cards are picked (the Customise menu, the shop) saying
// how many free cards are left, and the page to spend them: cards for beta testers only (free), cards that aren't out
// yet, and cards that are out that they can't use yet. Only for testers with the 'beta-claims' switch on; nothing
// shows for anyone else.
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../beta_claims.dart';
import '../features.dart';
import '../main.dart' show AppScope;
import 'card_styles.dart';
import 'settings_screen.dart' show SettingsSection;
import 'theme.dart';

/// Your free cards now: null unless you get them (the switch on for you and the server said so).
BetaClaims? get betaClaimsNow => Features.on(betaClaimsFeature) ? BetaClaims.now.value : null;

/// "Beta tester: 7 of 10 free cards left", with a button to the page; nothing for anyone who doesn't get them.
class BetaCardsBanner extends StatelessWidget {
  const BetaCardsBanner({super.key, this.onOpen, this.padding = EdgeInsets.zero});

  /// Around it when it shows.
  final EdgeInsets padding;

  /// Called before the page opens (the Customise menu closes itself first).
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([BetaClaims.now, Features.keys]),
    builder: (context, _) {
      final beta = betaClaimsNow;
      if (beta == null) return const SizedBox.shrink();
      final banner = Material(
        color: _betaColor.withValues(alpha: .14),
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: _betaColor.withValues(alpha: .4)),
        ),
        child: ListTile(
          dense: true,
          leading: const Icon(Icons.card_giftcard_rounded, color: _betaColor),
          title: Text(
            'Beta tester: ${beta.left} of ${beta.claims} free cards left',
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          subtitle: const Text('Thanks for testing. Pick any cards, even unreleased ones.'),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () {
            final navigator = Navigator.of(context);
            onOpen?.call();
            unawaited(navigator.push(MaterialPageRoute<void>(builder: (_) => const BetaCardsScreen())));
          },
        ),
      );
      return Padding(padding: padding, child: banner);
    },
  );
}

const _betaColor = Color(0xFFC08BFF);
const _banner = Color(0xFF3A4A7A);

class BetaCardsScreen extends StatefulWidget {
  const BetaCardsScreen({super.key});
  @override
  State<BetaCardsScreen> createState() => _BetaCardsScreenState();
}

class _BetaCardsScreenState extends State<BetaCardsScreen> {
  bool busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(AppScope.of(context).loadShop());
    });
  }

  /// The card called [id] in this app; null for one from a newer app.
  static CardStyle? _style(String id) => allCardStyles.where((s) => s.id == id).firstOrNull;

  Future<void> _claim(BetaClaims beta, String id, {required bool betaOnly}) async {
    final name = _style(id)?.name ?? id;
    final ok = await showAppDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Claim $name?'),
        content: Text(
          betaOnly
              ? 'It\'s free for beta testers and yours for good. It doesn\'t use one of your free cards.'
              : 'Use 1 of your ${beta.left} free cards on $name? It\'s yours for good.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Claim')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => busy = true);
    try {
      await AppScope.of(context).betaClaim(id);
      if (mounted) showMessage(context, '$name is yours.');
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Beta tester cards')),
    body: ListenableBuilder(
      listenable: Listenable.merge([BetaClaims.now, Features.keys]),
      builder: (context, _) {
        final beta = betaClaimsNow;
        if (beta == null) {
          return const Center(
            child: Padding(
              padding: EdgeInsets.all(32),
              child: Text('Free cards are for Destinova\'s beta testers.', style: TextStyle(color: mutedText)),
            ),
          );
        }
        final known = [
          for (final id in beta.betaOnly)
            if (_style(id) != null) id,
        ];
        final unreleased = [
          for (final s in allCardStyles)
            if (beta.unreleased.contains(s.id)) s.id,
        ];
        final out = [
          for (final s in allCardStyles)
            if (!beta.unreleased.contains(s.id) && (beta.claimable.contains(s.id) || beta.claimed.contains(s.id))) s.id,
        ];
        return LayoutBuilder(
          builder: (context, box) => ListView(
            padding: EdgeInsets.symmetric(
              horizontal: (box.maxWidth - 720).clamp(32, double.infinity) / 2,
              vertical: 16,
            ),
            children: [
              SettingsSection('Beta tester', [
                ListTile(
                  leading: const Icon(Icons.card_giftcard_rounded, color: _betaColor),
                  title: Text(
                    '${beta.left} of ${beta.claims} free cards left',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: const Text(
                    'Thanks for testing Destinova. Each free card gets you one card of your choice, kept for good, '
                    'even ones that aren\'t out yet. They don\'t run out: use them whenever you like.',
                  ),
                ),
              ]),
              if (known.isNotEmpty)
                _grid('Beta testers only · free', [
                  for (final id in known)
                    _item(
                      id,
                      beta.owned.contains(id) ? 'Yours' : 'Claim free',
                      beta.owned.contains(id) || busy ? null : () => _claim(beta, id, betaOnly: true),
                      badge: 'Beta testers only',
                    ),
                ]),
              if (unreleased.isNotEmpty) _grid('Unreleased', [for (final id in unreleased) _spend(beta, id)]),
              if (out.isNotEmpty) _grid('Out now', [for (final id in out) _spend(beta, id)]),
            ],
          ),
        );
      },
    ),
  );

  /// A card one of your free cards gets you.
  Widget _spend(BetaClaims beta, String id) {
    if (beta.claimed.contains(id) || !beta.claimable.contains(id)) return _item(id, 'Yours', null);
    if (beta.left <= 0) return _item(id, 'None left', null);
    return _item(id, 'Claim free', busy ? null : () => _claim(beta, id, betaOnly: false));
  }

  Widget _grid(String title, List<Widget> items) => SettingsSection(title, [
    Padding(
      padding: const EdgeInsets.all(14),
      child: Wrap(spacing: 10, runSpacing: 12, children: items),
    ),
  ]);

  /// A card with a button under it ([label]; [onTap] null: shown as text).
  Widget _item(String id, String label, VoidCallback? onTap, {String? badge}) {
    final style = _style(id)!;
    return SizedBox(
      width: 96,
      child: Column(
        children: [
          IgnorePointer(
            child: CardStyleSample(still: true, style: style, banner: _banner, selected: false, onTap: () {}),
          ),
          if (badge != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                badge,
                textAlign: TextAlign.center,
                style: const TextStyle(color: _betaColor, fontSize: 10, fontWeight: FontWeight.w600),
              ),
            ),
          const SizedBox(height: 4),
          SizedBox(
            height: 30,
            child: onTap == null
                ? Center(
                    child: Text(label, style: const TextStyle(color: mutedText, fontSize: 12)),
                  )
                : FilledButton.tonal(
                    style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 10)),
                    onPressed: onTap,
                    child: Text(label, style: const TextStyle(fontSize: 12)),
                  ),
          ),
        ],
      ),
    );
  }
}
