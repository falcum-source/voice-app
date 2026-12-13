// The Customise menu for your profile card (Settings > Profile): pick its colours, then a frame, then an effect, with
// the card shown as it will look. Each step lists its choices in a few named sections (CardParts.colourGroups...), not
// one long grid. Nothing is saved until Save.
import 'package:material_ui/material_ui.dart';

import '../api.dart' show ShopInfo;
import '../main.dart' show AppScope;
import 'card_styles.dart';
import 'role_name.dart' show rolePresets;
import 'server_settings.dart' show GradientEnd, GradientSwatch;
import 'shop_view.dart' show openShop, shopAllows, shopAllowsEffect;
import 'theme.dart';

/// Opens the menu on the card saved as [start]; the name to save it by (null for the plain card) once Save is
/// pressed, or [start] when it's closed some other way or nothing was changed.
Future<String?> customiseCard(BuildContext context, {required String? start, required Color banner}) async {
  // A colour or frame the menu no longer lists opens on the listed one that looks the same.
  final listed = CardParts.of(start).listed;
  final saved = await showAppDialog<(String?,)>(
    context: context,
    builder: (_) => _CardCustomiser(start: listed, banner: banner, shopContext: context),
  );
  return saved == null || saved.$1 == listed.id ? start : saved.$1;
}

class _CardCustomiser extends StatefulWidget {
  const _CardCustomiser({required this.start, required this.banner, required this.shopContext});
  final CardParts start;
  final Color banner;

  /// Where the shop opens from (the page the menu was opened on), when a locked card is picked.
  final BuildContext shopContext;

  @override
  State<_CardCustomiser> createState() => _CardCustomiserState();
}

class _CardCustomiserState extends State<_CardCustomiser> {
  late var parts = widget.start;

  /// Which step is open: 0 colours, 1 frame, 2 effect.
  var step = 0;

  static const _steps = ['Colours', 'Frame', 'Effect'];

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    return AlertDialog(
      title: const Text('Customise your card'),
      contentPadding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
      content: SizedBox(
        width: (width - 96).clamp(240, 520).toDouble(),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(child: _Preview(style: parts.style, banner: widget.banner)),
            const SizedBox(height: 14),
            SegmentedButton<int>(
              showSelectedIcon: false,
              segments: [
                for (final (i, name) in _steps.indexed)
                  ButtonSegment(value: i, label: Text('${i + 1}. $name', overflow: TextOverflow.ellipsis)),
              ],
              selected: {step},
              onSelectionChanged: (s) => setState(() => step = s.first),
            ),
            const SizedBox(height: 12),
            Flexible(
              child: SingleChildScrollView(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: switch (step) {
                    0 => _colours(),
                    1 => _frames(),
                    _ => _effects(),
                  },
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        if (step > 0) TextButton(onPressed: () => setState(() => step--), child: const Text('Back')),
        if (step < 2) OutlinedButton(onPressed: () => setState(() => step++), child: const Text('Next')),
        // A locked part (see the shop) can be tried here, but not saved.
        if (shopAllows(_shop, parts.id))
          FilledButton(onPressed: () => Navigator.pop(context, (parts.id,)), child: const Text('Save'))
        else
          FilledButton.icon(
            onPressed: () {
              Navigator.pop(context);
              openShop(widget.shopContext);
            },
            icon: const Icon(Icons.lock_outline_rounded, size: 18),
            label: const Text('Get it in the shop'),
          ),
      ],
    );
  }

  /// The shop as it stands for you; null when it doesn't show for you (nothing is locked).
  ShopInfo? get _shop => AppScope.of(context).shop;

  /// A choice as a small card: [style] is the card with it picked; [locked]: only in the shop for you.
  Widget _option(String label, CardStyle style, bool selected, VoidCallback onTap, {bool locked = false}) {
    final sample = CardStyleSample(style: style, label: label, banner: widget.banner, selected: selected, onTap: onTap);
    if (!locked) return sample;
    return Stack(
      children: [
        sample,
        const Positioned(
          top: 4,
          right: 4,
          child: DecoratedBox(
            decoration: BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
            child: Padding(padding: EdgeInsets.all(3), child: Icon(Icons.lock_rounded, size: 12, color: Colors.white)),
          ),
        ),
      ],
    );
  }

  static const _heading = TextStyle(color: mutedText, fontSize: 12, fontWeight: FontWeight.w600, letterSpacing: .4);

  /// The step's choices, a headed grid for each of its sections; [under] goes below the first one.
  Widget _sections(List<(String, List<Widget>)> sections, {Widget? under}) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      for (final (i, (title, options)) in sections.indexed) ...[
        if (i > 0) const SizedBox(height: 18),
        Text(title.toUpperCase(), style: _heading),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 10, children: options),
        if (i == 0 && under != null) under,
      ],
    ],
  );

  Widget _colours() {
    final g = parts.gradient ?? defaultCardGradient;
    void gradient(int top, int bottom) =>
        setState(() => parts = parts.copyWith(colours: CardParts.customColours, gradient: (top, bottom)));
    return _sections(
      [
        for (final (title, picks) in CardParts.colourGroups)
          (
            title,
            [
              for (final c in picks)
                if (c.id == CardParts.customColours)
                  _option(c.name, parts.copyWith(colours: c.id).style, parts.custom, () => gradient(g.$1, g.$2))
                else
                  _option(c.name, parts.copyWith(colours: c.id).style, !parts.custom && parts.colours == c.id,
                      () => setState(() => parts = parts.copyWith(colours: c.id)), locked: !(_shop?.usable(c.id) ?? true)),
            ],
          ),
      ],
      // Your own gradient's colours, right under the section its sample is in.
      under: !parts.custom
          ? null
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 14),
                const Text('Your gradient', style: TextStyle(color: mutedText, fontSize: 12, fontWeight: FontWeight.w600)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    // White as well: a white card with dark words (the role gradients are all colours).
                    for (final (label, a, b) in [...rolePresets, ('White', 0xFFFFFF, 0xEEF0F4)])
                      GradientSwatch(label: label, color: a, color2: b, selected: g.$1 == a && g.$2 == b, onTap: () => gradient(a, b)),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(child: GradientEnd(label: 'Top', color: g.$1, onPicked: (c) => gradient(c, g.$2))),
                    IconButton(tooltip: 'Swap', onPressed: () => gradient(g.$2, g.$1), icon: const Icon(Icons.swap_vert)),
                    Expanded(child: GradientEnd(label: 'Bottom', color: g.$2, onPicked: (c) => gradient(g.$1, c))),
                  ],
                ),
              ],
            ),
    );
  }

  Widget _frames() => _sections([
    for (final (title, picks) in CardParts.frameGroups)
      (
        title,
        [
          for (final f in picks)
            if (f.id == CardParts.noFrame)
              _option(f.name, parts.copyWith(noFrame: true).style, parts.frame == null,
                  () => setState(() => parts = parts.copyWith(noFrame: true)))
            else
              _option(f.name, parts.copyWith(frame: f.id).style, parts.frame == f.id,
                  () => setState(() => parts = parts.copyWith(frame: f.id)), locked: !(_shop?.usable(f.id) ?? true)),
        ],
      ),
  ]);

  Widget _effects() => _sections([
    for (final (title, effects) in CardParts.effectGroups)
      (
        title,
        [
          for (final d in effects)
            _option(d.label, parts.copyWith(decor: d).style, parts.decor == d,
                () => setState(() => parts = parts.copyWith(decor: d)), locked: !shopAllowsEffect(_shop, d)),
        ],
      ),
  ]);
}

/// The card as it will look, bigger than the choices.
class _Preview extends StatelessWidget {
  const _Preview({required this.style, required this.banner});
  final CardStyle style;
  final Color banner;

  @override
  Widget build(BuildContext context) => Container(
    width: 240,
    height: 140,
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), border: Border.all(color: Colors.white12)),
    child: StyledCard(
      // A new card for each effect, so one that plays when the card opens (the die, the reels) plays again.
      key: ValueKey(style.decor),
      style: style,
      banner: banner,
      radius: 12,
      blur: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CardEffectOver(child: Container(height: 48, color: banner)),
          const SizedBox(height: 14),
          for (final w in [.7, .45])
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
              child: FractionallySizedBox(
                alignment: Alignment.centerLeft,
                widthFactor: w,
                child: Container(
                  height: 12,
                  decoration: BoxDecoration(color: style.box(banner), borderRadius: BorderRadius.circular(6)),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}
