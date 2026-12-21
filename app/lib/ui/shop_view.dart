// The shop (Settings → Shop): profile card styles to buy one at a time or in bundles of 5, seasonal cards to claim for
// free while their season lasts, Supporter for cards and community perks, and Streamer for streaming extras.
//
// Hidden for now: the server only shows it to Destinova's admins (and the app review accounts). An admin picks whom
// they see it as (themselves, a new account in its trial, one whose trial is over) to try how it all works. On the
// phone the app uses the platform store. Windows and web use Stripe or PayPal when configured.
import 'dart:async';

import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api.dart';
import '../features.dart';
import '../mobile_store.dart';
import '../main.dart' show AppScope;
import 'beta_cards_view.dart' show BetaCardsBanner;
import 'card_styles.dart';
import 'profile_card.dart' show supporterBadgeColor;
import 'settings_screen.dart' show AccountSettings, SettingsControl, SettingsPage, SettingsSection;
import 'theme.dart';

/// A price in euro cents as people read it: €0.99.
String euros(int cents) => '€${(cents / 100).toStringAsFixed(2)}';

/// Whether [shop] lets you use the card saved as [id] (one put together in the Customise menu needs each of its
/// parts). Without a shop everything may be used.
bool shopAllows(ShopInfo? shop, String? id) {
  if (shop == null || id == null) return true;
  final parts = CardParts.of(id);
  return (parts.custom || shop.usable(parts.colours)) &&
      (parts.frame == null || shop.usable(parts.frame!)) &&
      shopAllowsEffect(shop, parts.decor);
}

/// Whether [shop] lets you use an effect: it comes with any style that has it.
bool shopAllowsEffect(ShopInfo? shop, CardDecor decor) {
  if (shop == null || decor == CardDecor.none) return true;
  final withIt = [for (final s in cardStyles) if (s.decor == decor.unlockedBy) s.id];
  return withIt.isEmpty || withIt.any(shop.usable);
}

/// Opens the shop.
void openShop(BuildContext context) =>
    unawaited(Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const ShopScreen())));

class ShopScreen extends StatefulWidget {
  const ShopScreen({super.key});
  @override
  State<ShopScreen> createState() => _ShopScreenState();
}

class _ShopScreenState extends State<ShopScreen> {
  bool busy = false;

  /// Localized store prices. Names in the API are shared product IDs on both phones.
  Map<String, String> storePrices = const {};

  bool _native(ShopInfo shop) => MobileStore.available && (!MobileStore.play || shop.playAccount != null);
  bool _missing(ShopInfo shop, String? id) => _native(shop) && !storePrices.containsKey(id);
  bool storeAsked = false;
  StreamSubscription<String>? _problems;

  @override
  void initState() {
    super.initState();
    _problems = MobileStore.problems.listen((p) {
      if (mounted) showError(context, p);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final state = AppScope.of(context);
      await state.loadShop();
      final shop = state.shop;
      if (shop == null || !_native(shop)) return;
      final ids = {
        for (final s in shop.styles) ?s.apple,
        for (final b in shop.bundles) ?b.apple,
        ?shop.membershipApple,
        ?shop.supporterApple,
      };
      try {
        final found = await MobileStore.prices(ids);
        if (mounted) {
          setState(() {
            storePrices = found;
            storeAsked = true;
          });
        }
      } catch (_) {
        if (mounted) setState(() => storeAsked = true);
      }
    });
  }

  @override
  void dispose() {
    _refresh?.cancel();
    unawaited(_problems?.cancel());
    super.dispose();
  }

  String _price(ShopInfo shop, String? id, int cents) =>
      _native(shop) ? storePrices[id] ?? (storeAsked ? 'Unavailable' : '…') : euros(cents);

  /// Runs a shop call and puts in what the shop says after it.
  Future<void> _do(Future<ShopInfo?> Function() call, {String? done}) async {
    if (busy) return;
    final state = AppScope.of(context);
    final session = state.api.token;
    setState(() => busy = true);
    try {
      final result = await call();
      if (state.api.token != session) return;
      state.setShop(result);
      if (mounted && done != null) showMessage(context, done);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  bool get _desktopCheckout => kIsWeb || defaultTargetPlatform == TargetPlatform.windows;
  Timer? _refresh;
  String? _pending;

  Future<void> _checkout(ShopInfo shop, String what, int price, String kind, String? item, List<String>? styles) async {
    if (busy) return;
    final state = AppScope.of(context);
    final session = state.api.token;
    setState(() => busy = true);
    try {
      final opened = await Navigator.push<bool>(context, MaterialPageRoute<bool>(
        builder: (_) => ShopCheckoutPage(
          shop: shop,
          what: switch (kind) {
            'membership' => 'Streamer',
            'supporter' => 'Supporter',
            _ => what,
          },
          perks: switch (kind) {
            'membership' => shop.membershipPerks,
            'supporter' => shop.supporterPerks,
            _ => const [],
          },
          styles: styles ?? [?item],
          price: price,
          prepare: (paypal) async {
            if (!mounted || state.api.token != session) throw ApiException(401, 'Please sign in again.');
            return state.api.shopCheckout(kind, price,
                item: item, styles: styles, paypal: paypal, paypalTest: shop.paypalTest);
          },
          open: (url) async {
            if (!mounted || state.api.token != session) throw ApiException(401, 'Please sign in again.');
            return launchUrl(url, mode: LaunchMode.externalApplication, webOnlyWindowName: '_blank');
          },
        ),
      ));
      if (!mounted || opened != true || state.api.token != session) return;
      _refresh?.cancel();
      setState(() => _pending = what);
      var checking = false;
      _refresh = Timer.periodic(const Duration(seconds: 5), (timer) async {
        if (checking) return;
        checking = true;
        await state.loadShop();
        checking = false;
        if (!mounted || !timer.isActive || state.api.token != session) {
          timer.cancel();
          return;
        }
        final current = state.shop;
        final received = switch (kind) {
          'membership' => current?.memberUntil != null,
          'supporter' => current?.supporterUntil != null,
          'bundle' => current?.bundles.any((b) => b.id == item && b.owned) == true,
          _ => current?.styles.any((s) => s.id == item && s.state == 'owned') == true,
        };
        if (received || timer.tick >= 60) {
          timer.cancel();
          setState(() => _pending = null);
          if (received) showMessage(context, 'You got $what.');
        }
      });
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _buy(ShopInfo shop, String what, int price, String kind, String? apple,
      {String? item, List<String>? styles}) async {
    final api = AppScope.of(context).api;
    if (_native(shop)) {
      final account = MobileStore.play ? shop.playAccount : AppScope.of(context).user?.id;
      if (apple == null || account == null || _missing(shop, apple)) return;
      try {
        await MobileStore.buy(apple, account);
      } catch (e) {
        if (mounted) showError(context, e);
      }
      return;
    }
    if (_desktopCheckout && (shop.stripe || shop.paypal)) {
      await _checkout(shop, what, price, kind, item, styles);
      return;
    }
    if (!shop.test) {
      showMessage(context, 'Payments are not set up yet.');
      return;
    }
    final ok = await showAppDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Buy $what?'),
        content: Text('${euros(price)}. This is a test purchase: you get it, but nothing is paid.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Buy (test)')),
        ],
      ),
    );
    if (ok == true) await _do(() => api.testBuy(kind, item), done: 'You got $what.');
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return SettingsPage(
      title: 'Shop',
      builder: () {
        final shop = state.shop;
        if (shop == null) {
          return [const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator()))];
        }
        final checkout = _desktopCheckout && (shop.stripe || shop.paypal);
        final unavailable = !_native(shop) && !checkout && !shop.test;
        final supporter = shop.supporterUntil != null;
        final seasonal = shop.styles.where((s) => s.seasonName != null && s.state != 'gone').toList();
        final paid = shop.styles.where((s) => s.price != null).toList();
        return [
          // Beta testers: their free cards (nothing for anyone else).
          const BetaCardsBanner(padding: EdgeInsets.only(bottom: 20)),
          _status(shop),
          if (unavailable)
            const ListTile(
              leading: Icon(Icons.info_outline),
              title: Text('Checkout is currently unavailable'),
              subtitle: Text('You can still claim free cards and use your purchases.'),
            ),
          if (_pending != null)
            ListTile(
              leading: const Icon(Icons.shopping_bag_outlined),
              title: Text('Checking for $_pending…'),
              trailing: TextButton(onPressed: busy ? null : () => state.loadShop(), child: const Text('Refresh')),
            ),
          if (shop.admin) _adminTools(shop),
          if (shop.supporterPrice != null)
            ValueListenableBuilder(
              valueListenable: Features.keys,
              builder: (context, _, _) => supporter || Features.on('supporter-subscription')
                  ? _plan(shop, unavailable, supporter: true)
                  : const SizedBox.shrink(),
            ),
          _plan(shop, unavailable, supporter: false),
          // One section per season (the owner sets them in Settings → Admin → Cards).
          for (final season in {for (final s in seasonal) (s.seasonName, s.until)})
            SettingsSection(_seasonTitle(season.$1, season.$2), [
              Padding(
                padding: const EdgeInsets.all(14),
                child: Wrap(
                  spacing: 10,
                  runSpacing: 12,
                  children: [
                    for (final s in seasonal.where((s) => (s.seasonName, s.until) == season))
                      _item(
                        s.id,
                        s.state == 'claimed' ? 'Yours' : 'Claim',
                        s.state == 'claimed' || busy ? null : () => _do(() => state.api.claimCard(s.id), done: 'Claimed.'),
                      ),
                  ],
                ),
              ),
            ]),
          SettingsSection('Bundles', [
            for (final b in shop.bundles)
              Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(child: Text(b.name, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15))),
                        if (b.owned || supporter)
                          Text(b.owned ? 'Yours' : 'Included', style: const TextStyle(color: mutedText))
                        else
                          FilledButton(
                            onPressed: busy || unavailable || _missing(shop, b.apple)
                                ? null
                                : () => _buy(shop, b.name, b.price, 'bundle', b.apple, item: b.id, styles: b.styles),
                            child: Text(_price(shop, b.apple, b.price)),
                          ),
                      ],
                    ),
                    if (b.shopUntil != null && !b.owned && !supporter)
                      Text(
                        'In the shop until ${_date(b.shopUntil!)}',
                        style: const TextStyle(color: mutedText, fontSize: 12),
                      ),
                    const SizedBox(height: 10),
                    Wrap(spacing: 8, runSpacing: 8, children: [for (final id in b.styles) _sample(id)]),
                  ],
                ),
              ),
          ]),
          SettingsSection(_native(shop) || supporter ? 'Styles' : _stylesTitle(shop, paid), [
            Padding(
              padding: const EdgeInsets.all(14),
              child: Wrap(
                spacing: 10,
                runSpacing: 12,
                children: [
                  for (final s in paid)
                    _item(
                      s.id,
                      s.state == 'owned' ? 'Yours'
                          : supporter || (s.usable && !checkout && !_native(shop)) ? 'Included'
                          : _price(shop, s.apple, s.price!),
                      s.state == 'owned' || supporter || busy || unavailable || _missing(shop, s.apple)
                          ? null
                          : () => _buy(shop, cardStyleOf(s.id).name, s.price!, 'style', s.apple, item: s.id),
                      note: s.shopUntil != null && s.state != 'owned' ? 'Until ${_date(s.shopUntil!)}' : null,
                    ),
                ],
              ),
            ),
          ]),
          const Padding(
            padding: EdgeInsets.fromLTRB(4, 0, 4, 20),
            child: Text(
              'Free for everyone: Plain, Banner colour, your own gradient, Midnight, Sunset, Ocean and Forest.',
              style: TextStyle(color: mutedText, fontSize: 12),
            ),
          ),
        ];
      },
    );
  }

  Widget _plan(ShopInfo shop, bool unavailable, {required bool supporter}) {
    final native = _native(shop);
    final kind = supporter ? 'supporter' : 'membership';
    final name = supporter ? 'Supporter' : 'Streamer';
    final product = supporter ? shop.supporterApple : shop.membershipApple;
    final price = supporter ? shop.supporterPrice! : shop.membershipPrice;
    final until = supporter ? shop.supporterUntil : shop.memberUntil;
    final perks = supporter ? shop.supporterPerks : shop.membershipPerks;
    final what = '30 days of $name';
    return SettingsSection(name, [
      SettingsControl(
        leading: supporter
            ? const Icon(Icons.favorite_rounded, color: supporterBadgeColor)
            : const Icon(Icons.workspace_premium_rounded, color: Color(0xFFFFC857)),
        title: Text(
          until != null ? '$name · active' : native ? '$name · monthly' : '$name · 30 days',
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        subtitle: Text(perks.join('\n')),
        control: (_) => until != null
            ? Text(until.year >= 2100 ? 'No end' : 'Until ${_date(until)}', style: const TextStyle(color: mutedText))
            : FilledButton(
                onPressed: busy || unavailable || _missing(shop, product) || _pending == what
                    ? null
                    : () => _buy(shop, what, price, kind, product),
                child: Text('${native ? 'Subscribe' : 'Join'} · ${_price(shop, product, price)}'),
              ),
      ),
      if (supporter && until != null)
        ListTile(
          leading: const Icon(Icons.badge_outlined),
          title: const Text('Profile card and badges'),
          subtitle: const Text('Choose a card and turn on your Supporter badge.'),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const AccountSettings())),
        ),
      if (!supporter)
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Text(
            'Without Streamer, iPhone streams show the watermark for 12 seconds every 5 minutes. '
            'Replays saved during those streams show it too.',
            style: TextStyle(color: mutedText, fontSize: 13),
          ),
        ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              until != null
                  ? 'Phone subscriptions renew monthly until cancelled in the store. Web and Windows purchases do not renew. '
                  : !native
                      ? 'One payment for 30 days. Does not renew automatically. '
                      : 'Renews monthly until you cancel'
                        '${MobileStore.play ? ' in Google Play' : ' in your Apple ID settings, at least 24 hours before renewal'}. ',
              style: const TextStyle(color: mutedText, fontSize: 12),
            ),
            _link('Terms of use', '/terms'),
            const Text(' · ', style: TextStyle(color: mutedText, fontSize: 12)),
            _link('Privacy policy', '/privacy'),
            if (native && until != null) ...[
              const Text(' · ', style: TextStyle(color: mutedText, fontSize: 12)),
              _link('Manage subscription', MobileStore.play
                  ? 'https://play.google.com/store/account/subscriptions'
                  : 'https://apps.apple.com/account/subscriptions'),
            ],
          ],
        ),
      ),
    ]);
  }

  Widget _status(ShopInfo shop) {
    final (icon, title, line) = switch (shop.status) {
      'trial' => (
        Icons.hourglass_top_rounded,
        'Free trial: ${_left(shop.trialUntil!)} left',
        'Every style and 1440p streaming are yours until ${_date(shop.trialUntil!)}. Keep what you like after.',
      ),
      'supporter' => (
        Icons.favorite_rounded,
        'You’re a Supporter',
        'Use every shop card until ${_date(shop.supporterUntil!)}. Cards you buy or claim stay yours.',
      ),
      'member' when shop.supporterUntil != null => (
        Icons.favorite_rounded,
        'Supporter and Streamer are active',
        'Shop cards ${_until(shop.supporterUntil!)}. Streaming extras ${_until(shop.memberUntil!)}.',
      ),
      'member' => (
        Icons.workspace_premium_rounded,
        'Streamer is active',
        '1440p streaming and watermark-free streams and replays ${_until(shop.memberUntil!)}.',
      ),
      'basic' => (
        Icons.lock_outline_rounded,
        'Your free trial is over',
        'Buy a card or bundle to keep it, or choose a plan below.',
      ),
      _ => (
        Icons.verified_rounded,
        shop.admin ? 'Admin access' : 'Tester access',
        shop.admin
            ? 'You can use all card styles and stream at 1440p.'
            : 'You keep the card styles from the shop launch and 1440p streaming.',
      ),
    };
    return SettingsSection('Your shop access', [
      ListTile(
        leading: Icon(icon, color: accent),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text(line),
      ),
      // Apple asks for a way to get back what was bought with your Apple ID (a new phone, another account...).
      if (_native(shop))
        ListTile(
          leading: const Icon(Icons.restore_rounded),
          title: const Text('Restore purchases'),
          onTap: () async {
            try {
              await MobileStore.restore();
              if (mounted) showMessage(context, 'Your purchases are being restored.');
            } catch (e) {
              if (mounted) showError(context, e);
            }
          },
        ),
    ]);
  }

  Widget _adminTools(ShopInfo shop) {
    final api = AppScope.of(context).api;
    return SettingsSection('Admin · shop preview', [
      Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('See it as', style: TextStyle(color: mutedText, fontSize: 12, fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            SegmentedButton<String>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: 'me', label: Text('Me')),
                ButtonSegment(value: 'trial', label: Text('New, in trial')),
                ButtonSegment(value: 'expired', label: Text('Trial over')),
              ],
              selected: {shop.preview ?? 'me'},
              onSelectionChanged: busy ? null : (s) => _do(() => api.previewShopAs(s.first)),
            ),
            if (shop.test) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: busy ? null : () => _do(api.testResetShop, done: 'Test purchases and claims forgotten.'),
                    child: const Text('Forget my test purchases'),
                  ),
                  if (shop.supporterUntil != null)
                    OutlinedButton(
                      onPressed: busy ? null : () => _do(api.testEndSupporter, done: 'Test Supporter ended.'),
                      child: const Text('End test Supporter'),
                    ),
                  if (shop.memberUntil != null && shop.memberUntil!.year < 2100)
                    OutlinedButton(
                      onPressed: busy ? null : () => _do(api.testEndMembership, done: 'Test Streamer ended.'),
                      child: const Text('End test Streamer'),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              const Text('Test purchases and resets leave real purchases and gifts unchanged.', style: TextStyle(color: mutedText, fontSize: 12)),
            ],
          ],
        ),
      ),
    ]);
  }

  /// A small link: a page of the site ([to] starting with /) or a full address.
  Widget _link(String label, String to) => InkWell(
    onTap: () {
      final url = to.startsWith('/') ? AppScope.of(context).api.baseUrl.replaceAll(RegExp(r'/$'), '') + to : to;
      unawaited(launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication));
    },
    child: Text(label, style: TextStyle(color: accent, fontSize: 12, decoration: TextDecoration.underline)),
  );

  static const _banner = Color(0xFF3A4A7A);

  Widget _sample(String id) => IgnorePointer(
    child: CardStyleSample(style: cardStyleOf(id), banner: _banner, selected: false, onTap: () {}),
  );

  /// A style with a button under it ([label]; [onTap] null: shown as done).
  Widget _item(String id, String label, VoidCallback? onTap, {String? note}) => SizedBox(
    width: 96,
    child: Column(
      children: [
        _sample(id),
        if (note != null) Text(note, style: const TextStyle(color: mutedText, fontSize: 11)),
        const SizedBox(height: 4),
        SizedBox(
          height: 30,
          child: onTap == null
              ? Center(child: Text(label, style: const TextStyle(color: mutedText, fontSize: 12)))
              : FilledButton.tonal(
                  style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 10)),
                  onPressed: onTap,
                  child: Text(label, style: const TextStyle(fontSize: 12)),
                ),
        ),
      ],
    ),
  );

  /// A season's heading: 'Winter cards · free to claim until 31 Jan'.
  static String _seasonTitle(String? name, DateTime? until) => until == null
      ? '$name cards · free to claim'
      : '$name cards · free to claim until ${_date(until.subtract(const Duration(minutes: 1)))}';

  /// 'Styles · €0.99 each' while every style costs the same.
  static String _stylesTitle(ShopInfo shop, List<ShopStyle> paid) =>
      paid.every((s) => s.price == shop.stylePrice) ? 'Styles · ${euros(shop.stylePrice)} each' : 'Styles';

  static String _date(DateTime at) {
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${at.day} ${months[at.month - 1]}';
  }

  /// 'until 3 Jan', or 'with no end' for a membership an admin gave for good (shop.mjs GIFT_FOREVER).
  static String _until(DateTime at) => at.year >= 2100 ? 'with no end' : 'until ${_date(at)}';

  static String _left(DateTime until) {
    final left = until.difference(DateTime.now());
    if (left.inDays >= 1) return '${left.inDays} day${left.inDays == 1 ? '' : 's'}';
    if (left.inHours >= 1) return '${left.inHours} hour${left.inHours == 1 ? '' : 's'}';
    return 'less than an hour';
  }
}

/// Open the hosted page from a direct click so browsers allow the new tab.
class ShopCheckoutPage extends StatefulWidget {
  const ShopCheckoutPage({
    super.key,
    required this.shop,
    required this.what,
    required this.perks,
    required this.styles,
    required this.price,
    required this.prepare,
    required this.open,
  });

  final ShopInfo shop;
  final String what;
  final List<String> perks;
  final List<String> styles;
  final int price;
  final Future<Uri> Function(bool paypal) prepare;
  final Future<bool> Function(Uri url) open;

  @override
  State<ShopCheckoutPage> createState() => _ShopCheckoutPageState();
}

class _ShopCheckoutPageState extends State<ShopCheckoutPage> {
  bool? paypal;
  bool busy = false;
  Uri? url;
  String? error;

  @override
  void initState() {
    super.initState();
    if (widget.shop.paypal != widget.shop.stripe) unawaited(_choose(widget.shop.paypal));
  }

  Future<void> _choose(bool usePaypal) async {
    if (busy) return;
    setState(() {
      paypal = usePaypal;
      busy = true;
      url = null;
      error = null;
    });
    try {
      final result = await widget.prepare(usePaypal);
      if (mounted) setState(() => url = result);
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _open() async {
    if (busy || url == null) return;
    setState(() => busy = true);
    try {
      final ok = await widget.open(url!);
      if (!mounted) return;
      if (ok) {
        Navigator.pop(context, true);
      } else {
        setState(() => error = 'Allow pop-ups to open checkout, then try again.');
      }
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget _method({required bool usePaypal, required IconData icon, required String title, required String detail}) {
    final selected = paypal == usePaypal;
    final tint = selected ? accent : mutedText;
    final radius = BorderRadius.circular(14);
    return Semantics(
      checked: selected,
      inMutuallyExclusiveGroup: true,
      child: Material(
        color: selected ? accent.withValues(alpha: .08) : panelColor,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: selected ? accent : Colors.white12, width: 1.5),
        ),
        child: InkWell(
          borderRadius: radius,
          onTap: busy || selected ? null : () => _choose(usePaypal),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                Icon(icon, color: tint),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 3),
                      Text(detail, style: const TextStyle(color: mutedText, fontSize: 13)),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(selected ? Icons.radio_button_checked : Icons.radio_button_unchecked, color: tint, size: 20),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _summary() {
    final styles = widget.styles;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: lineColor),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color.alphaBlend(accent.withValues(alpha: .09), surfaceColor), surfaceColor],
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Order summary',
            style: TextStyle(color: mutedText, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 14),
          Text(widget.what, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text(
            styles.isEmpty
                ? '30 days · No automatic renewal'
                : styles.length == 1
                ? 'Profile card style · Yours to keep'
                : '${styles.length} profile card styles · Yours to keep',
            style: const TextStyle(color: mutedText),
          ),
          const SizedBox(height: 18),
          if (styles.isEmpty)
            for (final perk in widget.perks)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    Icon(Icons.check_rounded, size: 18, color: accent),
                    const SizedBox(width: 8),
                    Expanded(child: Text(perk)),
                  ],
                ),
              )
          else
            Wrap(
              spacing: 10,
              runSpacing: 12,
              children: [
                for (final id in styles)
                  ExcludeFocus(
                    child: IgnorePointer(
                      child: CardStyleSample(
                        style: cardStyleOf(id),
                        banner: _ShopScreenState._banner,
                        selected: false,
                        still: true,
                        onTap: () {},
                      ),
                    ),
                  ),
              ],
            ),
          const Divider(height: 36),
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              children: [
                const Text('Total', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                Text(euros(widget.price), style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700)),
              ],
            ),
          ),
          const Text('One-time payment', style: TextStyle(color: mutedText, fontSize: 13)),
        ],
      ),
    );
  }

  Widget _payment() {
    final shop = widget.shop;
    final provider = paypal == true ? 'PayPal' : 'Stripe';
    final sandbox = paypal == true ? shop.paypalTest : shop.stripeTest;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('Payment method', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
        const SizedBox(height: 16),
        if (shop.stripe)
          _method(
            usePaypal: false,
            icon: Icons.credit_card_rounded,
            title: 'Card via Stripe',
            detail: 'Apple Pay and Link where available',
          ),
        if (shop.stripe && shop.paypal) const SizedBox(height: 10),
        if (shop.paypal)
          _method(usePaypal: true, icon: Icons.paypal, title: 'PayPal', detail: 'Pay with your PayPal account'),
        const SizedBox(height: 20),
        if (paypal != null && sandbox)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text('$provider test mode. No money will be taken.', style: TextStyle(color: accent)),
          ),
        if (error != null)
          Semantics(
            liveRegion: true,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ),
          ),
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
          onPressed: busy || paypal == null
              ? null
              : url == null
              ? () => _choose(paypal!)
              : _open,
          child: busy
              ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : Text(
                  paypal == null
                      ? 'Select a payment method'
                      : url == null
                      ? 'Try again'
                      : 'Continue to $provider',
                ),
        ),
        const SizedBox(height: 14),
        const Row(
          children: [
            Icon(Icons.lock_outline_rounded, color: mutedText, size: 16),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'Finish payment securely in your browser, then return to Destinova.',
                style: TextStyle(color: mutedText, fontSize: 13),
              ),
            ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Checkout')),
    body: SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1024),
            child: LayoutBuilder(
              builder: (context, box) {
                if (box.maxWidth >= 760) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(flex: box.maxWidth >= 980 ? 11 : 9, child: _summary()),
                      const SizedBox(width: 36),
                      Expanded(flex: 9, child: _payment()),
                    ],
                  );
                }
                return ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 480),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [_summary(), const SizedBox(height: 24), _payment()],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    ),
  );
}
