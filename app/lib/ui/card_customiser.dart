// The Customise menu for your profile card (Settings > Profile): pick its colours, then a frame, then an effect, with
// the card shown as it will look. Each step lists its choices in a few named sections (CardParts.colourGroups...), not
// one long grid. Nothing is saved until Save.
import 'package:material_ui/material_ui.dart';

import '../api.dart' show ShopInfo;
import '../card_access.dart';
import '../main.dart' show AppScope;
import 'beta_cards_view.dart' show BetaCardsBanner;
import 'card_styles.dart';
import 'role_name.dart' show rolePresets;
import 'server_settings.dart' show GradientEnd, GradientSwatch;
import 'shop_view.dart' show openShop, shopAllows, shopAllowsEffect;
import 'theme.dart';

/// Opens the menu on the card saved as [start]; the name to save it by (null for the plain card) once Save is
/// pressed, or [start] when it's closed some other way or nothing was changed.
Future<String?> customiseCard(BuildContext context, {required String? start, required Color banner, bool keepScene = false}) async {
  // A colour or frame the menu no longer lists opens on the listed one that looks the same.
  final listed = CardParts.of(start).listed;
  final saved = await showAppDialog<(String?,)>(
    context: context,
    builder: (_) => _CardCustomiser(start: listed, banner: banner, shopContext: context, keepScene: keepScene),
  );
  return saved == null || saved.$1 == listed.id ? start : saved.$1;
}

class _CardCustomiser extends StatefulWidget {
  const _CardCustomiser({required this.start, required this.banner, required this.shopContext, required this.keepScene});
  final bool keepScene;
  final CardParts start;
  final Color banner;

  /// Where the shop opens from (the page the menu was opened on), when a locked card is picked.
  final BuildContext shopContext;

  @override
  State<_CardCustomiser> createState() => _CardCustomiserState();
}

class _CardCustomiserState extends State<_CardCustomiser> {
  late var parts = widget.start;

  /// Which step is open: 0 colours, 1 frame, 2 effect, 3 full cards (only when there are any). A full card saved
  /// before opens on its own step.
  late var step = _newStyles.any((b) => b.$2.any((s) => s.id == widget.start.id && !widget.start.custom)) ? 3 : 0;

  /// What a colour, frame or effect is picked onto: a full card is a whole design, never part of a mix (the server
  /// refuses one made from it), so picking a part after one starts from the plain card.
  CardParts get _base => !parts.custom && upcomingCardBatches.values.any((b) => b.any((s) => s.id == parts.colours))
      ? const CardParts()
      : parts;

  /// The steps: the full cards (whole designs from batches not in the menu's groups) come last, after the parts.
  List<String> get _steps => ['Colours', 'Frame', 'Effect', if (_newStyles.isNotEmpty) 'Full cards'];

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    // On a phone the four buttons don't fit side by side in the dialog's own action bar, which then stacks them and
    // pushes the choices off the bottom: they're one row of their own here, more compact on a narrow screen.
    final narrow = width < 520;
    return AlertDialog(
      title: const Text('Customise your card'),
      contentPadding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
      content: SizedBox(
        width: (width - 96).clamp(240, 520).toDouble(),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: SizedBox(
                height: MediaQuery.sizeOf(context).height < 720 ? 90 : 140,
                child: FittedBox(
                  child: _Preview(style: parts.style, banner: widget.banner, keepScene: widget.keepScene),
                ),
              ),
            ),
            // Beta testers: their free cards (closes the menu and opens the page; nothing for anyone else).
            BetaCardsBanner(onOpen: () => Navigator.pop(context), padding: const EdgeInsets.only(top: 12)),
            const SizedBox(height: 14),
            SegmentedButton<int>(
              showSelectedIcon: false,
              segments: [
                for (final (i, name) in _steps.indexed)
                  ButtonSegment(
                    value: i,
                    label: Text(narrow ? name : '${i + 1}. $name', overflow: TextOverflow.ellipsis),
                  ),
              ],
              selected: {step},
              onSelectionChanged: (s) => setState(() => step = s.first),
            ),
            const SizedBox(height: 12),
            _palette(),
            Flexible(
              child: LayoutBuilder(
                builder: (context, box) => CustomScrollView(
                  key: ValueKey(step),
                  shrinkWrap: true,
                  // Or it could be pulled up and down also when everything fits.
                  physics: const ScrollPhysics(),
                  slivers: [
                    ...switch (step) {
                      0 => _colours(box.maxWidth),
                      1 => _frames(box.maxWidth),
                      2 => _effects(box.maxWidth),
                      _ => _fullCards(box.maxWidth),
                    },
                    const SliverToBoxAdapter(child: SizedBox(height: 2)),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            _buttons(narrow),
          ],
        ),
      ),
    );
  }

  /// Cancel on the left; Back, Next and Save (or the shop, for a locked part) on the right, always in one row.
  Widget _buttons(bool narrow) {
    final compact = narrow
        ? const ButtonStyle(
            visualDensity: VisualDensity.compact,
            padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 10)),
          )
        : null;
    final right = [
      if (step > 0)
        narrow
            ? IconButton(
                tooltip: 'Back',
                visualDensity: VisualDensity.compact,
                onPressed: () => setState(() => step--),
                icon: const Icon(Icons.arrow_back_rounded),
              )
            : TextButton(onPressed: () => setState(() => step--), child: const Text('Back')),
      if (step < _steps.length - 1) ...[
        const SizedBox(width: 6),
        OutlinedButton(style: compact, onPressed: () => setState(() => step++), child: const Text('Next')),
      ],
      const SizedBox(width: 6),
      // A locked part (see the shop) can be tried here, but not saved.
      if (shopAllows(_shop, parts.id))
        FilledButton(style: compact, onPressed: () => Navigator.pop(context, (parts.id,)), child: const Text('Save'))
      else
        FilledButton.icon(
          style: compact,
          onPressed: () {
            Navigator.pop(context);
            openShop(widget.shopContext);
          },
          icon: const Icon(Icons.lock_outline_rounded, size: 18),
          label: Text(narrow ? 'Shop' : 'Get it in the shop'),
        ),
    ];
    return Row(
      children: [
        TextButton(style: compact, onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        const SizedBox(width: 4),
        // Shrinks rather than overflowing on the narrowest phones (or with large text).
        Expanded(
          child: Align(
            alignment: Alignment.centerRight,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(mainAxisSize: MainAxisSize.min, children: right),
            ),
          ),
        ),
      ],
    );
  }

  /// The shop as it stands for you; null when it doesn't show for you (nothing is locked).
  ShopInfo? get _shop => AppScope.of(context).shop;

  /// Styles of batches that aren't out yet that you may pick, per batch: the ones the owner made available (every one,
  /// for the owners and admins). Each is picked whole (its colours, frame and effect).
  List<(String, List<CardStyle>)> get _newStyles => [
    for (final MapEntry(:key, :value) in upcomingCardBatches.entries)
      if ([
            for (final s in value)
              if (cardStyleShown(s.id)) s,
          ]
          case final shown when shown.isNotEmpty)
        (key, shown),
  ];

  /// A choice as a small card: [style] is the card with it picked; [locked]: only in the shop for you.
  Widget _option(String label, CardStyle style, bool selected, VoidCallback onTap, {bool locked = false}) {
    // Show just the part being compared. The full combination plays above.
    final sample = CardStyleSample(
      still: true,
      style: style,
      label: label,
      banner: widget.banner,
      selected: selected,
      onTap: onTap,
    );
    if (!locked) return sample;
    return Stack(
      children: [
        sample,
        const Positioned(
          top: 4,
          right: 4,
          child: DecoratedBox(
            decoration: BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
            child: Padding(
              padding: EdgeInsets.all(3),
              child: Icon(Icons.lock_rounded, size: 12, color: Colors.white),
            ),
          ),
        ),
      ],
    );
  }

  static const _heading = TextStyle(color: mutedText, fontSize: 12, fontWeight: FontWeight.w600, letterSpacing: .4);

  /// The step's choices as slivers [width] wide, a headed grid for each of its sections; [under] goes below the first
  /// one. Of the choices, only the rows on screen are made, and made again when one is picked.
  List<Widget> _sections(double width, List<(String, List<Widget>)> sections, {Widget? under, int underAt = 0}) => [
    for (final (i, (title, options)) in sections.indexed) ...[
      // Keyed: [under] comes and goes between them.
      SliverToBoxAdapter(
        key: ValueKey('heading $i'),
        child: Padding(
          padding: EdgeInsets.only(top: i > 0 ? 8 : 0, bottom: 8),
          child: Text(title.toUpperCase(), style: _heading),
        ),
      ),
      SliverList.list(
        key: ValueKey('options $i'),
        children: cardRows(options, width: width, tile: 92, spacing: 8, runSpacing: 10),
      ),
      if (i == underAt && under != null)
        SliverToBoxAdapter(
          key: const ValueKey('under'),
          child: Padding(padding: const EdgeInsets.fromLTRB(0, 4, 0, 10), child: under),
        ),
    ],
  ];

  // Keep the controls next to the live preview, even for designs selected
  // near the bottom of the scrolling list.
  Widget _palette() {
    final variants = step == 1 ? CardParts.frameVariants(parts.frameFamily) : const <String>[];
    final effect = step == 2 && parts.decor.defaultTint != null;
    if (!effect && (step != 1 || variants.isEmpty)) return const SizedBox.shrink();
    final selected = parts.tint ?? parts.decor.defaultTint;
    final frames = [for (final id in variants) CardParts.frames.firstWhere((s) => s.id == id)];
    final name = effect
        ? parts.decor.label
        : switch (parts.frameFamily) {
            'darkedge' => 'Dark flames',
            'copper' => 'Polished',
            _ => 'Soft glow',
          };
    return Column(
      children: [
        Text('$name colour', style: _heading),
        const SizedBox(height: 4),
        Wrap(
          alignment: WrapAlignment.center,
          children: [
            if (effect)
              for (final tint in CardTint.values)
                _swatch(
                  tint.label,
                  [parts.decor == CardDecor.darkflame ? tint.flame : tint.color],
                  selected == tint,
                  () => setState(() => parts = _base.copyWith(tint: tint)),
                )
            else
              for (final (i, frame) in frames.indexed)
                _swatch(
                  parts.frameFamily == 'copper' ? frame.name : CardTint.values[i].label,
                  frame.frame!,
                  parts.frame == frame.id,
                  () => setState(() => parts = _base.copyWith(frame: frame.id)),
                ),
          ],
        ),
        const SizedBox(height: 8),
      ],
    );
  }

  Widget _swatch(String label, List<Color> colors, bool selected, VoidCallback onTap) {
    final ink = colors.first.computeLuminance() > .36 ? Colors.black : Colors.white;
    return Semantics(
      selected: selected,
      button: true,
      label: label,
      child: Tooltip(
        message: label,
        excludeFromSemantics: true,
        child: InkResponse(
          onTap: onTap,
          radius: 20,
          child: Container(
            width: 40,
            height: 40,
            padding: const EdgeInsets.all(4),
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: selected ? accent : Colors.transparent, width: 2),
              ),
              child: Container(
                margin: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: colors.first,
                  gradient: colors.length < 2
                      ? null
                      : LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: colors),
                ),
                child: selected ? Icon(Icons.check_rounded, size: 17, color: ink) : null,
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _colours(double width) {
    final g = parts.gradient ?? defaultCardGradient;
    void gradient(int top, int bottom) =>
        setState(() => parts = _base.copyWith(colours: CardParts.customColours, gradient: (top, bottom)));
    return _sections(
      width,
      [
        for (final (title, picks) in CardParts.colourGroups)
          (
            title,
            [
              for (final c in picks)
                if (c.id == CardParts.customColours)
                  _option(c.name, CardParts(colours: c.id, gradient: g).style, parts.custom, () => gradient(g.$1, g.$2))
                else if (cardStyleShown(c.id))
                  _option(
                    c.name,
                    CardParts(colours: c.id, gradient: g).style,
                    !parts.custom && parts.colours == c.id,
                    () => setState(() => parts = _base.copyWith(colours: c.id)),
                    locked: !(_shop?.usable(c.id) ?? true),
                  ),
            ],
          ),
      ],
      // Your own gradient's colours, right under the section its sample is in.
      under: !parts.custom
          ? null
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Your gradient',
                  style: TextStyle(color: mutedText, fontSize: 12, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    // White as well: a white card with dark words (the role gradients are all colours).
                    for (final (label, a, b) in [...rolePresets, ('White', 0xFFFFFF, 0xEEF0F4)])
                      GradientSwatch(
                        label: label,
                        color: a,
                        color2: b,
                        selected: g.$1 == a && g.$2 == b,
                        onTap: () => gradient(a, b),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: GradientEnd(label: 'Top', color: g.$1, onPicked: (c) => gradient(c, g.$2)),
                    ),
                    IconButton(
                      tooltip: 'Swap',
                      onPressed: () => gradient(g.$2, g.$1),
                      icon: const Icon(Icons.swap_vert),
                    ),
                    Expanded(
                      child: GradientEnd(label: 'Bottom', color: g.$2, onPicked: (c) => gradient(g.$1, c)),
                    ),
                  ],
                ),
              ],
            ),
    );
  }

  Widget _frameChoice(CardPick pick) {
    final none = pick.id == CardParts.noFrame;
    final selected = none ? parts.frame == null : parts.frameFamily == pick.id;
    final id = selected ? parts.frame : pick.id;
    final next = _base.copyWith(frame: id, noFrame: none);
    return _option(
      pick.name,
      next.copyWith(decor: CardDecor.none).style,
      selected,
      () => setState(() => parts = next),
      locked: !none && !(_shop?.usable(id!) ?? true),
    );
  }

  List<Widget> _frames(double width) => _sections(width, [
    for (final (title, picks) in CardParts.frameGroups)
      (
        title,
        [
          for (final pick in picks)
            if (pick.id == CardParts.noFrame || cardStyleShown(pick.id)) _frameChoice(pick),
        ],
      ),
  ]);

  /// Whole designs, each picked as it is (its colours, frame and effect): one section per batch, numbered, not named
  /// after the batch. The owners and admins see the hidden ones here to test them.
  List<Widget> _fullCards(double width) => _sections(width, [
    for (final (i, (_, styles)) in _newStyles.indexed)
      (
        CardAccess.now.value.all && styles.any((s) => !CardAccess.now.value.added.contains(s.id))
            ? 'Unreleased set ${i + 1} (hidden from others)'
            : _newStyles.length > 1
            ? 'Set ${i + 1}'
            : 'Full cards',
        [
          for (final s in styles)
            _option(
              s.name,
              s,
              !parts.custom && parts.id == s.id,
              () => setState(() => parts = CardParts.of(s.id)),
              locked: !(_shop?.usable(s.id) ?? true),
            ),
        ],
      ),
  ]);

  List<Widget> _effects(double width) => _sections(width, [
    for (final (title, effects) in CardParts.effectGroups)
      (
        title,
        [
          for (final d in effects)
            _option(
              d.label,
              _base.copyWith(noFrame: true, decor: d).style,
              parts.decor == d,
              () => setState(() => parts = _base.copyWith(decor: d)),
              locked: !shopAllowsEffect(_shop, d),
            ),
        ],
      ),
  ]);
}

/// The card as it will look, bigger than the choices.
class _Preview extends StatelessWidget {
  const _Preview({required this.style, required this.banner, required this.keepScene});
  final bool keepScene;
  final CardStyle style;
  final Color banner;

  @override
  Widget build(BuildContext context) => Container(
    width: 240,
    height: 140,
    clipBehavior: Clip.none,
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: Colors.white12),
    ),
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
          CardEffectOver(keepScene: keepScene, child: Container(height: 48, color: banner)),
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
