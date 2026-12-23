// Beta testers' free cards (see beta_claims.dart): a banner where cards are picked (the Customise menu, the shop) saying
// how many free cards are left, and the page to spend them: cards for beta testers only (free), cards that aren't out
// yet, and cards that are out that they can't use yet. Only for testers with the 'beta-claims' switch on; nothing
// shows for anyone else. The first time, a popup thanks them and takes them to the page (showBetaThanks; AppState's
// betaThanksDue says when). A card is shown on their own profile (banner, picture, name) before they claim it.
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../beta_claims.dart';
import '../features.dart';
import '../main.dart' show AppScope;
import 'card_styles.dart';
import 'profile_banner.dart';
import 'settings_screen.dart' show SettingsSection;
import 'theme.dart';

/// Your free cards now: null unless you get them (the switch on for you and the server said so).
BetaClaims? get betaClaimsNow => Features.on(betaClaimsFeature) ? BetaClaims.now.value : null;

/// "Beta tester: 2 of 5 free cards left", with a button to the page; nothing for anyone who doesn't get them.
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
const _previewWidth = 280.0;

/// "Thanks for testing": tells a tester about their free cards, with a button to the page with every card.
Future<void> showBetaThanks(BuildContext context) async {
  final beta = betaClaimsNow;
  if (beta == null) return;
  final pick = await showAppDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      icon: const Icon(Icons.card_giftcard_rounded, color: _betaColor, size: 36),
      title: const Text('Thanks for testing Destinova'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: Text(
          'You helped shape Destinova.\n\n'
          'As a thank-you, ${beta.claims} free cards are yours: pick any ${beta.claims} profile cards you like, even ones '
          'that aren\'t out yet, and keep them for good. There\'s no rush, they don\'t run out.',
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Later')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('See all the cards')),
      ],
    ),
  );
  if (pick == true && context.mounted) {
    unawaited(Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const BetaCardsScreen())));
  }
}

/// A card on your own profile: your banner, your picture and your name in [style], as others would see it.
class CardOnMyProfile extends StatelessWidget {
  const CardOnMyProfile(this.style, {this.subtitle, this.keepScene, super.key});

  /// Whether a scene covers the banner; your profile's own choice when null.
  final bool? keepScene;
  final String? subtitle;
  final CardStyle style;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final me = state.user;
    final look = me == null ? null : state.profileCards.myLook;
    final banner = me == null ? _banner : ProfileBanner.colorOf(me.username, look);
    // A fixed size (scaled down where a narrow phone's dialog has less room), so it can sit in a dialog.
    final height = ProfileBanner.heightFor(_previewWidth);
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Container(
        width: _previewWidth,
        clipBehavior: Clip.none,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.white12),
        ),
        child: StyledCard(
          // A new card for each style, so a scene that plays when the card opens plays again.
          key: ValueKey(style.id),
          style: style,
          banner: banner,
          radius: 14,
          blur: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: height + 34,
                child: Stack(
                  children: [
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      height: height,
                      child: CardEffectOver(
                        keepScene: keepScene ?? look?.keepBannerEffect ?? false,
                        child: me == null
                            ? ColoredBox(color: banner)
                            : ProfileBanner(userId: me.id, username: me.username, look: look, height: height),
                      ),
                    ),
                    Positioned(
                      left: 14,
                      top: height - 38,
                      child: Container(
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(color: style.top(banner), shape: BoxShape.circle),
                        child: Avatar(me?.username ?? '', size: 64),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 16),
                child: Builder(
                  builder: (context) => Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        me?.name ?? 'Your name',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: CardTone.ink(context)),
                      ),
                      const SizedBox(height: 2),
                      Text(subtitle ?? style.name, style: TextStyle(fontSize: 12, color: CardTone.muted(context))),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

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
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_style(id) case final style?) ...[CardOnMyProfile(style), const SizedBox(height: 14)],
              Text(
                betaOnly
                    ? 'It\'s free for beta testers and yours for good. It doesn\'t use one of your free cards.'
                    : 'Use 1 of your ${beta.left} free cards on $name? It\'s yours for good.',
              ),
            ],
          ),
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

  /// A card on your own profile, to look at (tapping its picture): with a button to claim it when you can.
  Future<void> _look(String id, VoidCallback? claim) async {
    final style = _style(id);
    if (style == null) return;
    final wants = await showAppDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(style.name),
        content: SingleChildScrollView(child: CardOnMyProfile(style)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Close')),
          if (claim != null) FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Claim free')),
        ],
      ),
    );
    if (wants == true && mounted) claim?.call();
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
          builder: (context, box) {
            final side = (box.maxWidth - 720).clamp(32, double.infinity) / 2;
            final width = box.maxWidth - side * 2;
            return CustomScrollView(
              slivers: [
                const SliverToBoxAdapter(child: SizedBox(height: 16)),
                for (final sliver in [
                  SliverToBoxAdapter(
                    key: const ValueKey('left'),
                    child: SettingsSection('Beta tester', [
                      ListTile(
                        leading: const Icon(Icons.card_giftcard_rounded, color: _betaColor),
                        title: Text(
                          '${beta.left} of ${beta.claims} free cards left',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: const Text(
                          'Thanks for testing Destinova. Each free card gets you one card of your choice, kept for good, '
                          'even ones that aren\'t out yet. They don\'t run out: use them whenever you like. '
                          'Tap a card to see it on your own profile first.',
                        ),
                      ),
                    ]),
                  ),
                  if (known.isNotEmpty)
                    ..._grid(width, 'Beta testers only · free', [
                      for (final id in known)
                        _item(
                          id,
                          beta.owned.contains(id) ? 'Yours' : 'Claim free',
                          beta.owned.contains(id) || busy ? null : () => _claim(beta, id, betaOnly: true),
                          badge: 'Beta testers only',
                        ),
                    ]),
                  if (unreleased.isNotEmpty)
                    ..._grid(width, 'Unreleased', [for (final id in unreleased) _spend(beta, id)]),
                  if (out.isNotEmpty) ..._grid(width, 'Out now', [for (final id in out) _spend(beta, id)]),
                ])
                  SliverPadding(key: sliver.key, padding: EdgeInsets.symmetric(horizontal: side), sliver: sliver),
                const SliverToBoxAdapter(child: SizedBox(height: 16)),
              ],
            );
          },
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

  /// A section of cards in a page [width] wide. Only the rows on screen are made: there can be hundreds of cards.
  List<Widget> _grid(double width, String title, List<Widget> items) => SettingsSection.slivers(
    title,
    SliverPadding(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 2),
      sliver: SliverList.list(
        children: cardRows(
          [
            // A Material each: a tapped card lights up on top of the section, not under it.
            for (final item in items) Material(type: MaterialType.transparency, child: item),
          ],
          width: width - 28,
          tile: 96,
          spacing: 10,
          runSpacing: 12,
          centred: true,
        ),
      ),
    ),
  );

  /// A card with a button under it ([label]; [onTap] null: shown as text).
  Widget _item(String id, String label, VoidCallback? onTap, {String? badge}) {
    final style = _style(id)!;
    return SizedBox(
      width: 96,
      child: Column(
        children: [
          Tooltip(
            message: 'See it on your profile',
            child: CardStyleSample(still: true, style: style, banner: _banner, selected: false, onTap: () => _look(id, onTap)),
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
