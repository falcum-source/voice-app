// Styles people pick for their profile card (Settings > Profile): a background behind the card and, for some, a frame
// around it that glows or slowly turns. Saved by name on the server; a style this app doesn't know shows as Plain.
import 'dart:math';
import 'dart:ui' show ImageFilter;

import 'package:flutter/rendering.dart' show BoxConstraints, PaintingContext, PipelineOwner, RenderBox;
import 'package:material_ui/material_ui.dart';

import 'theme.dart';
import 'window_active.dart';

/// Something drawn over a card, moving: snow falling, a string of lights twinkling along the top, lightning striking,
/// smoke drifting up, flames along the bottom, waves along the bottom, a die that rolls each time the card opens, a slot
/// machine that spins, a royal flush dealt, a roulette wheel spun, bullets shot across the card, or a pixel-art scene
/// (twinkling stars, drifting clouds and a spinning coin; its blocky border is the Pixel frame).
enum CardDecor {
  none,
  snow,
  lights,
  lightning,
  smoke,
  inksmoke,
  voidorb,
  blaze,
  waterdragon,
  firedragon,
  thunderdragon,
  glowpurple,
  glowblue,
  glowpink,
  glowgold,
  glowgreen,
  sadrain,
  darkflame,
  darkflamered,
  darkflamepurple,
  darkflameblue,
  redglare,
  fire,
  water,
  dice,
  slots,
  cards,
  roulette,
  bullets,
  pixels;

  /// Played once each time the card opens (a roll, a spin, a deal), and how long it takes.
  Duration? get opening => switch (this) {
    dice => const Duration(milliseconds: 1500),
    slots => const Duration(milliseconds: 2400),
    cards => const Duration(milliseconds: 1800),
    roulette => const Duration(milliseconds: 3200),
    _ => null,
  };

  /// Drawn behind the card's text instead of over it (flames and waves fill the bottom, where the card has text).
  bool get behind => const {
        fire, water, voidorb, blaze, waterdragon, firedragon, thunderdragon, //
        glowpurple, glowblue, glowpink, glowgold, glowgreen, darkflame, darkflamered, darkflamepurple, darkflameblue,
        redglare,
      }.contains(this);

  /// How many frames its loop has, for an effect that's drawn frame by frame like hand-drawn animation (12 or 8 a
  /// second); null: it moves smoothly. Such a card is only drawn again when its next frame is due, not on every
  /// tick of the clock (the flames were drawn 30 times a second for 12 different pictures).
  int? get steps => switch (this) {
    blaze || lightning || darkflame || darkflamered || darkflamepurple || darkflameblue => 72,
    fire || water || inksmoke => _Frame._frames,
    _ => null,
  };

  /// Where its loop is when the clock is at [clock] (0 to 1): the middle of the frame it's on, for one drawn frame
  /// by frame.
  double timeAt(double clock) {
    final steps = this.steps;
    return steps == null ? clock : (((clock * steps).floor() % steps) + .5) / steps;
  }

  /// The effect whose styles also unlock this one (a hand-drawn take on an effect comes with that effect).
  CardDecor get unlockedBy => this == inksmoke ? smoke : this;

  /// Its name in the Customise menu.
  String get label => switch (this) {
    none => 'None',
    snow => 'Snow',
    lights => 'Fairy lights',
    lightning => 'Lightning',
    smoke => 'Smoke',
    inksmoke => 'Hand-drawn smoke',
    voidorb => 'Purple orb',
    blaze => 'Blazing fire',
    waterdragon => 'Water dragon',
    firedragon => 'Fire dragon',
    thunderdragon => 'Lightning dragon',
    glowpurple => 'Purple glow',
    glowblue => 'Blue glow',
    glowpink => 'Pink glow',
    glowgold => 'Gold glow',
    glowgreen => 'Green glow',
    sadrain => 'Sad rain',
    darkflame => 'Dark flames',
    darkflamered => 'Red dark flames',
    darkflamepurple => 'Purple dark flames',
    darkflameblue => 'Blue dark flames',
    redglare => 'Red glare',
    fire => 'Flames',
    water => 'Waves',
    dice => 'Rolling die',
    slots => 'Slot machine',
    cards => 'Royal flush',
    roulette => 'Roulette',
    bullets => 'Shootout',
    pixels => 'Pixels',
  };
}

/// How a frame is drawn: a plain line in its colours (going round when it turns), or one drawn like an effect.
enum FrameKind {
  /// A line in the frame's colours, glowing or not.
  line,

  /// Pixel art: blocks stepping round the corners with lights running round (the Pixel frame).
  pixel,

  /// A soft glow that breathes, with out-of-focus lights going round and petals drifting off it, like the Glow
  /// effects (its first colour; its last is the light).
  glow,

  /// Tattered black flames licking in from the edge against a haze of its first colour, like the Dark flames.
  darkflame,

  /// A violet edge with sparks streaking round it and pulses running along it, like the Purple orb.
  voidedge,

  /// Hard-edged anime flames in colour bands (its colours, outside in), like Blazing fire and the fire dragon.
  blaze,

  /// Electric arcs jumping along the edge, like the lightning dragon.
  crackle,

  /// Waves running round the edge with foam and bubbles, like the water dragon.
  tide,

  /// A hand-drawn line (its first colour, outlined in its last) that boils from drawing to drawing, like the
  /// hand-drawn smoke.
  ink;

  /// How many drawings its loop has, for one drawn frame by frame like hand-drawn animation (see [CardDecor.steps]);
  /// null: it moves smoothly.
  int? get steps => switch (this) {
    darkflame || blaze || crackle => 72,
    ink => 24,
    _ => null,
  };

  /// Where its loop is when the clock is at [clock] (0 to 1).
  double timeAt(double clock) {
    final steps = this.steps;
    return steps == null ? clock : (((clock * steps).floor() % steps) + .5) / steps;
  }
}

class CardStyle {
  const CardStyle(this.id, this.name, {this.colors, this.frame, this.turning = false, this.glow = false, this.edge = FrameKind.line, this.fromBanner = false, this.decor = CardDecor.none});
  final String id;
  final String name;

  /// The background, top to bottom; null: the app's own panel colour.
  final List<Color>? colors;

  /// A frame round the card in these colours (going round it); null: none.
  final List<Color>? frame;

  /// The frame's colours slowly go round.
  final bool turning;

  /// The frame glows.
  final bool glow;

  /// How the frame is drawn. The Pixel frame: blocks stepping round the corners, [frame]'s first colour with lights in
  /// its last running round it and its second inside.
  final FrameKind edge;

  /// The background is made from the person's banner colour.
  final bool fromBanner;

  /// Drawn over the card.
  final CardDecor decor;

  /// Your own gradient (see [customCardStyle]).
  bool get custom => id == 'custom' || id.startsWith('custom-');

  /// Which sample in the picker this is: 'custom' for any of your own gradients.
  String get kind => custom ? 'custom' : id;

  /// Whether anything on the card moves.
  bool get moving => (turning && frame != null) || decor != CardDecor.none;

  bool get plain => colors == null && !fromBanner && frame == null && decor == CardDecor.none;

  /// The background for someone whose banner is [banner]; null for the app's panel colour. A dark banner colour is
  /// shaded darker so the words on it stay readable; a white one stays white (the card gets dark words, see [light]).
  List<Color>? background(Color banner) => fromBanner
      ? (isLightCardColor(banner)
          ? [banner, Color.lerp(banner, Colors.black, .06)!]
          : [Color.lerp(banner, Colors.black, .45)!, Color.lerp(banner, Colors.black, .82)!])
      : colors;

  /// A white card: its words and icons are dark (see [CardTone]).
  bool light(Color banner) => background(banner)?.every(isLightCardColor) ?? false;

  /// The colour behind the profile picture's ring, where the banner ends.
  Color top(Color banner) => background(banner)?.first ?? panelColor;

  /// The colour of the boxes on the card (about me, member since...): a light grey on a white card.
  Color box(Color banner) => background(banner) == null
      ? railColor
      : Colors.black.withValues(alpha: light(banner) ? .07 : .3);
}

/// White or nearly (light enough that white words on it can't be read): such a card colour isn't shaded darker, and
/// the card gets dark words instead. Pastels (the Yellow accent and lighter) stay below this, so they're shaded as before.
bool isLightCardColor(Color c) => c.computeLuminance() >= .8;

/// The colours of the words on a card: dark on a white card ([StyledCard] gives it to what's on it), else the app's own.
class CardTone extends InheritedWidget {
  const CardTone({super.key, required this.light, required super.child});
  final bool light;

  static bool of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<CardTone>()?.light ?? false;

  /// The words' colour.
  static Color ink(BuildContext context) => of(context) ? lightInk : Colors.white;

  /// Quieter words (labels, hints): [mutedText] on a dark card.
  static Color muted(BuildContext context) => of(context) ? lightMuted : mutedText;

  /// The accent, darkened on a white card so it can be read there.
  static Color accentOf(BuildContext context) => of(context) ? Color.lerp(accent, Colors.black, .5)! : accent;

  static const lightInk = Color(0xFF15171C);
  static const lightMuted = Color(0xFF555B66);

  /// [base] with dark words and icons, for what's on a white card.
  static ThemeData lightTheme(ThemeData base) => base.copyWith(
    textTheme: base.textTheme.apply(bodyColor: lightInk, displayColor: lightInk),
    primaryTextTheme: base.primaryTextTheme.apply(bodyColor: lightInk, displayColor: lightInk),
    iconTheme: base.iconTheme.copyWith(color: lightInk),
    hintColor: lightMuted,
    colorScheme: base.colorScheme.copyWith(onSurface: lightInk, onSurfaceVariant: lightMuted),
    listTileTheme: base.listTileTheme.copyWith(textColor: lightInk, iconColor: lightInk),
    textSelectionTheme: base.textSelectionTheme.copyWith(cursorColor: lightInk),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(foregroundColor: lightInk, side: const BorderSide(color: Colors.black26))
          .merge(base.outlinedButtonTheme.style),
    ),
  );

  @override
  bool updateShouldNotify(CardTone old) => old.light != light;
}

const _rainbow = [
  Color(0xFFFF5F6D),
  Color(0xFFFFC371),
  Color(0xFF7CFFB2),
  Color(0xFF5BC0FF),
  Color(0xFFB57BFF),
  Color(0xFFFF5F6D),
];

/// The ready-made styles. A card is saved by one's id, or as a mix of their parts (see [CardParts]), so none may be
/// taken out or given another id. Their names are from when a style was picked whole; the Customise menu lists each
/// background and frame under a name of its own ([CardParts.colourGroups], [CardParts.frameGroups]).
const cardStyles = [
  CardStyle('plain', 'Plain'),
  CardStyle('banner', 'Banner colour', fromBanner: true),
  CardStyle('midnight', 'Midnight', colors: [Color(0xFF1B2140), Color(0xFF07080F)]),
  CardStyle('sunset', 'Sunset', colors: [Color(0xFF7A2E4A), Color(0xFF2B1236)]),
  CardStyle('ocean', 'Ocean', colors: [Color(0xFF0E4D64), Color(0xFF0A1A2F)]),
  CardStyle('forest', 'Forest', colors: [Color(0xFF1E4D2B), Color(0xFF0B1A10)]),
  // Your own gradient; this one is only its sample before you pick colours.
  CardStyle('custom', 'Custom gradient', colors: [Color(0xFF5A2F78), Color(0xFF1A0E26)]),
  CardStyle('sakura', 'Sakura', colors: [Color(0xFF6E3550), Color(0xFF26141F)], frame: [Color(0xFFFFB7D5), Color(0xFFFFE3EF)]),
  CardStyle(
    'gold',
    'Gold',
    colors: [Color(0xFF2A2210), Color(0xFF0F0C06)],
    frame: [Color(0xFFFFE39A), Color(0xFFB8860B), Color(0xFFFFF4CF), Color(0xFFB8860B), Color(0xFFFFE39A)],
    turning: true,
  ),
  CardStyle(
    'neon',
    'Neon',
    colors: [Color(0xFF12051F), Color(0xFF05020A)],
    frame: [Color(0xFF00F0FF), Color(0xFFFF00E5), Color(0xFF00F0FF)],
    turning: true,
    glow: true,
  ),
  CardStyle('holo', 'Holo', colors: [Color(0xFF1C1A2E), Color(0xFF0C0B14)], frame: _rainbow, turning: true, glow: true),
  CardStyle(
    'ember',
    'Ember',
    colors: [Color(0xFF3A1206), Color(0xFF120503)],
    frame: [Color(0xFFFF4500), Color(0xFFFFB347), Color(0xFFFF4500)],
    turning: true,
    glow: true,
  ),
  CardStyle(
    'christmas',
    'Christmas',
    colors: [Color(0xFF8E1B24), Color(0xFF2A0709)],
    frame: [Color(0xFFFFD36B), Color(0xFFB8860B), Color(0xFFFFF1C4), Color(0xFFB8860B), Color(0xFFFFD36B)],
    turning: true,
    decor: CardDecor.lights,
  ),
  CardStyle(
    'evergreen',
    'Evergreen',
    colors: [Color(0xFF1F5A34), Color(0xFF07160C)],
    frame: [Color(0xFFE53935), Color(0xFFFFD36B), Color(0xFFE53935)],
    turning: true,
    glow: true,
    decor: CardDecor.snow,
  ),
  CardStyle(
    'candy-cane',
    'Candy cane',
    colors: [Color(0xFF3A1016), Color(0xFF12060A)],
    frame: [..._candy, ..._candy, ..._candy, ..._candy, ..._candy, ..._candy, Color(0xFFE8263A)],
    turning: true,
  ),
  CardStyle(
    'gingerbread',
    'Gingerbread',
    colors: [Color(0xFF6B3E1E), Color(0xFF26140A)],
    frame: [Color(0xFFFFFFFF), Color(0xFFF3E6D8), Color(0xFFFFFFFF)],
    decor: CardDecor.lights,
  ),
  CardStyle('snowfall', 'Snowfall', colors: [Color(0xFF233A63), Color(0xFF0A1122)], decor: CardDecor.snow),
  CardStyle(
    'frost',
    'Frost',
    colors: [Color(0xFF3F6E8C), Color(0xFF101E2B)],
    frame: [Color(0xFFBFEFFF), Color(0xFFFFFFFF), Color(0xFF7FCBEA), Color(0xFFFFFFFF), Color(0xFFBFEFFF)],
    turning: true,
    glow: true,
    decor: CardDecor.snow,
  ),
  CardStyle(
    'aurora',
    'Aurora',
    colors: [Color(0xFF0B2A2E), Color(0xFF060A14)],
    frame: [Color(0xFF3DFFB0), Color(0xFF2FC4FF), Color(0xFFA66BFF), Color(0xFF2FC4FF), Color(0xFF3DFFB0)],
    turning: true,
    glow: true,
  ),
  CardStyle(
    'storm',
    'Storm',
    colors: [Color(0xFF2A3050), Color(0xFF0A0C16)],
    frame: [Color(0xFFB9C8FF), Color(0xFF5F6CFF), Color(0xFFFFFFFF), Color(0xFF5F6CFF), Color(0xFFB9C8FF)],
    turning: true,
    glow: true,
    decor: CardDecor.lightning,
  ),
  CardStyle('smoke', 'Smoke', colors: [Color(0xFF3A3A42), Color(0xFF101013)], decor: CardDecor.smoke),
  CardStyle(
    'inferno',
    'Inferno',
    colors: [Color(0xFF4A1606), Color(0xFF140402)],
    frame: [Color(0xFFFF2A00), Color(0xFFFFB000), Color(0xFFFF2A00)],
    turning: true,
    glow: true,
    decor: CardDecor.fire,
  ),
  CardStyle('waves', 'Waves', colors: [Color(0xFF125C7C), Color(0xFF061628)], decor: CardDecor.water),
  CardStyle(
    'dice',
    'Lucky dice',
    colors: [Color(0xFF1E5A34), Color(0xFF0A1E12)],
    frame: [Color(0xFFFFFFFF), Color(0xFFE8E8E8), Color(0xFFFFFFFF)],
    decor: CardDecor.dice,
  ),
  CardStyle(
    'jackpot',
    'Jackpot',
    colors: [Color(0xFF5A0E1A), Color(0xFF16040A)],
    frame: [Color(0xFFFFE39A), Color(0xFFB8860B), Color(0xFFFFF4CF), Color(0xFFB8860B), Color(0xFFFFE39A)],
    turning: true,
    glow: true,
    decor: CardDecor.slots,
  ),
  CardStyle(
    'royal-flush',
    'Royal flush',
    colors: [Color(0xFF0F5A32), Color(0xFF04200F)],
    frame: [Color(0xFFFFE39A), Color(0xFFB8860B), Color(0xFFFFE39A)],
    decor: CardDecor.cards,
  ),
  CardStyle(
    'roulette',
    'Roulette',
    colors: [Color(0xFF2E0B12), Color(0xFF09070A)],
    frame: [..._roulette, ..._roulette, ..._roulette, ..._roulette, ..._roulette, ..._roulette, Color(0xFFC8202F)],
    turning: true,
    decor: CardDecor.roulette,
  ),
  CardStyle('shootout', 'Shootout', colors: [Color(0xFF4A3420), Color(0xFF150D06)], decor: CardDecor.bullets),
  CardStyle(
    'pixel',
    'Pixel',
    colors: [Color(0xFF2E1F66), Color(0xFF0D0A26)],
    frame: [Color(0xFFFF4FA3), Color(0xFF8A5CFF), Color(0xFFFFE066)],
    turning: true,
    edge: FrameKind.pixel,
    decor: CardDecor.pixels,
  ),
  // Frames that go with the newer effects (glows, dark flames, the orb, blazing fire, the dragons, hand-drawn smoke).
  // Only picked as a frame in the Customise menu; they have no background of their own.
  CardStyle('glowedge-purple', 'Purple glow frame', frame: [Color(0xFFB57BFF), Color(0xFFF0E2FF)], turning: true, edge: FrameKind.glow),
  CardStyle('glowedge-blue', 'Blue glow frame', frame: [Color(0xFF5AA8FF), Color(0xFFDDEEFF)], turning: true, edge: FrameKind.glow),
  CardStyle('glowedge-pink', 'Pink glow frame', frame: [Color(0xFFFF6FC8), Color(0xFFFFE0F3)], turning: true, edge: FrameKind.glow),
  CardStyle('glowedge-gold', 'Gold glow frame', frame: [Color(0xFFFFC94A), Color(0xFFFFF3D2)], turning: true, edge: FrameKind.glow),
  CardStyle('glowedge-green', 'Green glow frame', frame: [Color(0xFF5CF0A0), Color(0xFFDDFFEC)], turning: true, edge: FrameKind.glow),
  CardStyle('darkedge', 'Dark flame frame', frame: [Color(0xFFEDE8DE)], turning: true, edge: FrameKind.darkflame),
  CardStyle('darkedge-red', 'Red dark flame frame', frame: [Color(0xFFFF3030)], turning: true, edge: FrameKind.darkflame),
  CardStyle('darkedge-purple', 'Purple dark flame frame', frame: [Color(0xFFA54CFF)], turning: true, edge: FrameKind.darkflame),
  CardStyle('darkedge-blue', 'Blue dark flame frame', frame: [Color(0xFF3D8CFF)], turning: true, edge: FrameKind.darkflame),
  CardStyle(
    'voidedge',
    'Void frame',
    frame: [Color(0xFF8A2BE2), Color(0xFFD9A6FF), Color(0xFFFBF2FF)],
    turning: true,
    edge: FrameKind.voidedge,
  ),
  CardStyle(
    'blazeedge',
    'Blazing frame',
    frame: [Color(0xFFD7193A), Color(0xFFFF6A1A), Color(0xFFFFC93A), Color(0xFFFFF6D8)],
    turning: true,
    edge: FrameKind.blaze,
  ),
  CardStyle(
    'crackleedge',
    'Lightning frame',
    frame: [Color(0xFF4A5CFF), Color(0xFFB9C8FF), Color(0xFFFFFFFF)],
    turning: true,
    edge: FrameKind.crackle,
  ),
  CardStyle(
    'tideedge',
    'Water frame',
    frame: [Color(0xFF1C6FD1), Color(0xFF3FD0E0), Color(0xFFEFFFFF)],
    turning: true,
    edge: FrameKind.tide,
  ),
  CardStyle('inkedge', 'Ink frame', frame: [Color(0xFFF4EBDD), Color(0xFF16101E)], turning: true, edge: FrameKind.ink),
];

const _roulette = [Color(0xFFC8202F), Color(0xFFC8202F), Color(0xFF16161A), Color(0xFF16161A)];

const _candy = [Color(0xFFE8263A), Color(0xFFE8263A), Color(0xFFFFFFFF), Color(0xFFFFFFFF)];

/// The style called [id]; Plain for none or one this app doesn't know.
CardStyle cardStyleOf(String? id) {
  if (id != null && id.startsWith('mix_')) return CardParts.of(id).style;
  final picked = customCardColors(id);
  if (picked != null) return customCardStyle(picked.$1, picked.$2);
  return cardStyles.firstWhere((s) => s.id == id, orElse: () => cardStyles.first);
}

/// The gradient a custom card starts with: the first of the role gradients (Sunset).
const defaultCardGradient = (0xFF5F6D, 0xFFC371);

/// Your own gradient behind the card, top colour to bottom (RGB, as roles' colours are), shaded darker so the words
/// on it stay readable, frosted like the other styles. Saved by name as `custom-rrggbb-rrggbb`, so the server keeps it
/// like any other style, and an app from before this shows it as Plain.
CardStyle customCardStyle(int top, int bottom) {
  String hex(int c) => (c & 0xFFFFFF).toRadixString(16).padLeft(6, '0');
  Color rgb(int c) => Color(0xFF000000 | c);
  return CardStyle(
    'custom-${hex(top)}-${hex(bottom)}',
    'Custom gradient',
    // Both white (or nearly): left as they are, a white card with dark words (see [CardStyle.light]).
    colors: isLightCardColor(rgb(top)) && isLightCardColor(rgb(bottom))
        ? [rgb(top), rgb(bottom)]
        : [Color.lerp(rgb(top), Colors.black, .4)!, Color.lerp(rgb(bottom), Colors.black, .72)!],
  );
}

/// The two colours of a custom style's name (top, bottom); null for any other style.
(int, int)? customCardColors(String? id) {
  final m = RegExp(r'^custom-([0-9a-f]{6})-([0-9a-f]{6})$').firstMatch(id ?? '');
  return m == null ? null : (int.parse(m[1]!, radix: 16), int.parse(m[2]!, radix: 16));
}

/// A background or a frame to pick in the Customise menu: the ready-made style it's taken from ([id]) and what it's
/// called there, after what it looks like and not the style it came with (the Christmas style's frame is plain gold).
class CardPick {
  const CardPick(this.id, this.name);
  final String id;
  final String name;
}

/// A card put together in the Customise menu: its colours (any style's background, or your own gradient), a frame
/// (any style's, or none) and an effect, each picked on its own.
///
/// Saved as the style it matches when it's one of the ready-made ones (or `custom-rrggbb-rrggbb` for a gradient on its
/// own), so apps from before this still show it; otherwise as `mix_<colours>_<frame>_<effect>`, which those apps show
/// as Plain.
class CardParts {
  const CardParts({this.colours = 'plain', this.gradient, this.frame, this.decor = CardDecor.none});

  /// The id of the style whose background the card has; [customColours] for [gradient].
  final String colours;

  /// Your own gradient (top, bottom; RGB), kept while other colours are picked so it comes back as it was.
  final (int, int)? gradient;

  /// The id of the style whose frame the card has; null for none.
  final String? frame;

  final CardDecor decor;

  static const customColours = 'custom';

  /// In [frameGroups], the choice of no frame.
  static const noFrame = 'none';

  /// The styles whose backgrounds a card can have (Plain first), and those whose frames it can. The menu lists only
  /// some of them ([colourGroups], [frameGroups]): the rest look the same as one that's listed.
  /// A style that's only a frame (no background of its own: [colors] null, not Plain) isn't a background.
  static final backgrounds = [
    for (final s in cardStyles)
      if (!s.custom && !(s.colors == null && !s.fromBanner && s.frame != null)) s,
  ];
  static final frames = [for (final s in cardStyles) if (s.frame != null) s];

  /// The Colours step of the menu, section by section.
  static const colourGroups = [
    ('Basic', [CardPick('plain', 'Plain'), CardPick('banner', 'Banner colour'), CardPick(customColours, 'Custom gradient')]),
    (
      'Blue',
      [
        CardPick('midnight', 'Midnight'),
        CardPick('snowfall', 'Blue'),
        CardPick('frost', 'Ice blue'),
        CardPick('ocean', 'Ocean'),
        CardPick('aurora', 'Deep teal'),
      ],
    ),
    (
      'Red and purple',
      [
        CardPick('christmas', 'Red'),
        CardPick('jackpot', 'Wine'),
        CardPick('ember', 'Ember'),
        CardPick('sunset', 'Sunset'),
        CardPick('pixel', 'Indigo'),
      ],
    ),
    (
      'Earthy and dark',
      [
        CardPick('forest', 'Forest'),
        CardPick('gingerbread', 'Caramel'),
        CardPick('gold', 'Bronze'),
        CardPick('smoke', 'Graphite'),
        CardPick('neon', 'Black'),
      ],
    ),
  ];

  /// The Frame step of the menu, section by section.
  static const frameGroups = [
    ('Simple', [CardPick(noFrame, 'No frame'), CardPick('gingerbread', 'White'), CardPick('sakura', 'Pink'), CardPick('gold', 'Gold')]),
    (
      'Glowing',
      [
        CardPick('jackpot', 'Gold glow'),
        CardPick('neon', 'Neon'),
        CardPick('holo', 'Rainbow'),
        CardPick('ember', 'Fire'),
        CardPick('frost', 'Ice'),
        CardPick('aurora', 'Aurora'),
      ],
    ),
    ('Patterned', [CardPick('candy-cane', 'Candy cane'), CardPick('roulette', 'Red and black'), CardPick('pixel', 'Pixel')]),
    (
      'Soft glow',
      [
        CardPick('glowedge-purple', 'Soft purple'),
        CardPick('glowedge-blue', 'Soft blue'),
        CardPick('glowedge-pink', 'Soft pink'),
        CardPick('glowedge-gold', 'Soft gold'),
        CardPick('glowedge-green', 'Soft green'),
      ],
    ),
    (
      'Dark flames',
      [
        CardPick('darkedge', 'Dark flames'),
        CardPick('darkedge-red', 'Red flames'),
        CardPick('darkedge-purple', 'Purple flames'),
        CardPick('darkedge-blue', 'Blue flames'),
      ],
    ),
    (
      'Elements',
      [
        CardPick('voidedge', 'Void'),
        CardPick('blazeedge', 'Blazing fire'),
        CardPick('crackleedge', 'Lightning'),
        CardPick('tideedge', 'Water'),
      ],
    ),
    ('Hand-drawn', [CardPick('inkedge', 'Ink')]),
  ];

  /// The Effect step of the menu, section by section.
  static const effectGroups = [
    ('Nature', [CardDecor.none, CardDecor.snow, CardDecor.lightning, CardDecor.smoke, CardDecor.fire, CardDecor.water]),
    ('Hand-drawn', [CardDecor.inksmoke]),
    ('Energy', [CardDecor.voidorb, CardDecor.blaze]),
    ('Dragons', [CardDecor.waterdragon, CardDecor.firedragon, CardDecor.thunderdragon]),
    ('Glow', [CardDecor.glowpurple, CardDecor.glowblue, CardDecor.glowpink, CardDecor.glowgold, CardDecor.glowgreen]),
    ('Dark flames', [CardDecor.darkflame, CardDecor.darkflamered, CardDecor.darkflamepurple, CardDecor.darkflameblue]),
    ('Mood', [CardDecor.sadrain, CardDecor.redglare]),
    (
      'Fun and games',
      [CardDecor.lights, CardDecor.dice, CardDecor.slots, CardDecor.cards, CardDecor.roulette, CardDecor.bullets, CardDecor.pixels],
    ),
  ];

  /// The backgrounds and the frames the menu leaves out, each with the listed one that looks the same.
  static const _sameColours = {
    'evergreen': 'forest',
    'dice': 'forest',
    'royal-flush': 'forest',
    'storm': 'midnight',
    'holo': 'neon',
    'waves': 'ocean',
    'sakura': 'sunset',
    'inferno': 'ember',
    'candy-cane': 'ember',
    'roulette': 'ember',
    'shootout': 'gold',
  };
  static const _sameFrames = {
    'christmas': 'gold',
    'royal-flush': 'gold',
    'inferno': 'ember',
    'evergreen': 'ember',
    'storm': 'frost',
    'dice': 'gingerbread',
  };

  /// These parts as the menu lists them: a background or a frame it leaves out becomes the one that looks the same.
  CardParts get listed =>
      CardParts(colours: _sameColours[colours] ?? colours, gradient: gradient, frame: _sameFrames[frame] ?? frame, decor: decor);

  bool get custom => colours == customColours;

  CardParts copyWith({String? colours, (int, int)? gradient, String? frame, bool noFrame = false, CardDecor? decor}) =>
      CardParts(
        colours: colours ?? this.colours,
        gradient: gradient ?? this.gradient,
        frame: noFrame ? null : (frame ?? this.frame),
        decor: decor ?? this.decor,
      );

  /// The parts of the style saved as [id].
  static CardParts of(String? id) {
    if (customCardColors(id) case final g?) return CardParts(colours: customColours, gradient: g);
    if (id != null && id.startsWith('mix_')) {
      final parts = id.substring(4).split('_');
      if (parts.length == 3) {
        final g = customCardColors('custom-${parts[0]}');
        final colours = g != null ? customColours : (backgrounds.any((s) => s.id == parts[0]) ? parts[0] : 'plain');
        return CardParts(
          colours: colours,
          gradient: g,
          frame: frames.any((s) => s.id == parts[1]) ? parts[1] : null,
          decor: CardDecor.values.firstWhere((d) => d.name == parts[2], orElse: () => CardDecor.none),
        );
      }
      return const CardParts();
    }
    final s = cardStyles.firstWhere((s) => s.id == id && !s.custom, orElse: () => cardStyles.first);
    return CardParts(colours: s.id, frame: s.frame != null ? s.id : null, decor: s.decor);
  }

  /// The name it's saved by; null for the plain card.
  String? get id {
    String hex(int c) => (c & 0xFFFFFF).toRadixString(16).padLeft(6, '0');
    final g = gradient ?? defaultCardGradient;
    if (custom) {
      final pair = '${hex(g.$1)}-${hex(g.$2)}';
      return frame == null && decor == CardDecor.none ? 'custom-$pair' : 'mix_${pair}_${frame ?? 'none'}_${decor.name}';
    }
    for (final s in cardStyles) {
      if (s.custom || s.id != colours) continue;
      if ((s.frame != null ? s.id : null) == frame && s.decor == decor) return s.plain ? null : s.id;
    }
    return 'mix_${colours}_${frame ?? 'none'}_${decor.name}';
  }

  /// The card these parts make.
  CardStyle get style {
    final g = gradient ?? defaultCardGradient;
    final bg = custom ? customCardStyle(g.$1, g.$2) : backgrounds.firstWhere((s) => s.id == colours, orElse: () => cardStyles.first);
    final f = frames.where((s) => s.id == frame).firstOrNull;
    return CardStyle(
      id ?? 'plain',
      'Custom',
      colors: bg.colors,
      fromBanner: bg.fromBanner,
      frame: f?.frame,
      turning: f?.turning ?? false,
      glow: f?.glow ?? false,
      edge: f?.edge ?? FrameKind.line,
      decor: decor,
    );
  }
}

/// A profile card in its style: [child] on the style's background, in its frame. [radius]: the card's corners.
class StyledCard extends StatefulWidget {
  const StyledCard({
    super.key,
    required this.style,
    required this.banner,
    required this.child,
    this.radius = 18,
    this.blur = true,
  });
  final CardStyle style;
  final Color banner;
  final Widget child;
  final double radius;

  /// Blurs what's behind the card (a see-through theme). Off for the small samples in the style picker: thirty-odd
  /// blurs redrawn on every scroll frame is what made Settings → Profile lag, and nothing readable is behind them.
  final bool blur;

  @override
  State<StyledCard> createState() => _StyledCardState();
}

// All cards with the same drawing rate share one subscription. Skip ticks
// between drawings before they reach AnimatedBuilder.
class _DrawingClock extends ChangeNotifier {
  _DrawingClock(this.source, this.steps);
  final SlowClock source;
  final int steps;
  int _last = -1;

  void _tick() {
    final frame = (source.value * steps).floor();
    if (frame == _last) return;
    _last = frame;
    notifyListeners();
  }

  @override
  void addListener(VoidCallback listener) {
    if (!hasListeners) {
      _last = (source.value * steps).floor();
      source.addListener(_tick);
    }
    super.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    final watching = hasListeners;
    super.removeListener(listener);
    if (watching && !hasListeners) source.removeListener(_tick);
  }
}

class _StyledCardState extends State<StyledCard> with SingleTickerProviderStateMixin {
  // The loop (turning frame, snow, lights): a slow clock, not one frame per screen refresh (240 a second on gaming
  // monitors, each redrawing the blur behind the card). One clock for every card, so the style picker's thirty-odd
  // samples move on the same ticks instead of each asking for its own frames.
  static final _turn = SlowClock(const Duration(seconds: 6), effect: true);

  static final _clocks = <int, _DrawingClock>{};
  static Listenable _clock(int? steps) => steps == null ? _turn : (_clocks[steps] ??= _DrawingClock(_turn, steps));

  /// Whether any of the card is inside the list it's in (always true outside one). A card scrolled out of sight
  /// doesn't follow the clock, so it isn't redrawn 30 times a second for nobody.
  bool _onScreen = true;
  ScrollPosition? _scroll;
  bool _checkQueued = false;

  /// What plays once each time the card opens (the die's roll, the slot machine's spin...), landing on [_face] (the
  /// die) or what [_seed] picks (the reels, the suit, the number).
  AnimationController? _roll;

  /// Where an effect behind the card's text is drawn: [CardEffectOver] draws its part of it again over the banner.
  final _behindKey = GlobalKey();
  int _face = 1;
  int _seed = 0;

  @override
  void initState() {
    super.initState();
    _open();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scroll = Scrollable.maybeOf(context)?.position;
    if (scroll != _scroll) {
      _scroll?.removeListener(_queueCheck);
      _scroll = scroll?..addListener(_queueCheck);
    }
    _queueCheck();
  }

  @override
  void didUpdateWidget(StyledCard old) {
    super.didUpdateWidget(old);
    if (widget.style.decor != old.style.decor) _open();
  }

  /// Looks again once the frame is drawn (a scroll can move the list mid-layout, when nothing may be measured).
  void _queueCheck() {
    if (_checkQueued) return;
    _checkQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkQueued = false;
      if (mounted) _checkOnScreen();
    });
  }

  void _checkOnScreen() {
    final scrollable = Scrollable.maybeOf(context);
    final box = context.findRenderObject();
    final view = scrollable?.context.findRenderObject();
    if (scrollable == null || box is! RenderBox || view is! RenderBox || !box.attached || !view.attached) return;
    if (!box.hasSize || !view.hasSize) return;
    final rect = MatrixUtils.transformRect(box.getTransformTo(view), Offset.zero & box.size);
    final onScreen = rect.overlaps(Offset.zero & view.size);
    if (onScreen == _onScreen) return;
    setState(() => _onScreen = onScreen);
    // The opening (a roll, a spin) waits too, and plays on from where it was once the card comes back into sight.
    final roll = _roll;
    if (roll == null) return;
    if (!onScreen) {
      roll.stop();
    } else if (widget.style.decor.opening != null && roll.value < 1) {
      roll.forward();
    }
  }

  void _open() {
    final opening = widget.style.decor.opening;
    _roll?.stop();
    if (opening == null) return;
    final random = Random();
    _face = random.nextInt(6) + 1;
    _seed = random.nextInt(1 << 30);
    final roll = _roll ??= AnimationController(vsync: this);
    roll.duration = opening;
    roll.reset();
    if (_onScreen) roll.forward();
  }

  @override
  void dispose() {
    _scroll?.removeListener(_queueCheck);
    _roll?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final style = widget.style;
    final colors = style.background(widget.banner);
    final decor = style.decor;
    final behind = decor.behind;
    // The card's contents in a layer of their own: an effect drawing its next frame doesn't draw the text and the
    // pictures on the card again with it.
    // On a white card, dark words and icons.
    final light = style.light(widget.banner);
    final content = RepaintBoundary(
      child: CardTone(
        light: light,
        child: !light
            ? widget.child
            : Theme(
                data: CardTone.lightTheme(Theme.of(context)),
                child: DefaultTextStyle.merge(
                  style: const TextStyle(color: CardTone.lightInk),
                  child: IconTheme.merge(data: const IconThemeData(color: CardTone.lightInk), child: widget.child),
                ),
              ),
      ),
    );
    final box = DecoratedBox(
      decoration: BoxDecoration(
        color: colors == null ? panelColor : null,
        gradient: colors == null
            ? null
            : LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: colors),
      ),
      child: behind
          ? RepaintBoundary(
              key: _behindKey,
              child: AnimatedBuilder(
                animation: Listenable.merge([if (_onScreen) whileShown(context, _clock(decor.steps))]),
                builder: (context, child) => CustomPaint(
                  painter: _Frame(null, 0, glow: false, radius: widget.radius, decor: decor, time: decor.timeAt(_turn.value)),
                  child: child,
                ),
                child: CardEffectScope(
                  decor: decor,
                  area: _behindKey,
                  radius: widget.radius,
                  moving: _onScreen,
                  outerScroll: _scroll,
                  child: content,
                ),
              ),
            )
          : content,
    );
    // With a see-through theme the card's colours let what's behind show through: blur it, so text under the card
    // can't be read through it.
    // Only where the card is see-through: behind solid colours the blur can't be seen, and a moving card would have
    // it worked out again for every frame.
    final solid = colors == null ? panelColor.a >= 1 : colors.every((c) => c.a >= 1);
    final body = widget.blur
        ? ClipRect(
            child: BackdropFilter(enabled: !solid, filter: ImageFilter.blur(sigmaX: 30, sigmaY: 30), child: box),
          )
        : box;
    final frame = style.frame;
    if (frame == null && decor == CardDecor.none) return body;
    // What's drawn over the card: its frame and an effect that isn't behind the text. It follows the clock only if
    // one of them moves (an effect behind the text draws itself, above).
    final turning = style.turning && frame != null;
    // Dice and cards only play an opening. Slots pulse only on a win.
    final looping = !behind && switch (decor) {
      CardDecor.none || CardDecor.dice || CardDecor.cards => false,
      CardDecor.slots => _Frame._won(_Frame._reels(_seed)),
      _ => true,
    };
    final moving = turning || looping;
    // A rotating frame and an independent effect may need different rates.
    final steps = turning && looping ? null : (turning ? style.edge.steps : decor.steps);
    // Its own layer: a moving card redraws only itself, not the whole page around it.
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: Listenable.merge([
          if (moving && _onScreen) whileShown(context, _clock(steps)),
          if (decor.opening != null) _roll,
        ]),
        builder: (context, child) => CustomPaint(
          foregroundPainter: _Frame(
            frame,
            style.turning ? style.edge.timeAt(_turn.value) : 0,
            glow: style.glow,
            edge: style.edge,
            radius: widget.radius,
            decor: behind ? CardDecor.none : decor,
            time: looping ? decor.timeAt(_turn.value) : 0,
            roll: _roll?.value ?? 1,
            face: _face,
            seed: _seed,
          ),
          child: child,
        ),
        child: body,
      ),
    );
  }
}

/// Given by a card with an effect behind its text to its contents, for [CardEffectOver].
class CardEffectScope extends InheritedWidget {
  const CardEffectScope({
    super.key,
    required this.decor,
    required this.area,
    required this.radius,
    required this.moving,
    this.outerScroll,
    required super.child,
  });
  final CardDecor decor;

  /// The list the whole card is in: scrolling it moves the banner and the effect together, so the effect over the
  /// banner needn't be drawn again for it (only for a list inside the card).
  final ScrollPosition? outerScroll;

  /// Where the card draws the effect (the whole card).
  final GlobalKey area;
  final double radius;

  /// Whether the effect moves now (the card is in sight).
  final bool moving;

  @override
  bool updateShouldNotify(CardEffectScope old) =>
      old.decor != decor || old.area != area || old.radius != radius || old.moving != moving || old.outerScroll != outerScroll;
}

/// A styled card's banner: the card's effect, which is drawn behind the card's text so it can be read, is drawn
/// over this too, so a banner picture or GIF doesn't hide it. It's drawn right on top of [child] and under whatever
/// comes after it (the profile picture, which overlaps the banner, stays in front of the flames).
class CardEffectOver extends StatelessWidget {
  const CardEffectOver({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<CardEffectScope>();
    final scroll = Scrollable.maybeOf(context)?.position;
    return Stack(
      fit: StackFit.passthrough,
      children: [
        child,
        if (scope != null)
          Positioned.fill(
            child: _EffectOver(
              decor: scope.decor,
              area: scope.area,
              radius: scope.radius,
              clock: scope.moving && TickerMode.valuesOf(context).enabled ? _StyledCardState._turn : null,
              // Scrolling inside the card moves the banner over the effect: drawn again then too. Not for the list the
              // whole card is in (that redrew the effect on every scroll step for nothing).
              scroll: scroll == scope.outerScroll ? null : scroll,
            ),
          ),
      ],
    );
  }
}

class _EffectOver extends LeafRenderObjectWidget {
  const _EffectOver({required this.decor, required this.area, required this.radius, this.clock, this.scroll});
  final CardDecor decor;
  final GlobalKey area;
  final double radius;
  final SlowClock? clock;
  final Listenable? scroll;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderEffectOver(decor, area, radius, clock, scroll);

  @override
  void updateRenderObject(BuildContext context, _RenderEffectOver renderObject) => renderObject
    ..decor = decor
    ..area = area
    ..radius = radius
    ..clock = clock
    ..scroll = scroll;
}

/// Draws the part of a card's effect that's where this is on the card. Its own layer, so drawing it again doesn't
/// draw the banner and the rest of the card again; clicks go through it.
class _RenderEffectOver extends RenderBox {
  _RenderEffectOver(this._decor, this._area, this._radius, this._clock, this._scroll);

  CardDecor _decor;
  set decor(CardDecor value) {
    if (value == _decor) return;
    _decor = value;
    markNeedsPaint();
  }

  GlobalKey _area;
  set area(GlobalKey value) {
    if (value == _area) return;
    _area = value;
    markNeedsPaint();
  }

  double _radius;
  set radius(double value) {
    if (value == _radius) return;
    _radius = value;
    markNeedsPaint();
  }

  SlowClock? _clock;
  set clock(SlowClock? value) {
    if (value == _clock) return;
    if (attached) _clock?.removeListener(_tick);
    _clock = value;
    if (attached) _clock?.addListener(_tick);
  }

  Listenable? _scroll;
  set scroll(Listenable? value) {
    if (value == _scroll) return;
    if (attached) _scroll?.removeListener(markNeedsPaint);
    _scroll = value;
    if (attached) _scroll?.addListener(markNeedsPaint);
  }

  double get _now => _decor.timeAt(_StyledCardState._turn.value);

  /// Where the effect's loop was when it was last drawn: only drawn again for its next frame ([CardDecor.steps]).
  double? _drawn;

  void _tick() {
    if (_now != _drawn) markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _clock?.addListener(_tick);
    _scroll?.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _clock?.removeListener(_tick);
    _scroll?.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  bool get isRepaintBoundary => true;

  @override
  bool get sizedByParent => true;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  @override
  bool hitTestSelf(Offset position) => false;

  @override
  void paint(PaintingContext context, Offset offset) {
    final time = _drawn = _now;
    final card = _area.currentContext?.findRenderObject();
    if (card is! RenderBox || !card.attached || !card.hasSize) return;
    // Where this is on the card.
    final at = MatrixUtils.transformPoint(getTransformTo(card), Offset.zero);
    final canvas = context.canvas;
    canvas.save();
    canvas.translate(offset.dx - at.dx, offset.dy - at.dy);
    canvas.clipRect(at & size);
    _Frame(null, 0, glow: false, radius: _radius, decor: _decor, time: time).paint(canvas, card.size);
    canvas.restore();
  }
}

enum _DragonKind { water, fire, lightning }

class _Frame extends CustomPainter {
  _Frame(
    this.colors,
    this.turn, {
    required this.glow,
    this.edge = FrameKind.line,
    required this.radius,
    this.decor = CardDecor.none,
    this.time = 0,
    this.roll = 1,
    this.face = 1,
    this.seed = 0,
  });
  final List<Color>? colors;
  final double turn;
  final bool glow;
  final FrameKind edge;
  final double radius;
  final CardDecor decor;

  /// Where the card's loop is, 0 to 1 (it repeats every few seconds).
  final double time;

  /// How far the die's roll is, 0 to 1, and the face it lands on.
  final double roll;
  final int face;

  /// Picks how the slot machine, the cards and the roulette wheel land.
  final int seed;

  static const _bulbs = [Color(0xFFFF4D4D), Color(0xFF4DFF88), Color(0xFFFFD84D), Color(0xFF4DB8FF)];

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.save();
    canvas.clipRRect(RRect.fromRectAndRadius(rect, Radius.circular(radius)));
    switch (decor) {
      case CardDecor.snow:
        _snow(canvas, size);
      case CardDecor.lights:
        _lights(canvas, size);
      case CardDecor.lightning:
        _lightning(canvas, size);
      case CardDecor.smoke:
        _smoke(canvas, size);
      case CardDecor.inksmoke:
        _inkSmoke(canvas, size);
      case CardDecor.voidorb:
        _voidOrb(canvas, size);
      case CardDecor.blaze:
        _blaze(canvas, size);
      case CardDecor.waterdragon:
        _dragon(canvas, size, _DragonKind.water);
      case CardDecor.firedragon:
        _dragon(canvas, size, _DragonKind.fire);
      case CardDecor.thunderdragon:
        _dragon(canvas, size, _DragonKind.lightning);
      case CardDecor.glowpurple:
        _glowPetals(canvas, size, const Color(0xFFB57BFF));
      case CardDecor.glowblue:
        _glowPetals(canvas, size, const Color(0xFF5AA8FF));
      case CardDecor.glowpink:
        _glowPetals(canvas, size, const Color(0xFFFF6FC8));
      case CardDecor.glowgold:
        _glowPetals(canvas, size, const Color(0xFFFFC94A));
      case CardDecor.glowgreen:
        _glowPetals(canvas, size, const Color(0xFF5CF0A0));
      case CardDecor.sadrain:
        _sadRain(canvas, size);
      case CardDecor.darkflame:
        _darkFlames(canvas, size, const Color(0xFFEDE8DE));
      case CardDecor.darkflamered:
        _darkFlames(canvas, size, const Color(0xFFFF3030));
      case CardDecor.darkflamepurple:
        _darkFlames(canvas, size, const Color(0xFFA54CFF));
      case CardDecor.darkflameblue:
        _darkFlames(canvas, size, const Color(0xFF3D8CFF));
      case CardDecor.redglare:
        _redGlare(canvas, size);
      case CardDecor.fire:
        _fire(canvas, size);
      case CardDecor.water:
        _water(canvas, size);
      case CardDecor.dice:
        _dice(canvas, size);
      case CardDecor.slots:
        _slots(canvas, size);
      case CardDecor.cards:
        _cards(canvas, size);
      case CardDecor.roulette:
        _roulette(canvas, size);
      case CardDecor.bullets:
        _bullets(canvas, size);
      case CardDecor.pixels:
        _pixels(canvas, size);
      case CardDecor.none:
        break;
    }
    canvas.restore();
    final colors = this.colors;
    if (colors == null) return;
    switch (edge) {
      case FrameKind.line:
        break;
      case FrameKind.pixel:
        _pixelFrame(canvas, size, colors);
        return;
      default:
        // Drawn like an effect: kept inside the card's corners.
        canvas.save();
        canvas.clipRRect(RRect.fromRectAndRadius(rect, Radius.circular(radius)));
        switch (edge) {
          case FrameKind.glow:
            _glowEdge(canvas, size, colors);
          case FrameKind.darkflame:
            _darkFlameEdge(canvas, size, colors);
          case FrameKind.voidedge:
            _voidEdge(canvas, size, colors);
          case FrameKind.blaze:
            _blazeEdge(canvas, size, colors);
          case FrameKind.crackle:
            _crackleEdge(canvas, size, colors);
          case FrameKind.tide:
            _tideEdge(canvas, size, colors);
          case FrameKind.ink:
            _inkEdge(canvas, size, colors);
          case FrameKind.line || FrameKind.pixel:
            break;
        }
        canvas.restore();
        return;
    }
    final shader = SweepGradient(
      colors: colors,
      transform: GradientRotation(turn * 2 * pi),
    ).createShader(rect);
    final border = RRect.fromRectAndRadius(rect.deflate(1.5), Radius.circular(radius));
    if (glow) {
      canvas.drawRRect(
        border.deflate(2),
        Paint()
          ..shader = shader
          ..style = PaintingStyle.stroke
          ..strokeWidth = 6
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
      );
    }
    canvas.drawRRect(
      border,
      Paint()
        ..shader = shader
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3,
    );
  }

  /// Flakes falling, each swaying a little; they come round again where they started, so the loop doesn't jump. Soft
  /// round dots moved smoothly on every tick (the original snow: the hand-drawn, stepped flakes looked laggy).
  void _snow(Canvas canvas, Size size) {
    final scale = (size.width / 360).clamp(.35, 1.4).toDouble();
    final count = (size.width * size.height / 2600).clamp(10, 90).round();
    final random = Random(7);
    final paint = Paint();
    for (var i = 0; i < count; i++) {
      final x0 = random.nextDouble(), y0 = random.nextDouble(), phase = random.nextDouble();
      final speed = 1 + random.nextInt(2); // times down the card per loop
      final r = (1 + random.nextDouble() * 1.8) * scale;
      final y = ((y0 + time * speed) % 1) * (size.height + 10) - 5;
      final x = x0 * size.width + sin((time * speed + phase) * 2 * pi) * 6 * scale;
      paint.color = Colors.white.withValues(alpha: .35 + .35 * (r / (2.8 * scale)));
      canvas.drawCircle(Offset(x, y), r, paint);
    }
  }

  /// Hand-drawn effects move in steps (8 a second), not smoothly, and their lines wobble a little each step.
  static const _frames = 48;
  int get _frame => (time * _frames).floor() % _frames;
  double get _stepped => _frame / _frames;
  static const _inkColor = Color(0xFF16101E);
  Paint _inkLine(double width, [double alpha = .85]) => Paint()
    ..color = _inkColor.withValues(alpha: alpha)
    ..style = PaintingStyle.stroke
    ..strokeWidth = width
    ..strokeJoin = StrokeJoin.round
    ..strokeCap = StrokeCap.round;

  double _scale(Size size) => (size.width / 360).clamp(.3, 1.4).toDouble();

  /// A soft glow in [color] to fill a circle of twice [radius] round [c] with: what a disc of [radius], blurred by
  /// half of it, looks like, but as a gradient, so there's no blur to work out for each of a fire's fifty-odd flames
  /// on every frame.
  static Shader _softDisc(Offset c, double radius, Color color) => RadialGradient(
    colors: [for (final a in const [.86, .78, .5, .18, .0]) color.withValues(alpha: color.a * a)],
    stops: const [0, .25, .5, .75, 1],
  ).createShader(Rect.fromCircle(center: c, radius: radius * 2));

  /// Crackling electricity, anime style: thin jagged blue-white arcs with little branches that snap across the card
  /// and vanish, a few at a time, redrawn 12 times a second (each frame new arcs), with now and then a bigger burst
  /// that lights the card up.
  void _lightning(Canvas canvas, Size size) {
    final scale = _scale(size);
    const frames = 72; // 12 a second over the 6-second loop
    final frame = (time * frames).floor() % frames;
    final r = Random(frame * 97 + 5);
    // Bursts: a few frames in a row with many arcs and a flash; otherwise a crackle or two, or a quiet frame.
    const bursts = [8, 30, 51];
    final burst = bursts.any((b) => frame >= b && frame < b + 4);
    final arcs = burst ? 4 + r.nextInt(3) : (r.nextDouble() < .35 ? 0 : 1 + r.nextInt(2));
    if (burst) {
      final rect = Offset.zero & size;
      canvas.drawRect(
        rect,
        Paint()
          ..shader = RadialGradient(
            colors: [const Color(0xFF8C9BFF).withValues(alpha: .16), const Color(0xFF5B5BFF).withValues(alpha: .05)],
          ).createShader(rect),
      );
    }
    final glow = Paint()
      ..color = const Color(0xFF6F7DFF).withValues(alpha: .75)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6 * scale
      ..strokeJoin = StrokeJoin.miter
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, 5 * scale);
    final mid = Paint()
      ..color = const Color(0xFFB9C4FF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2 * scale
      ..strokeJoin = StrokeJoin.miter;
    final core = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = .9 * scale
      ..strokeJoin = StrokeJoin.miter;
    final path = Path();
    // One jagged run: short steps, each kinked sharply to one side or the other; branches split off now and then.
    void arc(Offset from, double heading, double length, int depth) {
      path.moveTo(from.dx, from.dy);
      var at = from, done = 0.0;
      while (done < length) {
        final step = (6 + r.nextDouble() * 10) * scale;
        // Keeps its heading (no curling round), but every step kinks hard to one side or the other.
        heading += (r.nextDouble() - .5) * .25;
        final angle = heading + (r.nextDouble() - .5) * 1.3;
        final kink = (r.nextDouble() - .5) * 10 * scale;
        at += Offset(cos(angle), sin(angle)) * step + Offset(-sin(angle), cos(angle)) * kink;
        path.lineTo(at.dx, at.dy);
        done += step;
        if (depth < 2 && r.nextDouble() < .16) {
          final branch = at;
          arc(branch, heading + (r.nextBool() ? 1 : -1) * (.5 + r.nextDouble() * .7), length * (.2 + r.nextDouble() * .25), depth + 1);
          path.moveTo(at.dx, at.dy);
        }
      }
    }

    for (var i = 0; i < arcs; i++) {
      final from = Offset(r.nextDouble() * size.width, r.nextDouble() * size.height);
      // Mostly sideways, like it's jumping across.
      final angle = (r.nextBool() ? 0 : pi) + (r.nextDouble() - .5) * 1.2;
      arc(from, angle, size.width * (.25 + r.nextDouble() * .4), 0);
    }
    canvas.drawPath(path, glow);
    canvas.drawPath(path, mid);
    canvas.drawPath(path, core);
    // Sparks left hanging in the air.
    final sparks = burst ? 10 : 3;
    for (var i = 0; i < sparks; i++) {
      final at = Offset(r.nextDouble() * size.width, r.nextDouble() * size.height);
      canvas.drawCircle(at, 2.4 * scale, Paint()..color = const Color(0xFF7F8CFF).withValues(alpha: .6)..maskFilter = MaskFilter.blur(BlurStyle.normal, 2 * scale));
      canvas.drawCircle(at, .9 * scale, Paint()..color = Colors.white);
    }
  }

  /// A glowing purple orb of energy low on the card: it pulses, light streaks spiral into it, a ring pulses out
  /// now and then, and specks drift through a violet haze.
  void _voidOrb(Canvas canvas, Size size) {
    final scale = _scale(size);
    final center = Offset(size.width * .5, size.height * .64);
    final pulse = .5 + .5 * sin(time * 6 * 2 * pi); // 6 beats a loop
    final radius = (32 + 5 * pulse) * scale;
    // The haze.
    final haze = Rect.fromCircle(center: center, radius: size.longestSide * .75);
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = RadialGradient(
          colors: [
            const Color(0xFF9B2CFF).withValues(alpha: .6),
            const Color(0xFF5A10B0).withValues(alpha: .3),
            const Color(0x002A0650),
          ],
          stops: const [0, .35, 1],
        ).createShader(haze),
    );
    final random = Random(21);
    // Specks drifting sideways, flickering.
    final specks = (size.width * size.height / 4000).clamp(8, 50).round();
    for (var i = 0; i < specks; i++) {
      final x0 = random.nextDouble(), y0 = random.nextDouble(), phase = random.nextDouble();
      final speed = 1 + random.nextInt(2);
      final x = ((x0 + time * speed * (random.nextBool() ? 1 : -1)) % 1) * size.width;
      final y = y0 * size.height + sin((time * speed + phase) * 2 * pi) * 8 * scale;
      final alpha = .25 + .45 * (.5 + .5 * sin((time * 8 + phase) * 2 * pi));
      canvas.drawCircle(Offset(x, y), (.8 + random.nextDouble()) * scale, Paint()..color = const Color(0xFFE2B8FF).withValues(alpha: alpha));
    }
    // Streaks spiralling in.
    final streaks = 26;
    for (var i = 0; i < streaks; i++) {
      final angle0 = random.nextDouble() * 2 * pi, phase = random.nextDouble();
      final reach = (70 + random.nextDouble() * 110) * scale;
      final p = (time * 3 + phase) % 1; // 0 far out, 1 at the orb
      final dist = radius * .8 + (1 - p) * reach;
      final angle = angle0 + p * 2.4;
      final head = center + Offset(cos(angle), sin(angle)) * dist;
      final tailDist = dist + 16 * scale * (1 - p * .5);
      final tail = center + Offset(cos(angle - .25), sin(angle - .25)) * tailDist;
      final alpha = sin(p * pi);
      canvas.drawLine(
        tail,
        head,
        Paint()
          ..color = const Color(0xFFD9A6FF).withValues(alpha: .8 * alpha)
          ..strokeWidth = 1.6 * scale
          ..strokeCap = StrokeCap.round,
      );
    }
    // A ring pulsing out, twice a loop.
    // (No blurs in this effect: it's drawn 30 times a second, and its big blurs made scrolling past it lag. A soft
    // edge is a wider, fainter stroke under the line, and the glows are gradients.)
    final ring = (time * 2) % 1;
    final ringRadius = radius + ring * 90 * scale;
    final ringWidth = 2.5 * scale * (1 - ring) + .5;
    final ringColor = const Color(0xFFC77DFF).withValues(alpha: .5 * (1 - ring));
    final ringPaint = Paint()..style = PaintingStyle.stroke;
    canvas.drawCircle(center, ringRadius, ringPaint..color = ringColor.withValues(alpha: ringColor.a * .35)..strokeWidth = ringWidth + 4 * scale);
    canvas.drawCircle(center, ringRadius, ringPaint..color = ringColor..strokeWidth = ringWidth);
    // The orb: a wide glow, a violet body and a bright, nearly white core.
    final glow = radius * 1.75;
    canvas.drawCircle(center, glow * 2, Paint()..shader = _softDisc(center, glow, const Color(0xFF9B30FF).withValues(alpha: .45 + .15 * pulse)));
    final body = radius * 1.06;
    canvas.drawCircle(
      center,
      body,
      Paint()
        ..shader = RadialGradient(
          colors: const [Color(0xFFFBF2FF), Color(0xFFD08CFF), Color(0xFF8A2BE2), Color(0x008A2BE2)],
          stops: const [0, .42, .9, 1],
        ).createShader(Rect.fromCircle(center: center, radius: body)),
    );
  }

  /// A blazing anime fire: hard-edged, flat-coloured flames in layers (crimson and magenta outside, then orange,
  /// yellow and a white-hot core) that boil upwards frame by frame, 12 a second, like hand-drawn animation. Heaviest
  /// along the sides and bottom so the middle (the card's text) stays readable, with glowing out-of-focus dots and
  /// sparks.
  void _blaze(Canvas canvas, Size size) {
    final scale = _scale(size);
    final rect = Offset.zero & size;
    const frames = 72; // 12 a second over the 6-second loop
    final frame = (time * frames).floor() % frames;
    final t = frame / frames;
    // A dark red glow rising from the bottom.
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [const Color(0xFFE02A1E).withValues(alpha: .5), const Color(0xFF9C1A6A).withValues(alpha: .2), const Color(0x00600A40)],
          stops: const [0, .5, 1],
        ).createShader(rect),
    );
    const crimson = Color(0xFFD81E3A), magenta = Color(0xFFD02BD6), orange = Color(0xFFFF7A1A);
    const yellow = Color(0xFFFFD43A), white = Color(0xFFFFF8E6);
    final random = Random(17);
    // Soft glowing dots, out of focus, drifting up.
    for (var i = 0; i < 9; i++) {
      final x0 = random.nextDouble(), phase = random.nextDouble();
      final p = (time + phase) % 1;
      final at = Offset(x0 * size.width + sin((p + phase) * 2 * pi) * 12 * scale, size.height * (1.05 - p * 1.1));
      final r = (5 + random.nextDouble() * 7) * scale;
      canvas.drawCircle(at, r * 2, Paint()..shader = _softDisc(at, r, (random.nextBool() ? orange : yellow).withValues(alpha: .45 * sin(p * pi))));
    }
    // One flame shape: a lumpy blob, pulled up into a point, its outline rippling from frame to frame.
    Path blob(Offset c, double rx, double ry, double seed) {
      final path = Path();
      const steps = 22;
      for (var j = 0; j <= steps; j++) {
        final a = j / steps * 2 * pi;
        final ripple = 1 + .22 * sin(3 * a + seed * 7 + t * 2 * pi * 3) + .14 * sin(5 * a - seed * 11 + t * 2 * pi * 4);
        final up = sin(a) < 0 ? 1 + .9 * pow(-sin(a), 3) : 1.0; // the top half drawn out into a tongue
        final pt = c + Offset(cos(a) * rx * ripple, sin(a) * ry * ripple * up);
        j == 0 ? path.moveTo(pt.dx, pt.dy) : path.lineTo(pt.dx, pt.dy);
      }
      return path..close();
    }

    final columns = (size.width / (40 * scale)).ceil().clamp(5, 20);
    final glow = Paint()..blendMode = BlendMode.plus;
    final flames = <(Offset, double, double, double, double)>[]; // centre, width, height, seed, how high (0-1)
    for (var c = 0; c < columns; c++) {
      final x0 = (c + .5) / columns + (random.nextDouble() - .5) * .6 / columns;
      final edge = (x0 - .5).abs() * 2; // 0 in the middle, 1 at the sides
      final tall = size.height * (.2 + .85 * pow(edge, 1.6)) * (.85 + random.nextDouble() * .3);
      final speed = 2 + random.nextInt(2), phase = random.nextDouble();
      final width = (28 + random.nextDouble() * 18) * scale * (.8 + .4 * edge);
      const blobs = 6;
      for (var k = 0; k < blobs; k++) {
        final h = (k / blobs + t * speed + phase) % 1; // 0 at the bottom, 1 at the top
        final y = size.height + 8 * scale - h * tall;
        final x = x0 * size.width + sin((h * 1.4 + phase + t * speed) * 2 * pi) * 14 * scale;
        final grow = h < .12 ? h / .12 : 1 - (h - .12) / .88 * .85; // swells, then shrinks away as it rises
        flames.add((Offset(x, y), width * grow, width * 1.15 * grow, c * 13.0 + k, h));
      }
    }
    // A soft glow under all the flames.
    for (final (c, w, _, _, h) in flames) {
      // Not the ones just starting at the bottom: they're behind the others, where the glow is already full.
      if (w < 1 || h < .15) continue;
      glow.shader = _softDisc(c, w * 1.35, Color.lerp(orange, magenta, h)!.withValues(alpha: .27));
      canvas.drawCircle(c, w * 2.7, glow);
    }
    // Then each layer over all the flames, so the colours band like cel shading: outer, orange, yellow, white core.
    for (final (layer, shrink, lift) in [(0, 1.0, 0.0), (1, .74, .1), (2, .5, .18), (3, .27, .24)]) {
      for (final (c, w, hgt, seed, h) in flames) {
        if (w < 1) continue;
        final color = switch (layer) {
          0 => Color.lerp(crimson, magenta, (h * 1.3).clamp(0, 1))!,
          1 => Color.lerp(orange, const Color(0xFFFF4FA0), (h * 1.2).clamp(0, 1))!,
          2 => yellow,
          _ => white,
        };
        // The inner layers sit lower in the flame, where it's hottest, and fade out higher up.
        if (layer >= 2 && h > (layer == 2 ? .75 : .5)) continue;
        canvas.drawPath(blob(c + Offset(0, hgt * lift), w * shrink, hgt * shrink, seed + layer), Paint()..color = color);
      }
    }
    // Sparks: small hard bits flung up, new each frame.
    final sparks = Random(frame * 41 + 3);
    for (var i = 0; i < 18; i++) {
      final x = sparks.nextDouble() * size.width;
      final edge = (x / size.width - .5).abs() * 2;
      final y = size.height * (1 - sparks.nextDouble() * (.3 + .6 * edge));
      final r = (1 + sparks.nextDouble() * 1.6) * scale;
      canvas.drawRect(
        Rect.fromCenter(center: Offset(x, y), width: r * 1.4, height: r * 2.4),
        Paint()..color = (sparks.nextBool() ? const Color(0xFFFF9A3A) : const Color(0xFFFF5AC8)).withValues(alpha: .9),
      );
    }
  }

  /// A long eastern dragon of water, fire or lightning, winding round the card in a figure of eight: a glowing
  /// body that tapers to the tail with fins along its back, a head with horns, whiskers and bright eyes, and spray,
  /// embers or crackles trailing it.
  void _dragon(Canvas canvas, Size size, _DragonKind kind) {
    final scale = _scale(size);
    final (glowColor, bodyColor, coreColor, eyeColor) = switch (kind) {
      _DragonKind.water => (const Color(0xFF1E8CFF), const Color(0xFF63CCFF), const Color(0xFFF0FBFF), const Color(0xFF3CFFB4)),
      _DragonKind.fire => (const Color(0xFFFF4A00), const Color(0xFFFF9A2A), const Color(0xFFFFF2B8), const Color(0xFFFFF04A)),
      _DragonKind.lightning => (const Color(0xFF7A62FF), const Color(0xFFB8AAFF), const Color(0xFFFFFFFF), const Color(0xFFFFFFFF)),
    };
    // The path it swims: a figure of eight over the card, once round per loop.
    // A small, quicker wave on top makes it slither.
    Offset along(double u) => Offset(
          size.width * (.5 + .38 * sin(2 * pi * u)) + sin(2 * pi * u * 9) * 7 * scale,
          size.height * (.52 + .32 * sin(4 * pi * u + .6)) + cos(2 * pi * u * 9) * 7 * scale,
        );
    const points = 70, length = .42; // how much of the path the body covers
    final spine = [for (var i = 0; i <= points; i++) along(time - i / points * length)];
    final widest = 17 * scale;
    double widthAt(double t) => widest * (t < .06 ? .75 + t / .06 * .25 : pow(1 - (t - .06) / .94, .8).toDouble()) + .6 * scale;
    final normals = <Offset>[];
    for (var i = 0; i <= points; i++) {
      final d = spine[min(i + 1, points)] - spine[max(i - 1, 0)];
      final n = d.distance == 0 ? const Offset(0, 1) : Offset(d.dy, -d.dx) / d.distance;
      normals.add(n);
    }
    final body = Path()..moveTo(spine[0].dx + normals[0].dx * widthAt(0), spine[0].dy + normals[0].dy * widthAt(0));
    for (var i = 1; i <= points; i++) {
      final w = widthAt(i / points);
      body.lineTo(spine[i].dx + normals[i].dx * w, spine[i].dy + normals[i].dy * w);
    }
    for (var i = points; i >= 0; i--) {
      final w = widthAt(i / points);
      body.lineTo(spine[i].dx - normals[i].dx * w, spine[i].dy - normals[i].dy * w);
    }
    body.close();
    // Glow, then the body, then fins, then a bright line down the middle and streaks along the sides.
    canvas.drawPath(
      body,
      Paint()
        ..color = glowColor.withValues(alpha: .7)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, 12 * scale),
    );
    final fins = Path();
    for (var i = 6; i < points - 6; i += 5) {
      final w = widthAt(i / points);
      final back = spine[i] + normals[i] * w;
      final tip = spine[i + 2] + normals[i + 2] * (w + 7 * scale * (1 - i / points));
      final next = spine[i + 4] + normals[i + 4] * widthAt((i + 4) / points);
      fins
        ..moveTo(back.dx, back.dy)
        ..lineTo(tip.dx, tip.dy)
        ..lineTo(next.dx, next.dy)
        ..close();
    }
    canvas.drawPath(fins, Paint()..color = bodyColor.withValues(alpha: .85));
    canvas.drawPath(body, Paint()..color = bodyColor.withValues(alpha: .9));
    final spineLine = Path()..moveTo(spine[0].dx, spine[0].dy);
    for (var i = 1; i <= points * .9; i++) {
      spineLine.lineTo(spine[i].dx, spine[i].dy);
    }
    canvas.drawPath(
      spineLine,
      Paint()
        ..color = coreColor.withValues(alpha: .9)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4 * scale
        ..strokeCap = StrokeCap.round
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, 1.2 * scale),
    );
    final streak = Paint()
      ..color = coreColor.withValues(alpha: .6)
      ..strokeWidth = 1.1 * scale
      ..strokeCap = StrokeCap.round;
    for (var i = 4; i < points - 4; i += 3) {
      final w = widthAt(i / points) * .55 * (i.isEven ? 1 : -1);
      canvas.drawLine(spine[i] + normals[i] * w, spine[i + 2] + normals[i + 2] * w * .7, streak);
    }
    // The head in side view, drawn pointing along +x, turned to face the way it swims and kept upright (flipped
    // when it swims leftwards).
    final head = spine[0];
    final ahead = along(time + .004) - head;
    final angle = atan2(ahead.dy, ahead.dx);
    final flip = cos(angle) < 0;
    // The belly side, for the legs (the same side as the head's lower jaw).
    final belly = flip ? -1.0 : 1.0;
    final fill = Paint()..color = bodyColor;
    final edge = Paint()
      ..color = coreColor.withValues(alpha: .85)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1 * scale
      ..strokeJoin = StrokeJoin.miter
      ..strokeCap = StrokeCap.round;
    // Legs: two pairs, each bent, with three claws.
    for (final i in [12, 34]) {
      final w = widthAt(i / points);
      final n = normals[i] * belly;
      final back = (spine[i + 1] - spine[i - 1]);
      final along1 = back.distance == 0 ? const Offset(1, 0) : back / back.distance; // towards the tail
      for (final (offset, reach) in [(-2.0, 1.0), (2.0, .85)]) {
        final hip = spine[i] + n * w * .6 + along1 * offset * scale;
        final knee = hip + n * 16 * scale * reach + along1 * 8 * scale;
        final foot = knee + n * 8 * scale - along1 * 10 * scale;
        canvas.drawPath(
          Path()
            ..moveTo(hip.dx, hip.dy)
            ..lineTo(knee.dx, knee.dy)
            ..lineTo(foot.dx, foot.dy),
          Paint()
            ..color = bodyColor
            ..style = PaintingStyle.stroke
            ..strokeWidth = 4.6 * scale * reach
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round,
        );
        for (var c = -1; c <= 1; c++) {
          final dir = Offset.fromDirection((-along1).direction + c * .5, 1);
          canvas.drawLine(foot, foot + dir * 6 * scale + n * 2 * scale, edge..strokeWidth = 1.6 * scale);
        }
      }
    }
    canvas.save();
    canvas.translate(head.dx, head.dy);
    canvas.rotate(angle);
    canvas.scale(scale * 1.7, scale * 1.7 * (flip ? -1 : 1));
    final open = 4 + 3 * sin(time * 4 * 2 * pi); // the jaw opening and closing a little
    final wave = sin(time * 8 * 2 * pi);
    final glowPaint = Paint()..color = glowColor.withValues(alpha: .8)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8);
    // Mane: flame-like spikes behind the head, above and below the neck.
    final mane = Path();
    for (var k = 0; k < 6; k++) {
      final x = -6.0 - k * 5;
      mane
        ..moveTo(x + 4, -6)
        ..lineTo(x - 10 - k * 1.5, -16 - (k.isEven ? 6 : 0) + wave * 1.5)
        ..lineTo(x - 2, -6)
        ..moveTo(x + 4, 6)
        ..lineTo(x - 8 - k * 1.5, 13 + (k.isEven ? 4 : 0) - wave * 1.5)
        ..lineTo(x - 2, 6);
    }
    canvas.drawPath(mane, glowPaint);
    canvas.drawPath(mane, Paint()..color = coreColor.withValues(alpha: .85));
    // Antlers: sweeping back with two tines each.
    final antler = Paint()
      ..color = coreColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round;
    for (final (dx, lift) in [(0.0, 0.0), (5.0, 3.0)]) {
      canvas.drawPath(
        Path()
          ..moveTo(-2 + dx, -11)
          ..quadraticBezierTo(-12 + dx, -26 - lift, -30 + dx, -28 - lift)
          ..moveTo(-10 + dx, -20 - lift * .5)
          ..lineTo(-8 + dx, -30 - lift)
          ..moveTo(-20 + dx, -25 - lift)
          ..lineTo(-20 + dx, -34 - lift),
        antler..strokeWidth = dx == 0 ? 2.2 : 1.5,
      );
    }
    // Upper jaw and skull: a long snout with a ridge over the eye.
    final upper = Path()
      ..moveTo(-10, -9)
      ..lineTo(-2, -13)
      ..lineTo(6, -14) // brow
      ..lineTo(10, -9)
      ..lineTo(24, -7)
      ..lineTo(34, -5)
      ..lineTo(39, -2) // nose
      ..lineTo(37, 1)
      ..lineTo(22, 1)
      ..lineTo(6, 3)
      ..lineTo(-8, 6)
      ..close();
    // Lower jaw, hinged near the back of the mouth.
    final lower = Path()
      ..moveTo(4, 4)
      ..lineTo(33, 3 + open)
      ..lineTo(31, 6 + open)
      ..lineTo(18, 9 + open * .6)
      ..lineTo(2, 11)
      ..lineTo(-6, 8)
      ..close();
    canvas.drawPath(upper, glowPaint);
    canvas.drawPath(lower, glowPaint);
    // The inside of the mouth, dark, between the jaws.
    canvas.drawPath(
      Path()
        ..moveTo(4, 2)
        ..lineTo(36, 1)
        ..lineTo(33, 3 + open)
        ..close(),
      Paint()..color = const Color(0xFF14060A),
    );
    // Fangs and teeth.
    final teeth = Path();
    for (final x in [32.0, 26.0, 20.0, 14.0]) {
      final long = x == 32 || x == 20;
      teeth
        ..moveTo(x, 1)
        ..lineTo(x - 1.2, 1 + (long ? 4.5 : 2.5))
        ..lineTo(x - 2.4, 1)
        ..moveTo(x - 2, 3 + open * (x - 4) / 29)
        ..lineTo(x - 3.2, 3 + open * (x - 4) / 29 - (long ? 3.5 : 2))
        ..lineTo(x - 4.4, 3 + open * (x - 4) / 29);
    }
    canvas.drawPath(teeth, Paint()..color = Colors.white);
    canvas.drawPath(lower, fill);
    canvas.drawPath(lower, edge..strokeWidth = 1.1);
    canvas.drawPath(upper, fill);
    canvas.drawPath(upper, edge);
    // The ridge over the eye and a nostril.
    canvas.drawPath(
      Path()
        ..moveTo(-2, -11)
        ..lineTo(4, -15)
        ..lineTo(7, -11)
        ..lineTo(12, -13)
        ..lineTo(14, -9),
      edge..strokeWidth = 1.4,
    );
    canvas.drawCircle(const Offset(35, -3), .9, Paint()..color = const Color(0xFF14060A));
    // A slanted eye.
    final eye = Path()
      ..moveTo(3, -7)
      ..quadraticBezierTo(8, -11, 13, -8)
      ..quadraticBezierTo(8, -5.5, 3, -7)
      ..close();
    canvas.drawPath(eye, Paint()..color = eyeColor.withValues(alpha: .8)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3));
    canvas.drawPath(eye, Paint()..color = eyeColor);
    canvas.drawLine(const Offset(8.5, -9.5), const Offset(8, -6.2), Paint()..color = const Color(0xFF14060A)..strokeWidth = 1);
    // A spiky beard under the jaw.
    final beard = Path();
    for (var k = 0; k < 4; k++) {
      final x = 14.0 - k * 5;
      beard
        ..moveTo(x, 9 + open * .4)
        ..lineTo(x - 7, 17 + k * 1.5 + open * .4 - wave)
        ..lineTo(x - 3, 9 + open * .3);
    }
    canvas.drawPath(beard, Paint()..color = coreColor.withValues(alpha: .85));
    // Long barbels from the nose, flowing back along the body.
    final barbel = Paint()
      ..color = coreColor.withValues(alpha: .85)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(
      Path()
        ..moveTo(34, -3)
        ..cubicTo(26, -18, 6, -20 + 4 * wave, -26, -12 - 5 * wave)
        ..moveTo(33, 0)
        ..cubicTo(28, 14 + open, 4, 18 - 4 * wave, -30, 16 + 6 * wave),
      barbel,
    );
    canvas.restore();
    // What it trails.
    final random = Random(23);
    switch (kind) {
      case _DragonKind.water:
        // Spray: streaks and drops flung off the body.
        for (var i = 0; i < 26; i++) {
          final at = random.nextDouble(), phase = random.nextDouble();
          final p = (time * 4 + phase) % 1;
          final idx = (at * points * .9).round();
          final side = random.nextBool() ? 1.0 : -1.0;
          final from = spine[idx] + normals[idx] * side * (widthAt(idx / points) + p * 26 * scale);
          final dir = normals[idx] * side;
          canvas.drawLine(
            from,
            from + dir * 6 * scale + Offset(-dir.dy, dir.dx) * 3 * scale,
            Paint()
              ..color = coreColor.withValues(alpha: .7 * (1 - p))
              ..strokeWidth = 1.4 * scale
              ..strokeCap = StrokeCap.round,
          );
        }
      case _DragonKind.fire:
        // Embers drifting up off the body.
        for (var i = 0; i < 30; i++) {
          final at = random.nextDouble(), phase = random.nextDouble();
          final p = (time * 3 + phase) % 1;
          final idx = (at * points).round().clamp(0, points);
          final from = spine[idx] + Offset((random.nextDouble() - .5) * 20 * scale, -p * 50 * scale);
          canvas.drawCircle(
            from,
            1.6 * scale,
            Paint()
              ..color = (random.nextBool() ? coreColor : const Color(0xFFFF6A2A)).withValues(alpha: 1 - p)
              ..maskFilter = MaskFilter.blur(BlurStyle.normal, .8 * scale),
          );
        }
      case _DragonKind.lightning:
        // Crackles jumping off the body, new ones 12 times a second.
        final frame = (time * 72).floor();
        final r = Random(frame * 37 + 1);
        final crackle = Path();
        for (var i = 0; i < 4; i++) {
          final idx = r.nextInt(points);
          var at = spine[idx];
          final out = normals[idx] * (r.nextBool() ? 1 : -1);
          crackle.moveTo(at.dx, at.dy);
          for (var k = 0; k < 5; k++) {
            at += out * (6 + r.nextDouble() * 6) * scale + Offset(-out.dy, out.dx) * (r.nextDouble() - .5) * 14 * scale;
            crackle.lineTo(at.dx, at.dy);
          }
        }
        canvas.drawPath(
          crackle,
          Paint()
            ..color = glowColor
            ..style = PaintingStyle.stroke
            ..strokeWidth = 4 * scale
            ..maskFilter = MaskFilter.blur(BlurStyle.normal, 3 * scale),
        );
        canvas.drawPath(
          crackle,
          Paint()
            ..color = Colors.white
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1 * scale,
        );
    }
  }

  /// Glowing petals of light in one colour, drifting and turning in a soft haze, with big out-of-focus lights.
  void _glowPetals(Canvas canvas, Size size, Color color) {
    final scale = _scale(size);
    final light = Color.lerp(color, Colors.white, .65)!;
    final random = Random(31);
    // The haze: two big soft patches drifting slowly.
    for (var i = 0; i < 2; i++) {
      final c = Offset(
        size.width * (.3 + .4 * i + .12 * sin((time + i * .5) * 2 * pi)),
        size.height * (.45 + .25 * i + .08 * cos((time + i * .3) * 2 * pi)),
      );
      final r = size.shortestSide * .55;
      canvas.drawCircle(
        c,
        r,
        Paint()
          ..shader = RadialGradient(colors: [color.withValues(alpha: .28), color.withValues(alpha: 0)])
              .createShader(Rect.fromCircle(center: c, radius: r)),
      );
    }
    // Out-of-focus lights.
    for (var i = 0; i < 8; i++) {
      final x0 = random.nextDouble(), y0 = random.nextDouble(), phase = random.nextDouble();
      final c = Offset(x0 * size.width + sin((time + phase) * 2 * pi) * 10 * scale, y0 * size.height);
      final r = (8 + random.nextDouble() * 12) * scale;
      canvas.drawCircle(
        c,
        r,
        Paint()
          ..color = color.withValues(alpha: .14 + .1 * sin((time * 2 + phase) * 2 * pi))
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, r * .4),
      );
    }
    // Petals: pointed at both ends, turning as they drift up and sideways, flickering a little.
    final count = (size.width * size.height / 3500).clamp(10, 50).round();
    for (var i = 0; i < count; i++) {
      final x0 = random.nextDouble(), y0 = random.nextDouble(), phase = random.nextDouble();
      final speed = 1 + random.nextInt(2);
      final y = (1 - ((y0 + time * speed) % 1)) * (size.height + 20) - 10;
      final x = x0 * size.width + sin((time * speed + phase) * 2 * pi) * 18 * scale;
      final len = (5 + random.nextDouble() * 7) * scale;
      final turn = phase * 2 * pi + time * 2 * pi * (random.nextBool() ? 1 : -1);
      final squash = .35 + .3 * cos(turn * 2).abs(); // seen edge-on now and then
      final alpha = .55 + .45 * sin((time * 6 + phase) * 2 * pi).abs();
      canvas.save();
      canvas.translate(x, y);
      canvas.rotate(turn);
      final petal = Path()
        ..moveTo(-len, 0)
        ..quadraticBezierTo(0, -len * squash, len, 0)
        ..quadraticBezierTo(0, len * squash, -len, 0)
        ..close();
      canvas.drawPath(petal, Paint()..color = color.withValues(alpha: .8 * alpha)..maskFilter = MaskFilter.blur(BlurStyle.normal, 3 * scale));
      canvas.drawPath(petal, Paint()..color = light.withValues(alpha: alpha));
      canvas.restore();
    }
  }

  /// Rain on a grey day, anime style: the card washed grey, dark clouds drifting over the top, thin streaks of rain
  /// near and far, and ripples where it lands.
  void _sadRain(Canvas canvas, Size size) {
    final scale = _scale(size);
    final rect = Offset.zero & size;
    canvas.drawRect(rect, Paint()..color = const Color(0xFF7E848C).withValues(alpha: .2));
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0x66202226), Color(0x00202226), Color(0x33101114)],
        ).createShader(rect),
    );
    final random = Random(41);
    // Clouds.
    for (var i = 0; i < 7; i++) {
      final x0 = random.nextDouble(), y0 = random.nextDouble();
      final x = ((x0 + time) % 1.3 - .15) * size.width;
      final y = size.height * (.02 + y0 * .22);
      final w = (90 + random.nextDouble() * 80) * scale;
      canvas.drawOval(
        Rect.fromCenter(center: Offset(x, y), width: w, height: w * .4),
        Paint()
          ..color = Color.lerp(const Color(0xFF2A2C30), const Color(0xFF55595F), random.nextDouble())!.withValues(alpha: .45)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, w * .2),
      );
    }
    // Rain: far (faint, short) and near (longer, brighter).
    for (final (count, len, width, alpha, speeds) in [(70, 14.0, .8, .22, 5), (30, 34.0, 1.2, .38, 3)]) {
      final paint = Paint()
        ..color = const Color(0xFFDDE2E8).withValues(alpha: alpha)
        ..strokeWidth = width * scale
        ..strokeCap = StrokeCap.round;
      final n = (count * size.width / 360).round().clamp(10, count * 2);
      for (var i = 0; i < n; i++) {
        final x0 = random.nextDouble(), y0 = random.nextDouble();
        final speed = speeds + random.nextInt(2);
        final l = len * scale * (.7 + random.nextDouble() * .6);
        final y = ((y0 + time * speed) % 1) * (size.height + l * 2) - l;
        final x = x0 * size.width - y / size.height * 6 * scale;
        canvas.drawLine(Offset(x, y), Offset(x - 1.5 * scale, y + l), paint);
      }
    }
    // Ripples along the bottom.
    for (var i = 0; i < 8; i++) {
      final x0 = random.nextDouble(), phase = random.nextDouble();
      final p = (time * 4 + phase) % 1;
      final c = Offset(x0 * size.width, size.height * (.9 + random.nextDouble() * .08));
      canvas.drawOval(
        Rect.fromCenter(center: c, width: (4 + 22 * p) * scale, height: (1.5 + 6 * p) * scale),
        Paint()
          ..color = const Color(0xFFDDE2E8).withValues(alpha: .4 * (1 - p))
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1 * scale,
      );
    }
  }

  /// Black flames, anime style: tattered black flames rising up the sides of the card against a bright haze of
  /// [haze] (white for the classic look), flickering frame by frame, with flakes of black ash.
  void _darkFlames(Canvas canvas, Size size, Color haze) {
    final scale = _scale(size);
    const frames = 72; // 12 a second over the 6-second loop
    final frame = (time * frames).floor() % frames;
    final t = frame / frames;
    // The bright haze behind them, strongest at the sides and bottom.
    for (final side in [0.0, 1.0]) {
      final c = Offset(size.width * side, size.height * .65);
      final r = size.longestSide * .6;
      canvas.drawCircle(
        c,
        r,
        Paint()
          ..shader = RadialGradient(colors: [haze.withValues(alpha: .7), haze.withValues(alpha: .25), haze.withValues(alpha: 0)], stops: const [0, .5, 1])
              .createShader(Rect.fromCircle(center: c, radius: r)),
      );
    }
    final floor = Rect.fromLTRB(0, size.height * .7, size.width, size.height);
    canvas.drawRect(
      floor,
      Paint()
        ..shader = LinearGradient(begin: Alignment.bottomCenter, end: Alignment.topCenter, colors: [haze.withValues(alpha: .5), haze.withValues(alpha: 0)])
            .createShader(floor),
    );
    // A tattered flame: a lumpy blob with a ragged edge, drawn out upwards into a point.
    Path wisp(Offset c, double rx, double ry, double seed) {
      final path = Path();
      const steps = 30;
      for (var j = 0; j <= steps; j++) {
        final a = j / steps * 2 * pi;
        final ripple = 1 + .3 * sin(2 * a + seed * 7 + t * 2 * pi * 3) + .18 * sin(5 * a - seed * 5 + t * 2 * pi * 5) +
            .1 * sin(9 * a + seed * 3 - t * 2 * pi * 6);
        final up = sin(a) < 0 ? 1 + .5 * pow(-sin(a), 2) : 1.0;
        final pt = c + Offset(cos(a) * rx * ripple, sin(a) * ry * ripple * up);
        j == 0 ? path.moveTo(pt.dx, pt.dy) : path.lineTo(pt.dx, pt.dy);
      }
      return path..close();
    }

    final random = Random(43);
    const ink = Color(0xFF0B0A0D);
    final soft = Paint()
      ..color = ink.withValues(alpha: .5)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, 8 * scale);
    final solid = Paint()..color = ink.withValues(alpha: .94);
    final all = Path();
    final columns = (size.width / (52 * scale)).ceil().clamp(4, 14);
    for (var c = 0; c < columns; c++) {
      final x0 = (c + .5) / columns + (random.nextDouble() - .5) * .5 / columns;
      final edge = (x0 - .5).abs() * 2;
      if (edge < .35) continue; // the middle stays clear
      final tall = size.height * (.35 + .75 * pow(edge, 1.5)) * (.8 + random.nextDouble() * .4);
      final speed = 2 + random.nextInt(2), phase = random.nextDouble();
      final width = (34 + random.nextDouble() * 22) * scale;
      for (var k = 0; k < 4; k++) {
        final h = (k / 4 + t * speed + phase) % 1;
        final y = size.height + 10 * scale - h * tall;
        // They lean inwards as they rise, licking towards the middle.
        final inward = x0 < .5 ? 1 : -1;
        final x = x0 * size.width + inward * h * 40 * scale + sin((h * 1.3 + phase + t * speed) * 2 * pi) * 18 * scale;
        final grow = h < .1 ? h / .1 : 1 - (h - .1) / .9 * .8;
        final shape = wisp(Offset(x, y), width * grow * .9, width * 1.1 * grow, c * 17.0 + k);
        all.addPath(shape, Offset.zero);
      }
    }
    // All of them at once: one blur for the soft edge, not one for each flame.
    canvas.drawPath(all, soft);
    canvas.drawPath(all, solid);
    // Ash: small black flakes drifting up and sideways, new each frame.
    final ash = Random(frame * 29 + 7);
    for (var i = 0; i < 16; i++) {
      final at = Offset(ash.nextDouble() * size.width, ash.nextDouble() * size.height);
      final r = (1.5 + ash.nextDouble() * 2.5) * scale;
      canvas.save();
      canvas.translate(at.dx, at.dy);
      canvas.rotate(ash.nextDouble() * pi);
      canvas.drawRect(Rect.fromCenter(center: Offset.zero, width: r * 2, height: r), Paint()..color = ink.withValues(alpha: .85));
      canvas.restore();
    }
  }

  /// A menacing glare that blows up: darkness closing in from the edges, a glowing red eye-light that charges up
  /// (sparks pulled into it, the flare growing), a flash, then a red explosion (a hard-edged anime fireball, a
  /// shockwave, streaks flying out, smoke), which dies back to the dark and the eye again. Once per loop.
  void _redGlare(Canvas canvas, Size size) {
    final scale = _scale(size);
    final rect = Offset.zero & size;
    const charge = .45, burst = .5, fade = .82; // where each part starts in the loop
    final center = Offset(size.width * .62, size.height * .58);
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          radius: .85,
          colors: const [Color(0x00000000), Color(0x8C000000), Color(0xE6000000)],
          stops: const [.35, .75, 1],
        ).createShader(rect),
    );
    final random = Random(47);
    // Ash drifting up the whole time.
    for (var i = 0; i < 20; i++) {
      final x0 = random.nextDouble(), y0 = random.nextDouble(), phase = random.nextDouble();
      final y = (1 - ((y0 + time) % 1)) * size.height;
      final x = x0 * size.width + sin((time * 2 + phase) * 2 * pi) * 12 * scale;
      canvas.drawCircle(Offset(x, y), (.8 + random.nextDouble() * 1.2) * scale, Paint()..color = const Color(0xFFD8D4CE).withValues(alpha: .45));
    }
    void eye(double strength, double grow) {
      if (strength <= 0) return;
      final pulse = .75 + .25 * sin(time * 14 * 2 * pi);
      canvas.drawCircle(
        center,
        44 * scale * grow,
        Paint()
          ..color = const Color(0xFFFF1A1A).withValues(alpha: .35 * pulse * strength)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, 26 * scale * grow),
      );
      canvas.drawOval(
        Rect.fromCenter(center: center, width: 190 * scale * grow, height: (5 + 3 * (grow - 1)) * scale),
        Paint()
          ..color = const Color(0xFFFF3030).withValues(alpha: .8 * pulse * strength)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, 2.5 * scale),
      );
      canvas.drawCircle(
        center,
        11 * scale * grow,
        Paint()
          ..color = const Color(0xFFFF2020).withValues(alpha: strength)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, 4 * scale),
      );
      canvas.drawCircle(center, 4.5 * scale * grow, Paint()..color = const Color(0xFFFFD6D6).withValues(alpha: strength));
    }

    if (time < charge) {
      // The eye, charging: after a calm start it grows, and sparks are pulled into it.
      final p = time / charge;
      final build = p < .4 ? 0.0 : (p - .4) / .6;
      eye(1, 1 + build * 1.2);
      if (build > 0) {
        for (var i = 0; i < 24; i++) {
          final angle = random.nextDouble() * 2 * pi, phase = random.nextDouble();
          final q = (build * 3 + phase) % 1; // 0 far out, 1 at the eye
          final dist = (1 - q) * (60 + random.nextDouble() * 80) * scale;
          final at = center + Offset(cos(angle), sin(angle)) * dist;
          final to = center + Offset(cos(angle), sin(angle)) * (dist + 10 * scale);
          canvas.drawLine(
            at,
            to,
            Paint()
              ..color = const Color(0xFFFF4040).withValues(alpha: build * sin(q * pi))
              ..strokeWidth = 1.5 * scale
              ..strokeCap = StrokeCap.round,
          );
        }
      }
      return;
    }
    if (time < burst) {
      // The flash.
      final p = (time - charge) / (burst - charge);
      eye(1 - p, 2.2 + p * 2);
      canvas.drawRect(rect, Paint()..color = Color.lerp(const Color(0xFFFFFFFF), const Color(0xFFFF2A2A), p)!.withValues(alpha: .75 * (1 - p * .4)));
      return;
    }
    // The explosion, and its smoke dying away.
    final p = (time - burst) / (1 - burst); // 0 to 1 over the rest of the loop
    final fadeOut = time < fade ? 1.0 : 1 - (time - fade) / (1 - fade);
    final reach = size.longestSide * .55 * (1 - pow(1 - min(p * 2.2, 1), 3)); // fast, then slowing
    // Red tint over the card while it's going off.
    canvas.drawRect(rect, Paint()..color = const Color(0xFFB00010).withValues(alpha: .3 * (1 - p)));
    // Smoke: dark lumps pushed out with the blast.
    for (var i = 0; i < 12; i++) {
      final angle = i / 12 * 2 * pi + random.nextDouble() * .4;
      final dist = reach * (.55 + random.nextDouble() * .4);
      final r = (24 + random.nextDouble() * 24) * scale * (.6 + p);
      canvas.drawCircle(
        center + Offset(cos(angle), sin(angle)) * dist,
        r,
        Paint()
          ..color = const Color(0xFF1A0A0C).withValues(alpha: .6 * fadeOut)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, r * .5),
      );
    }
    // The shockwave.
    if (p < .6) {
      final q = p / .6;
      canvas.drawCircle(
        center,
        reach * 1.15,
        Paint()
          ..color = const Color(0xFFFFB0B0).withValues(alpha: .7 * (1 - q))
          ..style = PaintingStyle.stroke
          ..strokeWidth = (8 * (1 - q) + 1) * scale
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, 3 * scale),
      );
    }
    // Streaks flying out.
    if (p < .5) {
      final q = p / .5;
      for (var i = 0; i < 22; i++) {
        final angle = random.nextDouble() * 2 * pi;
        final dir = Offset(cos(angle), sin(angle));
        final from = center + dir * reach * (.3 + q * .9);
        canvas.drawLine(
          from,
          from + dir * (30 + random.nextDouble() * 40) * scale * (1 - q),
          Paint()
            ..color = (i.isEven ? const Color(0xFFFF3030) : const Color(0xFFFFD0A0)).withValues(alpha: 1 - q)
            ..strokeWidth = 2 * scale
            ..strokeCap = StrokeCap.round,
        );
      }
    }
    // The fireball: hard-edged layers (dark red, red, orange, white), its edge boiling frame by frame, burning down.
    final frame = (time * 72).floor();
    final burn = (1 - p * 1.25).clamp(0.0, 1.0);
    if (burn > 0) {
      for (final (color, shrink) in [
        (const Color(0xFF7A0010), 1.0),
        (const Color(0xFFE0141E), .78),
        (const Color(0xFFFF7A2A), .52),
        (const Color(0xFFFFF0E0), .28),
      ]) {
        final r = reach * .62 * shrink * (.5 + .5 * burn);
        final ball = Path();
        const steps = 26;
        final wobble = Random(frame * 13 + (shrink * 100).round());
        for (var j = 0; j <= steps; j++) {
          final a = j / steps * 2 * pi;
          final rr = r * (1 + (wobble.nextDouble() - .5) * .28 + .12 * sin(5 * a + frame * .7));
          final pt = center + Offset(cos(a), sin(a)) * rr;
          j == 0 ? ball.moveTo(pt.dx, pt.dy) : ball.lineTo(pt.dx, pt.dy);
        }
        ball.close();
        canvas.drawPath(ball, Paint()..color = color.withValues(alpha: burn.clamp(0, 1) * (shrink == 1 ? .9 : 1)));
      }
    }
    // Sparks still falling after it's gone off.
    for (var i = 0; i < 16; i++) {
      final angle = random.nextDouble() * 2 * pi, speed = .6 + random.nextDouble() * .6;
      final at = center + Offset(cos(angle), sin(angle)) * reach * speed + Offset(0, p * p * 60 * scale);
      canvas.drawCircle(at, 1.6 * scale, Paint()..color = const Color(0xFFFF6040).withValues(alpha: fadeOut * (1 - p * .5)));
    }
    // The eye coming back at the end.
    if (time > fade) eye((time - fade) / (1 - fade), 1);
  }

  /// Soft grey puffs rising from the bottom, growing and fading as they go.
  void _smoke(Canvas canvas, Size size) {
    final scale = _scale(size);
    final random = Random(5);
    final count = (size.width * size.height / 9000).clamp(6, 26).round();
    for (var i = 0; i < count; i++) {
      final x0 = random.nextDouble(), phase = random.nextDouble(), shade = random.nextDouble();
      final p = (time + phase) % 1;
      final r = (16 + 34 * p) * scale;
      final y = size.height + r - p * (size.height + r * 2);
      final x = x0 * size.width + sin((p * 1.5 + phase) * 2 * pi) * 18 * scale + p * 16 * scale;
      final alpha = sin(p * pi) * .2;
      canvas.drawCircle(
        Offset(x, y),
        r,
        Paint()
          ..color = Color.lerp(const Color(0xFF8C8C96), const Color(0xFFD6D6DE), shade)!.withValues(alpha: alpha)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, r * .6),
      );
    }
  }


  /// Cartoon puffs rising from the bottom: little clouds (a few bumps) in flat grey with an ink outline, growing
  /// and fading as they go, moved frame by frame.
  void _inkSmoke(Canvas canvas, Size size) {
    final scale = _scale(size);
    final random = Random(5);
    final t = _stepped;
    final count = (size.width * size.height / 12000).clamp(5, 18).round();
    for (var i = 0; i < count; i++) {
      final x0 = random.nextDouble(), phase = random.nextDouble(), shade = random.nextDouble();
      final p = (t + phase) % 1;
      final r = (10 + 22 * p) * scale;
      final y = size.height + r - p * (size.height + r * 2);
      final x = x0 * size.width + sin((p * 1.5 + phase) * 2 * pi) * 18 * scale + p * 16 * scale;
      final alpha = sin(p * pi);
      final wobble = Random(_frame * 71 + i);
      var puff = Path();
      for (final (dx, dy, k) in [(-.55, .2, .62), (.5, .25, .58), (0.0, -.15, .8), (-.1, .35, .6)]) {
        final c = Offset(x + dx * r + (wobble.nextDouble() - .5) * 2 * scale, y + dy * r + (wobble.nextDouble() - .5) * 2 * scale);
        puff = Path.combine(PathOperation.union, puff, Path()..addOval(Rect.fromCircle(center: c, radius: r * k)));
      }
      canvas.drawPath(
        puff,
        Paint()..color = Color.lerp(const Color(0xFF9A9AA6), const Color(0xFFDCDCE4), shade)!.withValues(alpha: .55 * alpha),
      );
      canvas.drawPath(puff, _inkLine(2.2 * scale, .8 * alpha));
    }
  }

  /// Flames licking up from the bottom, drawn like a cartoon: flat colours with an ink outline that "boils" (the
  /// lines wobble a little from frame to frame, a few frames a second, like hand-drawn animation), and sparks rising.
  void _fire(Canvas canvas, Size size) {
    final scale = _scale(size);
    final glow = Rect.fromLTRB(0, size.height * .6, size.width, size.height);
    canvas.drawRect(
      glow,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [const Color(0xFFFF5A00).withValues(alpha: .3), const Color(0x00FF5A00)],
        ).createShader(glow),
    );
    const yellow = Color(0xFFFFE08A), orange = Color(0xFFFF8A1A), red = Color(0xFFE5401A), ink = _inkColor;
    // Drawn frame by frame, not smoothly: that's what makes it look hand-drawn. The loop still joins up.
    final frame = _frame;
    final t = _stepped;
    final random = Random(9);
    final gap = 30 * scale;
    final tongues = (size.width / gap).ceil() + 1;
    final base = size.height * .15;
    final flames = [
      for (var i = 0; i < tongues; i++)
        (
          x: i * gap + (random.nextDouble() - .5) * gap * .5,
          tall: .7 + random.nextDouble() * .6,
          beat: 2 + random.nextInt(3),
          phase: random.nextDouble(),
          lean: random.nextBool() ? 1.0 : -1.0,
        ),
    ];
    final bottom = size.height + 4 * scale;
    // One flame: a teardrop with wavy sides and a curled tip, its points nudged a little each frame.
    Path tongue(double x, double h, double w, double sway, double lean, Random wobble) {
      double j() => (wobble.nextDouble() - .5) * 2.4 * scale;
      final tip = Offset(x + sway + lean * w * .35 + j(), bottom - h + j());
      return Path()
        ..moveTo(x - w + j(), bottom)
        ..cubicTo(x - w * 1.15 + j(), bottom - h * .3, x - w * .2 + j(), bottom - h * .45, x - w * .55 + j(), bottom - h * .62 + j())
        ..cubicTo(x - w * .7 + j(), bottom - h * .78, tip.dx - lean * w * .5 + j(), tip.dy + h * .12, tip.dx, tip.dy)
        ..cubicTo(tip.dx + lean * w * .1 + j(), tip.dy + h * .25, x + w * .6 + j(), bottom - h * .5, x + w * .5 + j(), bottom - h * .35 + j())
        ..cubicTo(x + w * .9 + j(), bottom - h * .3, x + w * 1.1 + j(), bottom - h * .15, x + w + j(), bottom)
        ..close();
    }

    final outline = Paint()
      ..color = ink.withValues(alpha: .85)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2 * scale
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    for (final (color, height, width) in [(red, 1.0, 1.0), (orange, .68, .66), (yellow, .38, .4)]) {
      final fill = Paint()..color = color;
      for (var i = 0; i < flames.length; i++) {
        final f = flames[i];
        final flicker = .78 + .22 * sin((t * f.beat + f.phase) * 2 * pi);
        final h = base * f.tall * flicker * height;
        final w = gap * .62 * width;
        final sway = sin((t * (f.beat - 1) + f.phase * 2) * 2 * pi) * 4 * scale;
        final path = tongue(f.x, h, w, sway, f.lean, Random(frame * 977 + i * 31 + (height * 10).round()));
        canvas.drawPath(path, fill);
        canvas.drawPath(path, outline);
      }
    }
    // Sparks: little inked diamonds, on the same frames as the flames.
    final sparks = (size.width / 34).clamp(3, 16).round();
    for (var i = 0; i < sparks; i++) {
      final x0 = random.nextDouble(), phase = random.nextDouble();
      final p = (t + phase) % 1;
      final y = size.height - p * size.height * .6;
      final x = x0 * size.width + sin((p * 3 + phase) * 2 * pi) * 10 * scale;
      final r = 3 * scale * (1 - p * .6);
      final spark = Path()
        ..moveTo(x, y - r)
        ..lineTo(x + r * .6, y)
        ..lineTo(x, y + r)
        ..lineTo(x - r * .6, y)
        ..close();
      canvas.drawPath(spark, Paint()..color = yellow.withValues(alpha: 1 - p));
      canvas.drawPath(
        spark,
        Paint()
          ..color = ink.withValues(alpha: (1 - p) * .8)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2 * scale
          ..strokeJoin = StrokeJoin.round,
      );
    }
  }

  /// Cartoon waves along the bottom: flat blue bands with an ink outline along their tops, moved frame by frame,
  /// and inked bubbles rising.
  void _water(Canvas canvas, Size size) {
    final scale = _scale(size);
    final t = _stepped;
    final wobble = Random(_frame * 17);
    Path wave(double level, double amp, double length, double shift, {bool open = false}) {
      final path = Path();
      for (var x = -4.0; x <= size.width + 8; x += 8) {
        final y = level + sin((x / length + shift) * 2 * pi) * amp + (wobble.nextDouble() - .5) * 1.4 * scale;
        x < 0 ? path.moveTo(x, y) : path.lineTo(x, y);
      }
      if (open) return path;
      return path
        ..lineTo(size.width + 8, size.height + 4)
        ..lineTo(-4, size.height + 4)
        ..close();
    }

    final back = (level: size.height * .83, amp: 7 * scale, length: 220 * scale, shift: -t * 2);
    final front = (level: size.height * .88, amp: 6 * scale, length: 160 * scale, shift: t * 3);
    canvas.drawPath(wave(back.level, back.amp, back.length, back.shift), Paint()..color = const Color(0xFF2386C4).withValues(alpha: .75));
    canvas.drawPath(wave(back.level, back.amp, back.length, back.shift, open: true), _inkLine(2 * scale, .7));
    canvas.drawPath(wave(front.level, front.amp, front.length, front.shift), Paint()..color = const Color(0xFF3FB4EC));
    final top = wave(front.level, front.amp, front.length, front.shift, open: true);
    canvas.drawPath(top, _inkLine(2.2 * scale));
    // A white highlight just under the front wave's top, like a doodled shine.
    canvas.save();
    canvas.translate(0, 4 * scale);
    canvas.drawPath(
      top,
      Paint()
        ..color = Colors.white.withValues(alpha: .6)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6 * scale
        ..strokeCap = StrokeCap.round,
    );
    canvas.restore();
    // Bubbles.
    final random = Random(13);
    final count = (size.width / 26).clamp(4, 20).round();
    for (var i = 0; i < count; i++) {
      final x0 = random.nextDouble(), phase = random.nextDouble();
      final speed = 1 + random.nextInt(2);
      final p = (t * speed + phase) % 1;
      final r = (2.5 + random.nextDouble() * 3) * scale;
      final y = size.height + r - p * size.height * .55;
      final x = x0 * size.width + sin((p * 3 + phase) * 2 * pi) * 5 * scale;
      final alpha = p < .1 ? p / .1 : 1 - (p - .1) / .9;
      final c = Offset(x, y);
      canvas.drawCircle(c, r, Paint()..color = const Color(0xFFBFEAFF).withValues(alpha: .35 * alpha));
      canvas.drawCircle(c, r, _inkLine(1.4 * scale, .7 * alpha));
      canvas.drawCircle(c + Offset(-r * .35, -r * .35), r * .25, Paint()..color = Colors.white.withValues(alpha: .9 * alpha));
    }
  }

  /// A die in the top right corner that tumbles in when the card opens and lands on [face].
  void _dice(Canvas canvas, Size size) {
    final scale = _scale(size);
    final side = 38 * scale;
    final ease = Curves.easeOutCubic.transform(roll);
    // It rolls in from the left along the banner, spinning, with a bounce or two, and settles in the corner.
    final rest = Offset(size.width - side * .9, side * .9);
    final from = Offset(size.width - side * 5, side * .9);
    final bounce = (1 - roll) * (sin(roll * 3 * pi)).abs() * side * .8;
    final center = Offset.lerp(from, rest, ease)! - Offset(0, bounce);
    final angle = (1 - ease) * 3 * pi;
    // While it tumbles, the faces flicker; it shows its own face once it's nearly still.
    final shown = roll > .8 ? face : (Random((roll * 14).floor() + face * 17).nextInt(6) + 1);
    canvas.save();
    canvas.translate(center.dx, center.dy);
    // Shadow.
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(0, side * .12 + bounce), width: side * .95, height: side * .95),
        Radius.circular(side * .2),
      ),
      Paint()
        ..color = Colors.black.withValues(alpha: .45)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, side * .12),
    );
    canvas.rotate(angle);
    final body = RRect.fromRectAndRadius(Rect.fromCenter(center: Offset.zero, width: side, height: side), Radius.circular(side * .2));
    canvas.drawRRect(
      body,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFFFFFFF), Color(0xFFDADAE2)],
        ).createShader(body.outerRect),
    );
    canvas.drawRRect(
      body,
      Paint()
        ..color = Colors.black.withValues(alpha: .15)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1 * scale,
    );
    // Pips, on a 3 by 3 grid (-1, 0, 1).
    const pips = {
      1: [(0, 0)],
      2: [(-1, -1), (1, 1)],
      3: [(-1, -1), (0, 0), (1, 1)],
      4: [(-1, -1), (1, -1), (-1, 1), (1, 1)],
      5: [(-1, -1), (1, -1), (0, 0), (-1, 1), (1, 1)],
      6: [(-1, -1), (1, -1), (-1, 0), (1, 0), (-1, 1), (1, 1)],
    };
    final pip = Paint()..color = shown == 1 ? const Color(0xFFD7263D) : const Color(0xFF1A1A22);
    final gap = side * .27, r = side * (shown == 1 ? .13 : .085);
    for (final (x, y) in pips[shown]!) {
      canvas.drawCircle(Offset(x * gap, y * gap), r, pip);
    }
    canvas.restore();
  }

  static final _glyphs = <(String, int, double), TextPainter>{};

  /// [text] in [color], [size] high, centred on [at].
  static void _glyph(Canvas canvas, String text, Color color, double size, Offset at) {
    final key = (text, color.toARGB32(), (size * 4).round() / 4);
    if (_glyphs.length >= 300 && !_glyphs.containsKey(key)) {
      _glyphs.remove(_glyphs.keys.first)!.dispose();
    }
    final painter = _glyphs[key] ??= TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(color: color, fontSize: key.$3, fontWeight: FontWeight.w800, height: 1),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    painter.paint(canvas, at - Offset(painter.width / 2, painter.height / 2));
  }

  static const _slotSymbols = ['7', '★', '♦', '♥', '♣', '\$'];
  static const _slotColors = [
    Color(0xFFE3263A),
    Color(0xFFE8A800),
    Color(0xFF2F8FE8),
    Color(0xFFE3263A),
    Color(0xFF2E2E36),
    Color(0xFF2EAE5A),
  ];

  static List<int> _reels(int seed) {
    final random = Random(seed);
    final jackpot = random.nextInt(4) == 0;
    return [for (var i = 0; i < 3; i++) jackpot ? 0 : random.nextInt(_slotSymbols.length)];
  }

  static bool _won(List<int> reels) => reels[0] == reels[1] && reels[1] == reels[2];

  /// A little slot machine in the top right corner: its three reels spin when the card opens and stop one by one.
  /// Now and then it's three sevens (or any three alike), and the machine glows.
  void _slots(Canvas canvas, Size size) {
    final scale = _scale(size);
    final rw = 16 * scale, rh = 22 * scale, gap = 3 * scale, pad = 4 * scale;
    final box = Rect.fromLTWH(size.width - (rw * 3 + gap * 2 + pad * 2) - 8 * scale, 8 * scale, rw * 3 + gap * 2 + pad * 2, rh + pad * 2);
    final finals = _reels(seed);
    final won = _won(finals);
    if (won && roll >= 1) {
      final pulse = .5 + .5 * sin(time * 6 * 2 * pi);
      canvas.drawRRect(
        RRect.fromRectAndRadius(box.inflate(3 * scale), Radius.circular(8 * scale)),
        Paint()
          ..color = const Color(0xFFFFD36B).withValues(alpha: .35 + .4 * pulse)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, 8 * scale),
      );
    }
    canvas.drawRRect(
      RRect.fromRectAndRadius(box.shift(Offset(0, 2 * scale)), Radius.circular(6 * scale)),
      Paint()
        ..color = Colors.black.withValues(alpha: .45)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, 4 * scale),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(box, Radius.circular(6 * scale)),
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFFFE39A), Color(0xFFB8860B)],
        ).createShader(box),
    );
    for (var i = 0; i < 3; i++) {
      final reel = Rect.fromLTWH(box.left + pad + i * (rw + gap), box.top + pad, rw, rh);
      canvas.save();
      canvas.clipRRect(RRect.fromRectAndRadius(reel, Radius.circular(3 * scale)));
      canvas.drawRect(
        reel,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFFA8A8B2), Color(0xFFFFFFFF), Color(0xFFA8A8B2)],
          ).createShader(reel),
      );
      // The strip of symbols runs down past the window and stops on the reel's own symbol (at 100).
      final stop = .45 + i * .2;
      final e = Curves.easeOutBack.transform((roll / stop).clamp(0.0, 1.0));
      final at = 100 + (10 + i * 4) * (1 - e);
      for (var k = at.floor() - 1; k <= at.ceil() + 1; k++) {
        final symbol = k == 100 ? finals[i] : (k * 5 + i * 3 + seed) % _slotSymbols.length;
        final y = reel.center.dy + (k - at) * rh * .8;
        _glyph(canvas, _slotSymbols[symbol], _slotColors[symbol], 13 * scale, Offset(reel.center.dx, y));
      }
      canvas.restore();
    }
    canvas.drawLine(
      Offset(box.left + pad * .5, box.center.dy),
      Offset(box.right - pad * .5, box.center.dy),
      Paint()
        ..color = const Color(0xFFE3263A).withValues(alpha: .45)
        ..strokeWidth = 1 * scale,
    );
  }

  /// A royal flush dealt into a fan in the top right corner when the card opens: the cards slide in face down, then
  /// turn over one by one.
  void _cards(Canvas canvas, Size size) {
    final scale = _scale(size);
    final w = 20 * scale, h = 28 * scale, stem = 18 * scale;
    final suit = const ['♠', '♥', '♦', '♣'][seed % 4];
    final ink = suit == '♥' || suit == '♦' ? const Color(0xFFD7263D) : const Color(0xFF1A1A22);
    const ranks = ['10', 'J', 'Q', 'K', 'A'];
    final pivot = Offset(size.width - 40 * scale, 12 * scale + h + stem);
    final card = Rect.fromLTWH(-w / 2, -h - stem, w, h);
    final corner = Radius.circular(3 * scale);
    for (var i = 0; i < 5; i++) {
      final p = Curves.easeOutCubic.transform(((roll - i * .1) / .4).clamp(0.0, 1.0));
      if (p <= 0) continue;
      final flip = ((roll - .7 - i * .05) / .12).clamp(0.0, 1.0);
      canvas.save();
      canvas.translate(pivot.dx - (1 - p) * 140 * scale, pivot.dy - (1 - p) * 10 * scale);
      canvas.rotate((i - 2) * .22 * p - (1 - p) * 1.2);
      canvas.drawRRect(
        RRect.fromRectAndCorners(card.shift(Offset(1 * scale, 2 * scale)), topLeft: corner, topRight: corner, bottomLeft: corner, bottomRight: corner),
        Paint()
          ..color = Colors.black.withValues(alpha: .4)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, 3 * scale),
      );
      // Turning over: narrow to nothing showing its back, then widen showing its face.
      canvas.translate(0, card.center.dy);
      canvas.scale(max((flip < .5 ? 1 - flip * 2 : flip * 2 - 1), .03), 1);
      canvas.translate(0, -card.center.dy);
      final shape = RRect.fromRectAndRadius(card, corner);
      if (flip < .5) {
        canvas.drawRRect(shape, Paint()..color = const Color(0xFFB0202E));
        canvas.drawRRect(
          shape.deflate(2 * scale),
          Paint()
            ..color = Colors.white.withValues(alpha: .7)
            ..style = PaintingStyle.stroke
            ..strokeWidth = .8 * scale,
        );
        _glyph(canvas, '◆', Colors.white.withValues(alpha: .6), 9 * scale, card.center);
      } else {
        canvas.drawRRect(shape, Paint()..color = Colors.white);
        canvas.drawRRect(
          shape,
          Paint()
            ..color = Colors.black.withValues(alpha: .2)
            ..style = PaintingStyle.stroke
            ..strokeWidth = .8 * scale,
        );
        _glyph(canvas, ranks[i], ink, 7 * scale, card.topLeft + Offset(5 * scale, 5.5 * scale));
        _glyph(canvas, suit, ink, 12 * scale, card.center + Offset(0, 2 * scale));
      }
      canvas.restore();
    }
  }

  static const _wheel = [0, 32, 15, 19, 4, 21, 2, 25, 17, 34, 6, 27, 13, 36, 11, 30, 8, 23, 10, 5, 24, 16, 33, 1, 20, 14, 31, 9, 22, 18, 29, 7, 28, 12, 35, 3, 26];
  static const _reds = {1, 3, 5, 7, 9, 12, 14, 16, 18, 19, 21, 23, 25, 27, 30, 32, 34, 36};

  static Color _pocket(int number) => number == 0
      ? const Color(0xFF1E9E4A)
      : _reds.contains(number)
      ? const Color(0xFFC8202F)
      : const Color(0xFF16161A);

  /// A roulette wheel in the top right corner, spun when the card opens: the ball runs round the other way, drops
  /// into a pocket, and the number shows under the wheel. Afterwards the wheel keeps turning slowly.
  void _roulette(Canvas canvas, Size size) {
    final scale = _scale(size);
    final radius = 24 * scale;
    final c = Offset(size.width - radius - 10 * scale, radius + 10 * scale);
    final e = Curves.easeOutCubic.transform(roll);
    final wheel = (time + e * 2) * 2 * pi;
    final n = _wheel.length, step = 2 * pi / n;
    canvas.drawCircle(
      c + Offset(0, 2 * scale),
      radius + 2 * scale,
      Paint()
        ..color = Colors.black.withValues(alpha: .5)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, 4 * scale),
    );
    final rim = Rect.fromCircle(center: c, radius: radius + 2 * scale);
    canvas.drawCircle(
      c,
      radius + 2 * scale,
      Paint()
        ..shader = const SweepGradient(
          colors: [Color(0xFF8B5A2B), Color(0xFFFFD36B), Color(0xFF8B5A2B), Color(0xFFFFD36B), Color(0xFF8B5A2B)],
        ).createShader(rim),
    );
    canvas.drawCircle(c, radius, Paint()..color = const Color(0xFF2A1A10));
    final outer = radius * .82, inner = radius * .5;
    final pocket = Paint();
    for (var i = 0; i < n; i++) {
      pocket.color = _pocket(_wheel[i]);
      canvas.drawArc(Rect.fromCircle(center: c, radius: outer), wheel + i * step - pi / 2 - step / 2, step, true, pocket);
    }
    canvas.drawCircle(
      c,
      outer,
      Paint()
        ..color = const Color(0xFFFFD36B).withValues(alpha: .6)
        ..style = PaintingStyle.stroke
        ..strokeWidth = .8 * scale,
    );
    final hub = Rect.fromCircle(center: c, radius: inner);
    canvas.drawCircle(
      c,
      inner,
      Paint()
        ..shader = const RadialGradient(colors: [Color(0xFFFFD36B), Color(0xFF8B5A2B), Color(0xFF3A2414)]).createShader(hub),
    );
    final spoke = Paint()
      ..color = const Color(0xFFFFE9A8)
      ..strokeWidth = 1.4 * scale
      ..strokeCap = StrokeCap.round;
    for (var k = 0; k < 4; k++) {
      final a = wheel + k * pi / 2;
      canvas.drawLine(c, c + Offset(cos(a), sin(a)) * inner * .7, spoke);
    }
    // The ball: round the outside the other way, then into its pocket, then round with the wheel.
    final win = seed % n;
    final eb = Curves.easeOutCubic.transform((roll / .85).clamp(0.0, 1.0));
    final angle = wheel + win * step - pi / 2 + (1 - eb) * 10 * pi;
    final drop = Curves.easeIn.transform(((roll - .5) / .35).clamp(0.0, 1.0));
    final track = radius * .91, rest = outer - 3 * scale;
    final bounce = drop > 0 && drop < 1 ? sin(drop * 3 * pi).abs() * (1 - drop) * 3 * scale : 0.0;
    final ball = c + Offset(cos(angle), sin(angle)) * (track + (rest - track) * drop + bounce);
    canvas.drawCircle(
      ball,
      2.4 * scale,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-.4, -.4),
          colors: const [Color(0xFFFFFFFF), Color(0xFFB8B8C2)],
        ).createShader(Rect.fromCircle(center: ball, radius: 2.4 * scale)),
    );
    if (roll > .9) {
      final number = _wheel[win];
      final alpha = ((roll - .9) / .1).clamp(0.0, 1.0);
      final label = RRect.fromRectAndRadius(
        Rect.fromCenter(center: c + Offset(0, radius + 11 * scale), width: 20 * scale, height: 13 * scale),
        Radius.circular(6.5 * scale),
      );
      canvas.drawRRect(label, Paint()..color = _pocket(number).withValues(alpha: alpha));
      canvas.drawRRect(
        label,
        Paint()
          ..color = const Color(0xFFFFD36B).withValues(alpha: .8 * alpha)
          ..style = PaintingStyle.stroke
          ..strokeWidth = .8 * scale,
      );
      _glyph(canvas, '$number', Colors.white.withValues(alpha: alpha), 8 * scale, label.center);
    }
  }

  /// A pixel-art scene, all in square blocks: clouds drifting across, stars twinkling and a coin spinning and bouncing
  /// along the bottom (its blocky border is the Pixel frame: [_pixelFrame]).
  void _pixels(Canvas canvas, Size size) {
    final p = max(2.0, (4 * _scale(size)).roundToDouble()); // one pixel of the art
    final paint = Paint()..isAntiAlias = false;
    void sprite(List<String> rows, Offset at, Map<String, Color> colours, {double alpha = 1, double squeeze = 1}) {
      final width = rows.first.length;
      for (var y = 0; y < rows.length; y++) {
        for (var x = 0; x < width; x++) {
          final c = colours[rows[y][x]];
          if (c == null) continue;
          paint.color = c.withValues(alpha: c.a * alpha);
          final left = at.dx + ((x - width / 2) * squeeze + width / 2) * p;
          canvas.drawRect(Rect.fromLTWH(left.floorToDouble(), at.dy + y * p, max(1.0, p * squeeze).ceilToDouble(), p), paint);
        }
      }
    }

    // Clouds, slowly crossing; each comes round again where it left, so the loop doesn't jump.
    const cloud = [
      '....wwww....',
      '..wwwwwwww..',
      '.wwwwwwwwwww',
      'wwwwwwwwwwww',
      '.ssssssssss.',
    ];
    final cloudColours = {'w': const Color(0x33FFFFFF), 's': const Color(0x1FB9C8FF)};
    final clouds = Random(5);
    for (var i = 0; i < 3; i++) {
      final y = size.height * (.12 + clouds.nextDouble() * .6);
      final x0 = clouds.nextDouble();
      final span = size.width + 14 * p;
      final x = ((x0 + time * (i.isEven ? 1 : 2)) % 1) * span - 13 * p;
      sprite(cloud, Offset(x.roundToDouble(), y.roundToDouble()), cloudColours);
    }

    // Stars: a dot, now and then growing to a cross and back.
    final stars = Random(9);
    final count = (size.width * size.height / 5000).clamp(6, 40).round();
    for (var i = 0; i < count; i++) {
      final cx = ((stars.nextDouble() * size.width) / p).floorToDouble() * p;
      final cy = ((stars.nextDouble() * size.height * .85) / p).floorToDouble() * p;
      final phase = stars.nextDouble();
      final tint = [const Color(0xFFFFFFFF), const Color(0xFFFFE066), const Color(0xFF7CE3FF)][stars.nextInt(3)];
      final glint = sin(((time * 2 + phase) % 1) * 2 * pi);
      paint.color = tint.withValues(alpha: .45 + .35 * glint.abs());
      canvas.drawRect(Rect.fromLTWH(cx, cy, p, p), paint);
      if (glint > .55) {
        paint.color = tint.withValues(alpha: .5 * glint);
        for (final d in const [Offset(1, 0), Offset(-1, 0), Offset(0, 1), Offset(0, -1)]) {
          canvas.drawRect(Rect.fromLTWH(cx + d.dx * p, cy + d.dy * p, p, p), paint);
        }
      }
    }

    // The coin: spinning (narrowing to its edge and back) and bouncing along the bottom.
    const coin = [
      '..yyyy..',
      '.yYYYYy.',
      'yYYoYYYy',
      'yYYoYYYy',
      'yYYoYYYy',
      'yYYoYYYy',
      '.yYYYYy.',
      '..yyyy..',
    ];
    final coinColours = {'y': const Color(0xFFB8860B), 'Y': const Color(0xFFFFD84D), 'o': const Color(0xFFFFF4B0)};
    final hop = (time * 4) % 1; // four bounces a loop
    final cx = (time * size.width * 1.2 - 8 * p) % (size.width + 8 * p) - 4 * p;
    final cy = size.height - 14 * p - sin(hop * pi) * 6 * p;
    final squeeze = cos(time * 8 * pi).abs();
    sprite(coin, Offset(cx.roundToDouble(), (cy / p).roundToDouble() * p), coinColours, squeeze: max(.15, squeeze));
  }

  /// Points round the card's edge, [inset] in from it and about [step] apart, each with the way into the card.
  List<(Offset, Offset)> _edgePoints(Size size, double inset, double step) {
    final path = Path()
      ..addRRect(RRect.fromRectAndRadius((Offset.zero & size).deflate(inset), Radius.circular(max(0, radius - inset))));
    final center = size.center(Offset.zero);
    final points = <(Offset, Offset)>[];
    for (final metric in path.computeMetrics()) {
      final n = max(8, (metric.length / step).round());
      for (var i = 0; i < n; i++) {
        final tangent = metric.getTangentForOffset(i / n * metric.length)!;
        final p = tangent.position;
        var inward = Offset(-tangent.vector.dy, tangent.vector.dx);
        // The card is convex, so the way in always points towards its middle.
        if (inward.dx * (center.dx - p.dx) + inward.dy * (center.dy - p.dy) < 0) inward = -inward;
        points.add((p, inward / max(inward.distance, 1e-6)));
      }
    }
    return points;
  }

  /// A flame shape standing on the edge at [base], reaching [length] towards [dir] (a unit vector), [width] wide at
  /// its foot, its tip swung sideways by [sway] (-1 to 1) and hooked like an anime flame.
  static Path _tongue(Offset base, Offset dir, double length, double width, double sway) {
    final side = Offset(-dir.dy, dir.dx);
    final tip = base + dir * length + side * sway * length * .35;
    return Path()
      ..moveTo(base.dx - side.dx * width, base.dy - side.dy * width)
      ..cubicTo(
        base.dx - side.dx * width * .9 + dir.dx * length * .45,
        base.dy - side.dy * width * .9 + dir.dy * length * .45,
        tip.dx - side.dx * width * (.4 - sway * .5) - dir.dx * length * .2,
        tip.dy - side.dy * width * (.4 - sway * .5) - dir.dy * length * .2,
        tip.dx,
        tip.dy,
      )
      ..cubicTo(
        tip.dx + side.dx * width * .15 - dir.dx * length * .35,
        tip.dy + side.dy * width * .15 - dir.dy * length * .35,
        base.dx + side.dx * width * .9 + dir.dx * length * .4,
        base.dy + side.dy * width * .9 + dir.dy * length * .4,
        base.dx + side.dx * width,
        base.dy + side.dy * width,
      )
      ..close();
  }

  /// The way a flame at [inward] on the edge reaches: into the card and upwards, as fire rises.
  static Offset _flameWay(Offset inward, double rise) {
    final d = inward + Offset(0, -rise);
    return d / d.distance;
  }

  /// The glow frame (goes with the Glow effects): a soft glow in the frame's colour that breathes, a fine bright line,
  /// out-of-focus lights going round the edge both ways, and petals drifting off it into the card.
  void _glowEdge(Canvas canvas, Size size, List<Color> colors) {
    final scale = _scale(size);
    final color = colors.first, light = colors.last;
    final t = turn;
    final pulse = .5 + .5 * sin(t * 3 * 2 * pi);
    final edge = RRect.fromRectAndRadius((Offset.zero & size).deflate(1.5), Radius.circular(radius));
    canvas.drawRRect(
      edge.deflate(2),
      Paint()
        ..color = color.withValues(alpha: .4 + .3 * pulse)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 8 * scale + 3
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, 7 * scale + 2),
    );
    canvas.drawRRect(
      edge,
      Paint()
        ..color = Color.lerp(color, light, .3 + .4 * pulse)!
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2 * scale + 1,
    );
    final points = _edgePoints(size, 2, 3);
    // Lights going round, three one way and two the other.
    for (var i = 0; i < 5; i++) {
      final at = ((i.isEven ? t : -t) + i / 5) % 1;
      final (p, _) = points[(at * points.length).floor() % points.length];
      final r = (6 + 2.5 * sin((t * 4 + i * .3) * 2 * pi)) * scale + 2;
      canvas.drawCircle(p, r * 2, Paint()..shader = _softDisc(p, r, color.withValues(alpha: .85)));
      canvas.drawCircle(p, 1.4 * scale + .8, Paint()..color = light);
    }
    // Petals coming off the edge, drifting in and up, turning, fading out.
    final random = Random(57);
    final count = (points.length / 14).clamp(8, 30).round();
    for (var i = 0; i < count; i++) {
      final from = random.nextDouble(), phase = random.nextDouble();
      final life = (t * 2 + phase) % 1;
      final (p, inward) = points[(from * points.length).floor()];
      final at = p + inward * life * 26 * scale + Offset(sin((life + phase) * 2 * pi) * 5 * scale, -life * 12 * scale);
      final len = (3 + random.nextDouble() * 3.5) * scale + .8;
      final spin = phase * 2 * pi + life * 2 * pi * (random.nextBool() ? 1 : -1);
      final squash = .35 + .3 * cos(spin * 2).abs();
      final alpha = sin(life * pi);
      canvas.save();
      canvas.translate(at.dx, at.dy);
      canvas.rotate(spin);
      final petal = Path()
        ..moveTo(-len, 0)
        ..quadraticBezierTo(0, -len * squash, len, 0)
        ..quadraticBezierTo(0, len * squash, -len, 0)
        ..close();
      canvas.drawPath(petal, Paint()..color = color.withValues(alpha: .7 * alpha)..maskFilter = MaskFilter.blur(BlurStyle.normal, 2 * scale + .5));
      canvas.drawPath(petal, Paint()..color = light.withValues(alpha: alpha));
      canvas.restore();
    }
  }

  /// The dark flame frame (goes with the Dark flames): a haze of the frame's colour glowing along the inside of the
  /// edge, a black ink border, tattered black flames licking in from it and up (tallest along the bottom), flickering
  /// 12 times a second, and flakes of black ash.
  void _darkFlameEdge(Canvas canvas, Size size, List<Color> colors) {
    final scale = _scale(size);
    final haze = colors.first;
    const ink = Color(0xFF0B0A0D);
    final t = turn;
    final frame = (t * 72).floor() % 72;
    final edge = RRect.fromRectAndRadius((Offset.zero & size).deflate(1.5), Radius.circular(radius));
    canvas.drawRRect(
      edge.deflate(7 * scale + 2),
      Paint()
        ..color = haze.withValues(alpha: .6)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 14 * scale + 4
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, 10 * scale + 3),
    );
    final points = _edgePoints(size, 0, 10 * scale + 3);
    final flames = Path();
    for (var i = 0; i < points.length; i++) {
      final (p, inward) = points[i];
      final r = Random(i * 31 + 7);
      final phase = r.nextDouble();
      final low = p.dy / size.height; // 0 at the top, 1 at the bottom
      final flicker = .65 + .35 * sin((t * 6 + phase) * 2 * pi) + (Random(frame * 53 + i).nextDouble() - .5) * .3;
      final length = ((9 + 30 * low * low) * scale + 4) * flicker * (.7 + r.nextDouble() * .6);
      final width = (7 + r.nextDouble() * 4) * scale + 1.5;
      final sway = sin((t * 4 + phase) * 2 * pi);
      flames.addPath(_tongue(p, _flameWay(inward, .9), length, width, sway), Offset.zero);
    }
    canvas.drawPath(
      flames,
      Paint()
        ..color = ink.withValues(alpha: .5)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, 5 * scale + 1),
    );
    canvas.drawPath(flames, Paint()..color = ink.withValues(alpha: .94));
    canvas.drawRRect(
      edge,
      Paint()
        ..color = ink
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3 * scale + 1.5,
    );
    // Ash flying off the flames, new each frame.
    final ash = Random(frame * 29 + 11);
    for (var i = 0; i < 10; i++) {
      final (p, inward) = points[ash.nextInt(points.length)];
      final at = p + inward * (14 + ash.nextDouble() * 22) * scale + Offset(0, -ash.nextDouble() * 10 * scale);
      final r = (1.2 + ash.nextDouble() * 2) * scale + .4;
      canvas.save();
      canvas.translate(at.dx, at.dy);
      canvas.rotate(ash.nextDouble() * pi);
      canvas.drawRect(Rect.fromCenter(center: Offset.zero, width: r * 2, height: r), Paint()..color = ink.withValues(alpha: .85));
      canvas.restore();
    }
  }

  /// The void frame (goes with the Purple orb): a violet edge glowing and beating, bright pulses running round it,
  /// streaks of light racing along just inside it, and flickering specks.
  void _voidEdge(Canvas canvas, Size size, List<Color> colors) {
    final scale = _scale(size);
    final deep = colors.first, mid = colors[1 % colors.length], core = colors.last;
    final t = turn;
    final beat = .5 + .5 * sin(t * 6 * 2 * pi); // 6 beats a loop, like the orb
    final edge = RRect.fromRectAndRadius((Offset.zero & size).deflate(1.5), Radius.circular(radius));
    canvas.drawRRect(
      edge.deflate(4),
      Paint()
        ..color = deep.withValues(alpha: .5 + .25 * beat)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 12 * scale + 3
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, 9 * scale + 2),
    );
    canvas.drawRRect(
      edge,
      Paint()
        ..color = Color.lerp(deep, mid, .5 + .5 * beat)!
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2 * scale + 1,
    );
    final points = _edgePoints(size, 1.5, 3);
    final n = points.length;
    // Two pulses going round, a bright head with a fading tail.
    for (var k = 0; k < 2; k++) {
      final head = ((t * 2 + k / 2) % 1 * n).floor();
      final tail = (n * .18).round();
      for (var j = 0; j < tail; j += 2) {
        final (p, _) = points[(head - j) % n];
        final fade = 1 - j / tail;
        canvas.drawCircle(p, (2.6 * fade + .6) * scale + .6, Paint()..color = Color.lerp(mid, core, fade)!.withValues(alpha: fade));
      }
      final (p, _) = points[head % n];
      canvas.drawCircle(p, 18 * scale, Paint()..shader = _softDisc(p, 9 * scale, mid.withValues(alpha: .9)));
    }
    // Streaks racing round just inside the edge.
    final random = Random(23);
    for (var i = 0; i < 9; i++) {
      final start = random.nextDouble(), depth = (6 + random.nextDouble() * 12) * scale;
      final speed = (1 + random.nextInt(3)) * (random.nextBool() ? 1 : -1);
      final at = (start + t * speed) % 1;
      final len = (.03 + random.nextDouble() * .04) * n;
      final streak = Path();
      for (var j = 0; j <= 6; j++) {
        final (p, inward) = points[((at * n) - speed.sign * len * j / 6).floor() % n];
        final q = p + inward * depth;
        j == 0 ? streak.moveTo(q.dx, q.dy) : streak.lineTo(q.dx, q.dy);
      }
      canvas.drawPath(
        streak,
        Paint()
          ..color = mid.withValues(alpha: .75)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4 * scale + .4
          ..strokeCap = StrokeCap.round
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, 1 * scale + .3),
      );
    }
    // Specks flickering near the edge.
    for (var i = 0; i < 24; i++) {
      final (p, inward) = points[random.nextInt(n)];
      final phase = random.nextDouble();
      final at = p + inward * (4 + random.nextDouble() * 20) * scale;
      final alpha = .2 + .6 * (.5 + .5 * sin((t * 8 + phase) * 2 * pi));
      canvas.drawCircle(at, (.7 + random.nextDouble()) * scale + .3, Paint()..color = core.withValues(alpha: alpha));
    }
  }

  /// The blazing frame (goes with Blazing fire and the fire dragon): hard-edged anime flames all round the edge in
  /// flat colour bands (crimson outside, then orange, yellow and a white-hot core), tallest along the bottom, boiling
  /// 12 times a second, with a warm glow and sparks flung off them.
  void _blazeEdge(Canvas canvas, Size size, List<Color> colors) {
    final scale = _scale(size);
    final t = turn;
    final frame = (t * 72).floor() % 72;
    final edge = RRect.fromRectAndRadius((Offset.zero & size).deflate(1.5), Radius.circular(radius));
    canvas.drawRRect(
      edge.deflate(6 * scale + 2),
      Paint()
        ..color = colors[1 % colors.length].withValues(alpha: .45)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 14 * scale + 4
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, 10 * scale + 3),
    );
    final points = _edgePoints(size, 0, 11 * scale + 3);
    // One path per colour band: each flame again, shorter and thinner, in the next colour.
    const bands = [1.0, .7, .45, .22];
    final layers = [for (final _ in bands) Path()];
    for (var i = 0; i < points.length; i++) {
      final (p, inward) = points[i];
      final r = Random(i * 17 + 3);
      final phase = r.nextDouble();
      final low = p.dy / size.height;
      final boil = Random(frame * 61 + i).nextDouble();
      final length = ((10 + 30 * low * low) * scale + 4) * (.75 + .25 * sin((t * 6 + phase) * 2 * pi) + boil * .3) *
          (.7 + r.nextDouble() * .5);
      final width = (7.5 + r.nextDouble() * 4) * scale + 1.5;
      final sway = sin((t * 3 + phase) * 2 * pi) * .8 + (boil - .5) * .4;
      final way = _flameWay(inward, .8);
      for (final (k, f) in bands.indexed) {
        layers[k].addPath(_tongue(p, way, length * f, width * (.35 + .65 * f), sway), Offset.zero);
      }
    }
    for (final (k, layer) in layers.indexed) {
      canvas.drawPath(layer, Paint()..color = colors[k % colors.length]);
    }
    // Sparks: small hard bits flung in and up, new each frame.
    final sparks = Random(frame * 41 + 9);
    for (var i = 0; i < 12; i++) {
      final (p, inward) = points[sparks.nextInt(points.length)];
      final at = p + inward * (18 + sparks.nextDouble() * 26) * scale + Offset(0, -sparks.nextDouble() * 14 * scale);
      final s = (1 + sparks.nextDouble() * 1.6) * scale + .4;
      final spark = Path()
        ..moveTo(at.dx, at.dy - s * 1.6)
        ..lineTo(at.dx + s * .6, at.dy)
        ..lineTo(at.dx, at.dy + s * 1.6)
        ..lineTo(at.dx - s * .6, at.dy)
        ..close();
      canvas.drawPath(spark, Paint()..color = colors[2 % colors.length]);
    }
  }

  /// The lightning frame (goes with the lightning dragon): a pale blue edge, glowing, with jagged arcs jumping along
  /// it and forking into the card, new ones 12 times a second, and every two seconds a burst that lights the whole
  /// edge up.
  void _crackleEdge(Canvas canvas, Size size, List<Color> colors) {
    final scale = _scale(size);
    final deep = colors.first, pale = colors[1 % colors.length], white = colors.last;
    final t = turn;
    final frame = (t * 72).floor() % 72;
    final burst = frame % 24 < 3;
    final edge = RRect.fromRectAndRadius((Offset.zero & size).deflate(1.5), Radius.circular(radius));
    canvas.drawRRect(
      edge.deflate(3),
      Paint()
        ..color = deep.withValues(alpha: burst ? .8 : .45)
        ..style = PaintingStyle.stroke
        ..strokeWidth = (burst ? 14 : 9) * scale + 3
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, 8 * scale + 2),
    );
    canvas.drawRRect(
      edge,
      Paint()
        ..color = burst ? white : pale.withValues(alpha: .85)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5 * scale + .8,
    );
    final points = _edgePoints(size, 2, 5 * scale + 2);
    final n = points.length;
    final r = Random(frame * 97 + 5);
    final arcs = Path();
    final arcCount = burst ? 7 : 2 + r.nextInt(3);
    for (var a = 0; a < arcCount; a++) {
      final start = r.nextInt(n);
      final length = 5 + r.nextInt(burst ? 14 : 9);
      for (var j = 0; j <= length; j++) {
        final (p, inward) = points[(start + j) % n];
        final q = p + inward * (r.nextDouble() * 9 * scale);
        j == 0 ? arcs.moveTo(q.dx, q.dy) : arcs.lineTo(q.dx, q.dy);
        // Now and then a fork reaching into the card.
        if (j > 0 && j < length && r.nextDouble() < .18) {
          var f = q;
          final fork = Path()..moveTo(f.dx, f.dy);
          final reach = 3 + r.nextInt(3);
          for (var k = 0; k < reach; k++) {
            f += inward * (5 + r.nextDouble() * 6) * scale + Offset(-inward.dy, inward.dx) * (r.nextDouble() - .5) * 10 * scale;
            fork.lineTo(f.dx, f.dy);
          }
          arcs.addPath(fork, Offset.zero);
          arcs.moveTo(q.dx, q.dy);
        }
      }
    }
    Paint stroke(Color c, double w, [double blur = 0]) => Paint()
      ..color = c
      ..style = PaintingStyle.stroke
      ..strokeWidth = w
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round
      ..maskFilter = blur > 0 ? MaskFilter.blur(BlurStyle.normal, blur) : null;
    canvas.drawPath(arcs, stroke(deep.withValues(alpha: .9), 4 * scale + 1.5, 3 * scale + 1));
    canvas.drawPath(arcs, stroke(pale, 1.6 * scale + .6));
    canvas.drawPath(arcs, stroke(white, .7 * scale + .3));
  }

  /// The water frame (goes with the water dragon): two waves running round the edge in opposite directions, deep blue
  /// under teal, with curls of foam on the crests and bubbles rising off them.
  void _tideEdge(Canvas canvas, Size size, List<Color> colors) {
    final scale = _scale(size);
    final deep = colors.first, teal = colors[1 % colors.length], foam = colors.last;
    final t = turn;
    final edge = RRect.fromRectAndRadius((Offset.zero & size).deflate(1.5), Radius.circular(radius));
    canvas.drawRRect(
      edge.deflate(4),
      Paint()
        ..color = teal.withValues(alpha: .35)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 12 * scale + 3
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, 8 * scale + 2),
    );
    final points = _edgePoints(size, 0, 2.5);
    final n = points.length;
    final perimeter = 2 * (size.width + size.height);
    // A whole number of waves round the card, so the loop joins up.
    final waves = max(6, (perimeter / (34 * scale + 10)).round());
    for (final (depth, amp, speed, color, width) in [
      (7.0, 3.5, 2, deep, 7.0),
      (4.0, 2.5, -3, teal, 3.5),
    ]) {
      final wave = Path();
      for (var i = 0; i <= n; i++) {
        final (p, inward) = points[i % n];
        final d = depth * scale + 1 + amp * scale * sin((i / n * waves - t * speed) * 2 * pi);
        final q = p + inward * d;
        i == 0 ? wave.moveTo(q.dx, q.dy) : wave.lineTo(q.dx, q.dy);
      }
      // The water between the wave and the edge, then the wave's top.
      canvas.drawPath(
        wave,
        Paint()
          ..color = color.withValues(alpha: .55)
          ..style = PaintingStyle.stroke
          ..strokeWidth = (depth + amp) * 2 * scale + 2,
      );
      canvas.drawPath(
        wave,
        Paint()
          ..color = Color.lerp(color, foam, .35)!
          ..style = PaintingStyle.stroke
          ..strokeWidth = width * .35 * scale + .8,
      );
    }
    // Foam curling on the teal wave's crests, and bubbles rising off them.
    final random = Random(19);
    for (var k = 0; k < waves; k++) {
      final at = ((k + .25 + t * -3) / waves) % 1;
      final (p, inward) = points[(at * n).floor() % n];
      final c = p + inward * (6.5 * scale + 1);
      canvas.drawArc(
        Rect.fromCircle(center: c, radius: 2.6 * scale + .8),
        atan2(inward.dy, inward.dx) + pi * .2,
        pi * 1.2,
        false,
        Paint()
          ..color = foam.withValues(alpha: .9)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2 * scale + .4
          ..strokeCap = StrokeCap.round,
      );
      final phase = random.nextDouble();
      final life = (t * 3 + phase) % 1;
      final b = c + inward * life * 20 * scale + Offset(sin((life + phase) * 4 * pi) * 2 * scale, -life * 8 * scale);
      canvas.drawCircle(
        b,
        (1 + random.nextDouble() * 1.4) * scale + .4,
        Paint()
          ..color = foam.withValues(alpha: .7 * (1 - life))
          ..style = PaintingStyle.stroke
          ..strokeWidth = .8 * scale + .3,
      );
    }
  }

  /// The ink frame (goes with the hand-drawn smoke): a cream line outlined in ink, drawn again a little differently
  /// four times a second so it boils like hand-drawn animation, a sketchy second line inside it, and doodled
  /// sparkles at two corners.
  void _inkEdge(Canvas canvas, Size size, List<Color> colors) {
    final scale = _scale(size);
    final paper = colors.first, ink = colors.last;
    final drawing = (turn * 24).floor() % 4; // four drawings, round and round
    final points = _edgePoints(size, 4 * scale + 2, 14 * scale + 6);
    final n = points.length;
    Path line(int seed, double inset, double wobble) {
      final r = Random(seed);
      final pts = [
        for (final (p, inward) in points) p + inward * (inset + (r.nextDouble() - .5) * 2 * wobble),
      ];
      // Smooth through the points: from midpoint to midpoint, each point a control point.
      final path = Path();
      Offset mid(int i) => (pts[i % n] + pts[(i + 1) % n]) / 2;
      path.moveTo(mid(0).dx, mid(0).dy);
      for (var i = 1; i <= n; i++) {
        final c = pts[i % n], m = mid(i);
        path.quadraticBezierTo(c.dx, c.dy, m.dx, m.dy);
      }
      return path..close();
    }

    final main = line(drawing * 7 + 1, 0, 1.3 * scale + .3);
    canvas.drawPath(
      main,
      Paint()
        ..color = ink.withValues(alpha: .9)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4.5 * scale + 1.5
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.drawPath(
      main,
      Paint()
        ..color = paper
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2 * scale + .8
        ..strokeJoin = StrokeJoin.round,
    );
    // The sketchy line inside: only some of it, broken where the pen lifted.
    final sketch = line(drawing * 13 + 5, 5 * scale + 1.5, 1.8 * scale + .3);
    final pen = Paint()
      ..color = paper.withValues(alpha: .7)
      ..style = PaintingStyle.stroke
      ..strokeWidth = .9 * scale + .4
      ..strokeCap = StrokeCap.round;
    final gaps = Random(drawing * 3 + 2);
    for (final metric in sketch.computeMetrics()) {
      var at = 0.0;
      while (at < metric.length) {
        final dash = (30 + gaps.nextDouble() * 60) * scale + 8;
        canvas.drawPath(metric.extractPath(at, at + dash), pen);
        at += dash + (6 + gaps.nextDouble() * 18) * scale + 2;
      }
    }
    // Doodled sparkles at the top left and bottom right, outlined in ink.
    for (final (i, corner) in [Offset(size.width * 0, 0), Offset(size.width, size.height)].indexed) {
      final r = Random(drawing * 11 + i);
      final inward = Offset(corner.dx == 0 ? 1 : -1, corner.dy == 0 ? 1 : -1);
      final c = corner + inward * (radius * .55 + 10 * scale + 3) + Offset(r.nextDouble() - .5, r.nextDouble() - .5) * 1.5 * scale;
      final big = (7 + r.nextDouble() * 1.5) * scale + 2, small = big * .3;
      final star = Path();
      for (var k = 0; k < 8; k++) {
        final a = k * pi / 4 + (r.nextDouble() - .5) * .15;
        final d = k.isEven ? big : small;
        final pt = c + Offset(cos(a), sin(a)) * d;
        k == 0 ? star.moveTo(pt.dx, pt.dy) : star.lineTo(pt.dx, pt.dy);
      }
      star.close();
      canvas.drawPath(
        star,
        Paint()
          ..color = ink.withValues(alpha: .9)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.6 * scale + 1
          ..strokeJoin = StrokeJoin.round,
      );
      canvas.drawPath(star, Paint()..color = paper);
    }
  }

  /// The Pixel frame: two rows of blocks along the card's edge, stepping round its corners, with lights running
  /// round it like a marquee.
  void _pixelFrame(Canvas canvas, Size size, List<Color> colors) {
    final p = max(2.0, (4 * _scale(size)).roundToDouble()); // one pixel of the art
    final paint = Paint()..isAntiAlias = false;
    final rrect = RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius));
    bool inside(double x, double y) => rrect.contains(Offset(x + p / 2, y + p / 2));
    final outer = colors.first, inner = colors[1 % colors.length], shine = colors.last;
    final band = radius + 3 * p;
    final cols = (size.width / p).ceil(), rows = (size.height / p).ceil();
    for (var gy = 0; gy < rows; gy++) {
      final y = gy * p;
      final nearTopOrBottom = y < band || y > size.height - band;
      for (var gx = 0; gx < cols; gx++) {
        final x = gx * p;
        if (!nearTopOrBottom && x > band && x < size.width - band) {
          gx = ((size.width - band) / p).floor(); // skip the middle of the row
          continue;
        }
        if (!inside(x, y)) continue;
        bool edge(double step) =>
            !inside(x - step, y) || !inside(x + step, y) || !inside(x, y - step) || !inside(x, y + step);
        if (edge(p)) {
          // A light block every few, running round the border like marquee lights.
          final lit = ((gx + gy) - (time * 24).floor()) % 6 == 0;
          paint.color = lit ? shine : outer;
        } else if (edge(2 * p)) {
          paint.color = inner.withValues(alpha: .85);
        } else {
          continue;
        }
        canvas.drawRect(Rect.fromLTWH(x, y, p, p), paint);
      }
    }
  }

  /// Bullets shot across the card in bursts from either side: a flash at the muzzle, a tracer streaking across, a
  /// brass casing flying out, and where one hits, a hole with cracks round it that fades after a while.
  void _bullets(Canvas canvas, Size size) {
    final scale = _scale(size);
    const loop = 6.0;
    const shots = [.04, .07, .10, .36, .39, .60, .63, .66, .86];
    const left = [true, true, true, false, false, true, true, true, false];
    final reach = size.width + 80 * scale;
    final speed = reach / .22; // across the card in about a fifth of a second
    const brass = Color(0xFFD9A441);
    for (var k = 0; k < shots.length; k++) {
      final random = Random(k * 13 + 1);
      final y = size.height * (.15 + random.nextDouble() * .75);
      final hits = random.nextDouble() < .55;
      final distance = hits ? size.width * (.3 + random.nextDouble() * .6) : reach;
      final t = ((time - shots[k]) % 1) * loop; // seconds since this shot
      final dir = left[k] ? 1.0 : -1.0;
      final edge = left[k] ? 0.0 : size.width;
      double xAt(double d) => edge + dir * d;
      final flight = distance / speed;
      // The hole.
      if (hits && t >= flight) {
        final age = t - flight;
        final alpha = age < 2.5 ? 1.0 : (1 - (age - 2.5)).clamp(0.0, 1.0);
        if (alpha > 0) {
          final hole = Offset(xAt(distance), y);
          canvas.drawCircle(
            hole,
            5 * scale,
            Paint()
              ..color = Colors.black.withValues(alpha: .35 * alpha)
              ..maskFilter = MaskFilter.blur(BlurStyle.normal, 3 * scale),
          );
          final crack = Paint()
            ..color = Colors.white.withValues(alpha: .35 * alpha)
            ..strokeWidth = .8 * scale
            ..strokeCap = StrokeCap.round;
          final cracks = Random(k * 7 + 2);
          for (var i = 0; i < 6; i++) {
            final a = (i + cracks.nextDouble() * .7) * 2 * pi / 6;
            final len = (5 + cracks.nextDouble() * 7) * scale;
            final d = Offset(cos(a), sin(a));
            canvas.drawLine(hole + d * 2.6 * scale, hole + d * len, crack);
          }
          canvas.drawCircle(hole, 2.4 * scale, Paint()..color = const Color(0xFF0A0A0A).withValues(alpha: .9 * alpha));
          canvas.drawCircle(
            hole,
            2.4 * scale,
            Paint()
              ..color = const Color(0xFF9A9AA2).withValues(alpha: .6 * alpha)
              ..style = PaintingStyle.stroke
              ..strokeWidth = .8 * scale,
          );
        }
      }
      // The tracer.
      if (t < flight) {
        final head = Offset(xAt(t * speed), y);
        final tail = Offset(xAt(max(0.0, t * speed - 70 * scale)), y);
        final streak = Rect.fromPoints(tail, head).inflate(2 * scale);
        canvas.drawLine(
          tail,
          head,
          Paint()
            ..color = const Color(0xFFFF9A2E).withValues(alpha: .45)
            ..strokeWidth = 4 * scale
            ..maskFilter = MaskFilter.blur(BlurStyle.normal, 3 * scale),
        );
        canvas.drawLine(
          tail,
          head,
          Paint()
            ..shader = LinearGradient(
              begin: left[k] ? Alignment.centerLeft : Alignment.centerRight,
              end: left[k] ? Alignment.centerRight : Alignment.centerLeft,
              colors: const [Color(0x00FFE9A8), Color(0xFFFFF4D6)],
            ).createShader(streak)
            ..strokeWidth = 1.6 * scale
            ..strokeCap = StrokeCap.round,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromCenter(center: head, width: 6 * scale, height: 2.4 * scale), Radius.circular(1.2 * scale)),
          Paint()..color = brass,
        );
      }
      // The muzzle flash.
      if (t < .08) {
        final alpha = 1 - t / .08;
        final muzzle = Offset(edge, y);
        canvas.drawCircle(
          muzzle,
          14 * scale,
          Paint()
            ..color = const Color(0xFFFF8A1A).withValues(alpha: .6 * alpha)
            ..maskFilter = MaskFilter.blur(BlurStyle.normal, 8 * scale),
        );
        final flash = Path();
        for (var i = 0; i < 5; i++) {
          final a = (i - 2) * .45;
          final len = (i == 2 ? 18 : 10) * scale;
          final tip = muzzle + Offset(dir * cos(a), sin(a)) * len;
          final side = Offset(-sin(a), cos(a)) * 2.2 * scale;
          flash
            ..moveTo(muzzle.dx + side.dx, muzzle.dy + side.dy)
            ..lineTo(tip.dx, tip.dy)
            ..lineTo(muzzle.dx - side.dx, muzzle.dy - side.dy)
            ..close();
        }
        canvas.drawPath(flash, Paint()..color = const Color(0xFFFFE08A).withValues(alpha: alpha));
        canvas.drawCircle(muzzle, 3.5 * scale, Paint()..color = Colors.white.withValues(alpha: alpha));
      }
      // The casing, thrown up and in, falling and tumbling.
      if (t < .9) {
        final at = Offset(
          edge + dir * (8 * scale + t * 45 * scale),
          y - 70 * scale * t + 190 * scale * t * t,
        );
        canvas.save();
        canvas.translate(at.dx, at.dy);
        canvas.rotate(dir * t * 22);
        canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromCenter(center: Offset.zero, width: 2.4 * scale, height: 6 * scale), Radius.circular(.8 * scale)),
          Paint()..color = brass.withValues(alpha: t < .7 ? 1 : (.9 - t) / .2),
        );
        canvas.restore();
      }
    }
  }

  /// A string of coloured bulbs hanging along the top, twinkling.
  void _lights(Canvas canvas, Size size) {
    final scale = (size.width / 360).clamp(.3, 1.4).toDouble();
    final gap = 30 * scale;
    final count = (size.width / gap).floor() + 1;
    final sag = 7 * scale, top = 6 * scale;
    double wireY(double x) => top + sin((x / gap) * pi).abs() * sag;
    final wire = Path()..moveTo(0, wireY(0));
    for (var x = 2.0; x <= size.width; x += 2) {
      wire.lineTo(x, wireY(x));
    }
    canvas.drawPath(
      wire,
      Paint()
        ..color = const Color(0xFF1C2B1C)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4 * scale,
    );
    for (var i = 0; i < count; i++) {
      final x = (i + .5) * gap;
      if (x > size.width) break;
      final at = Offset(x, wireY(x) + 5 * scale);
      final color = _bulbs[i % _bulbs.length];
      final bright = .55 + .45 * (.5 + .5 * sin((time * 3 + i * .37) * 2 * pi));
      canvas.drawCircle(
        at,
        9 * scale,
        Paint()
          ..color = color.withValues(alpha: .45 * bright)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, 6 * scale),
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromCenter(center: at, width: 5.5 * scale, height: 8 * scale), Radius.circular(3 * scale)),
        Paint()..color = Color.lerp(color.withValues(alpha: 1), Colors.white, .25 * bright)!.withValues(alpha: .6 + .4 * bright),
      );
    }
  }

  @override
  bool shouldRepaint(_Frame old) =>
      old.radius != radius ||
      old.turn != turn ||
      old.time != time ||
      old.roll != roll ||
      old.face != face ||
      old.seed != seed ||
      old.colors != colors ||
      old.edge != edge ||
      old.glow != glow ||
      old.decor != decor;
}

/// A small sample of a style, to pick it by.
class CardStyleSample extends StatelessWidget {
  const CardStyleSample({super.key, required this.style, required this.banner, required this.selected, required this.onTap, this.label});
  final CardStyle style;

  /// Shown under it instead of the style's name.
  final String? label;
  final Color banner;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: selected,
    label: '${label ?? style.name} card style',
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: SizedBox(
        width: 92,
        child: Column(
          children: [
            Container(
              height: 64,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: selected ? accent : Colors.white12, width: selected ? 2.5 : 1),
              ),
              child: StyledCard(
                style: style,
                banner: banner,
                radius: 10,
                blur: false,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    CardEffectOver(child: Container(height: 22, color: banner)),
                    const SizedBox(height: 8),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Container(
                        height: 8,
                        decoration: BoxDecoration(color: style.box(banner), borderRadius: BorderRadius.circular(4)),
                      ),
                    ),
                    if (selected) Padding(padding: const EdgeInsets.only(top: 4), child: Icon(Icons.check, size: 14, color: accent)),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text(label ?? style.name, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
          ],
        ),
      ),
    ),
  );
}
