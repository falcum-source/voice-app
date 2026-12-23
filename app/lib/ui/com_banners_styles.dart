part of 'card_styles.dart';

// A banner for every other card in the app, for whoever has that card: what stands on the card, moving as it does
// there, in a landscape of the card's own colours as wide as the banner.

/// Where each card's scene is set, the light there, and which arrangement of the landscape. Null: the card's own
/// scenery is wide enough.
const _cardPlaces = <String, (_Land?, int, int)>{
  'gpt1-ace-high': (_Land.felt, 0, 1),
  'gpt1-ash-bird': (_Land.dunes, 0, 2),
  'gpt1-black-guard': (_Land.hall, 0, 3),
  'gpt1-black-sail': (null, 0, 4),
  'gpt1-blue-hour-bay': (null, 0, 5),
  'gpt1-cafe-paws': (_Land.lights, 0, 6),
  'gpt1-cold-brass': (_Land.bricks, 0, 7),
  'gpt1-core-lock': (_Land.tech, 0, 8),
  'gpt1-deep-orbit': (_Land.space, 0, 9),
  'gpt1-draw-cut': (_Land.streaks, 0, 1),
  'gpt1-drop-point': (null, 0, 2),
  'gpt1-dusk-gate': (null, 0, 3),
  'gpt1-final-cup': (_Land.stage, 0, 4),
  'gpt1-fine-time': (_Land.runes, 0, 5),
  'gpt1-flash-boil': (null, 0, 6),
  'gpt1-ghost-unit': (_Land.tech, 0, 7),
  'gpt1-gold-rush': (_Land.rays, 0, 8),
  'gpt1-grave-shift': (null, 0, 9),
  'gpt1-hex-tide': (_Land.runes, 0, 1),
  'gpt1-hot-bore': (_Land.bricks, 0, 2),
  'gpt1-insert-coin': (_Land.space, 0, 3),
  'gpt1-last-mass': (null, 0, 4),
  'gpt1-lilac-spell': (_Land.boughs, 0, 5),
  'gpt1-limit-break': (_Land.rays, 0, 6),
  'gpt1-long-sight': (null, 0, 7),
  'gpt1-lucky-pair': (_Land.felt, 0, 8),
  'gpt1-milk-bun': (null, 0, 9),
  'gpt1-mimic': (_Land.bricks, 0, 1),
  'gpt1-moon-ribbon': (_Land.clouds, 0, 2),
  'gpt1-night-mix': (_Land.lights, 0, 3),
  'gpt1-night-ops': (_Land.plain, 0, 4),
  'gpt1-night-strip': (null, 0, 5),
  'gpt1-on-air': (_Land.stage, 0, 6),
  'gpt1-overclock': (_Land.tech, 0, 7),
  'gpt1-peach-mail': (null, 0, 8),
  'gpt1-petal-park': (null, 0, 9),
  'gpt1-pine-rain': (null, 0, 1),
  'gpt1-rail-shot': (_Land.streaks, 0, 2),
  'gpt1-rain-market': (null, 0, 3),
  'gpt1-red-line': (_Land.city, 0, 4),
  'gpt1-red-roost': (null, 0, 5),
  'gpt1-rune-flask': (_Land.runes, 0, 6),
  'gpt1-serpent-peak': (null, 0, 7),
  'gpt1-soul-tax': (_Land.graves, 0, 8),
  'gpt1-split-sky': (_Land.storm, 0, 9),
  'gpt1-still-pond': (_Land.hills, 0, 1),
  'gpt1-storm-god': (null, 0, 2),
  'gpt1-thorn-oath': (_Land.graves, 0, 3),
  'gpt1-velvet-pot': (_Land.felt, 0, 4),
  'gpt1-wild-finish': (null, 0, 5),
  'gpt2-afterburn': (_Land.space, 0, 6),
  'gpt2-amplifier': (_Land.stage, 0, 7),
  'gpt2-arcade-rush': (_Land.grid, 0, 8),
  'gpt2-bamboo-rain': (_Land.hills, 0, 9),
  'gpt2-black-orchard': (_Land.boughs, 0, 1),
  'gpt2-bloodwood': (_Land.graves, 0, 2),
  'gpt2-blue-rupture': (_Land.streaks, 0, 3),
  'gpt2-butterfly-ball': (_Land.boughs, 0, 4),
  'gpt2-cloud-candy': (_Land.clouds, 0, 5),
  'gpt2-coral-glow': (_Land.deep, 0, 6),
  'gpt2-crane-lake': (_Land.sea, 0, 7),
  'gpt2-crosswind': (_Land.clouds, 0, 8),
  'gpt2-dust-landing': (_Land.dunes, 0, 9),
  'gpt2-falling-silk': (_Land.hills, 0, 1),
  'gpt2-firebird': (_Land.flames, 0, 2),
  'gpt2-firefly-hollow': (_Land.fronds, 0, 3),
  'gpt2-fox-shrine': (_Land.pines, 0, 4),
  'gpt2-glasshouse': (_Land.fronds, 0, 5),
  'gpt2-golden-fall': (_Land.hills, 0, 6),
  'gpt2-gravity-well': (_Land.space, 0, 7),
  'gpt2-grim-tide': (_Land.sea, 0, 8),
  'gpt2-hydra': (_Land.graves, 0, 9),
  'gpt2-ice-giant': (_Land.space, 0, 1),
  'gpt2-ice-vein': (_Land.ice, 0, 2),
  'gpt2-koi-pond': (_Land.deep, 0, 3),
  'gpt2-last-light': (_Land.sea, 0, 4),
  'gpt2-lockdown': (_Land.tech, 0, 5),
  'gpt2-magma': (_Land.peaks, 0, 6),
  'gpt2-moon-base': (_Land.space, 0, 7),
  'gpt2-night-camp': (_Land.pines, 0, 8),
  'gpt2-northern-pass': (_Land.peaks, 0, 9),
  'gpt2-pale-rider': (_Land.space, 0, 1),
  'gpt2-paper-festival': (_Land.city, 0, 2),
  'gpt2-pearl-palace': (_Land.deep, 0, 3),
  'gpt2-prism-break': (_Land.rays, 0, 4),
  'gpt2-rose-strike': (_Land.streaks, 0, 5),
  'gpt2-sandstorm': (_Land.dunes, 0, 6),
  'gpt2-sea-monster': (_Land.sea, 0, 7),
  'gpt2-sky-forge': (_Land.storm, 0, 8),
  'gpt2-sky-rail': (_Land.city, 0, 9),
  'gpt2-star-chart': (_Land.runes, 0, 1),
  'gpt2-star-keeper': (_Land.city, 0, 2),
  'gpt2-sun-eater': (_Land.flames, 0, 3),
  'gpt2-sun-temple': (_Land.dunes, 0, 4),
  'gpt2-tea-party': (_Land.hills, 0, 5),
  'gpt2-thunderhead': (_Land.storm, 0, 6),
  'gpt2-tidal-force': (_Land.sea, 0, 7),
  'gpt2-whale-song': (_Land.deep, 0, 8),
  'gpt2-widow-glass': (_Land.hall, 0, 9),
  'gpt2-world-tree': (_Land.hills, 0, 1),
  'claude1-blood-moon': (_Land.graves, 0xffff6a55, 2),
  'claude1-camo': (_Land.pines, 0xff9fc06a, 3),
  'claude1-carbon': (_Land.print, 0xffff4a4a, 4),
  'claude1-champion': (_Land.stage, 0xffffd35a, 5),
  'claude1-club-night': (_Land.stage, 0xffff6ad5, 6),
  'claude1-comet': (_Land.space, 0xff6fc3ff, 7),
  'claude1-corsair': (_Land.sea, 0xffffd08a, 8),
  'claude1-cotton-sky': (_Land.clouds, 0xffffc3ec, 9),
  'claude1-crimson-slash': (_Land.streaks, 0xffff4a4a, 1),
  'claude1-crystal-wings': (_Land.boughs, 0xff9fd0ff, 2),
  'claude1-cursed-aura': (_Land.runes, 0xffe05cff, 3),
  'claude1-cursed-blade': (_Land.graves, 0xffa678ff, 4),
  'claude1-dark-knight': (_Land.hall, 0xff8fd0ff, 5),
  'claude1-deep-ocean': (_Land.deep, 0xff8fe4ff, 6),
  'claude1-demon-sigil': (_Land.bricks, 0xffff6a2e, 7),
  'claude1-dragon-hoard': (_Land.dunes, 0xffffb347, 8),
  'claude1-drop-zone': (_Land.clouds, 0xff9fe0ff, 9),
  'claude1-dungeon-crawl': (_Land.bricks, 0xffffa24a, 1),
  'claude1-engraved': (_Land.drapes, 0xffffd98a, 2),
  'claude1-fire-wave': (_Land.flames, 0xffff8a2a, 3),
  'claude1-gold-vault': (_Land.rays, 0xffffd35a, 4),
  'claude1-high-roller': (_Land.felt, 0xffffe0a0, 5),
  'claude1-house-of-cards': (_Land.felt, 0xffffd98a, 6),
  'claude1-impact-frame': (_Land.print, 0xffe8e8ee, 7),
  'claude1-kitty': (_Land.lights, 0xffffb3cf, 8),
  'claude1-legendary-loot': (_Land.rays, 0xffffb84a, 9),
  'claude1-lofi': (_Land.city, 0xffffc78a, 1),
  'claude1-magical-girl': (_Land.clouds, 0xffffb6f0, 2),
  'claude1-marksman': (_Land.hills, 0xffffc06a, 3),
  'claude1-mech-core': (_Land.tech, 0xffffa24a, 4),
  'claude1-mist-forest': (_Land.pines, 0xffe9ffcf, 5),
  'claude1-moon-bunny': (_Land.clouds, 0xfffff0b0, 6),
  'claude1-natural-20': (_Land.runes, 0xffffd35a, 7),
  'claude1-necromancer': (_Land.graves, 0xff5cffb0, 8),
  'claude1-neon-city': (_Land.city, 0xff5ce6ff, 9),
  'claude1-neon-dagger': (_Land.grid, 0xffff5cd0, 1),
  'claude1-obsidian': (_Land.plain, 0xffffe0a0, 2),
  'claude1-outbreak': (_Land.tech, 0xff9dff4a, 3),
  'claude1-phoenix': (_Land.clouds, 0xff6fd0ff, 4),
  'claude1-pixel-quest': (_Land.space, 0xffb6a0ff, 5),
  'claude1-raven-court': (_Land.hall, 0xff9fe0e8, 6),
  'claude1-rgb-room': (_Land.tech, 0xff8affc8, 7),
  'claude1-ronin': (_Land.peaks, 0xffff5a4a, 8),
  'claude1-sakura-breeze': (_Land.hills, 0xffffc3dc, 9),
  'claude1-spellbook': (_Land.runes, 0xff8fd0ff, 1),
  'claude1-spirit-burst': (_Land.rays, 0xffffd35a, 2),
  'claude1-sweetheart': (_Land.lights, 0xffff9ccf, 3),
  'claude1-tactical': (_Land.tech, 0xff9fd0ff, 4),
  'claude1-thunder-break': (_Land.storm, 0xff8fb8ff, 5),
  'claude1-tracer-fire': (_Land.dunes, 0xffffc08a, 6),
  'claude1-turbo': (_Land.road, 0xffff5a4a, 7),
  'claude1-vegas-nights': (_Land.lights, 0xffff8af0, 8),
  'claude1-void-shatter': (_Land.space, 0xff8f9bff, 9),
  'claude1-wind-cutter': (_Land.streaks, 0xff8ffff0, 1),
};

/// Landscapes in other colours than the card's own would give.
const _cardHues = <String, _Hue>{
  'claude1-ronin': _Hue(0xffc7ae82, 0xfff0e2c2, 0xffe4573f, 0xff1a1416),
  'claude1-mist-forest': _Hue(0xff2f5a54, 0xff76aa9c, 0xffeaffd6, 0xff183532),
  'claude1-cotton-sky': _Hue(0xff4a3a8e, 0xffb27fd0, 0xffffd0ea, 0xff5a3f8e),
  'claude1-impact-frame': _Hue(0xff101014, 0xff3a3a42, 0xffe8e8ee, 0xff08080a),
  'inkedge': _Hue(0xffd2c4a6, 0xfff4ebdd, 0xffffffff, 0xff2a2230),
  'gpt2-cloud-candy': _Hue(0xff5a2f6e, 0xffc56aa8, 0xffffd6ee, 0xff4a2560),
};

/// The colours a card's landscape has.
_Hue _cardHue(CardStyle style) {
  if (_cardHues[style.id] case final hue?) return hue;
  const night = 0xff070814;
  final decor = style.decor;
  if (decor.name.startsWith('gpt')) {
    final (a, b, _) = _gpt2Art(decor) ?? _gpt1Art(decor);
    return _Hue(_mix(night, a, .16), _mix(night, a, .48), _mix(a, b, .5), _mix(night, a, .06));
  }
  if (_firstPlaces[style.id] case final place?) return _firstHue(style, place.$2);
  final light = _cardPlaces[style.id]?.$2 ?? 0xffffffff;
  final colors = style.colors!;
  final low = _mix(colors.first.toARGB32(), light, .16);
  return _Hue(colors[1].toARGB32(), low, light, _mix(colors.last.toARGB32(), 0xff000000, .3));
}

/// The same for the first styles: from their gradient, or from their frame's colours.
_Hue _firstHue(CardStyle style, int light) {
  const night = 0xff070814;
  final colors = style.colors, frame = style.frame;
  if (colors != null && isLightCardColor(colors.last)) {
    // Pale paper would leave nothing to see: the same tint, some shades deeper.
    final tint = HSLColor.fromColor(colors.last);
    int at(double saturation, double lightness) =>
        tint.withSaturation(saturation).withLightness(lightness).toColor().toARGB32();
    return _Hue(at(.5, .74), at(.62, .86), 0xffffffff, at(.34, .56));
  }
  if (colors != null) {
    final low = colors.first.toARGB32(), top = colors.last.toARGB32();
    return _Hue(_mix(low, top, .8), _mix(low, light, .08), light, _mix(top, 0xff000000, .3));
  }
  if (frame == null) return _Hue(0xff10131f, 0xff343c56, light, 0xff0a0c16);
  final a = frame.first.toARGB32(), b = frame[frame.length ~/ 2].toARGB32();
  return _Hue(_mix(night, a, .22), _mix(night, a, .56), _mix(a, b, .7), _mix(night, a, .07));
}

extension _StyleBanners on _BannerArt {
  /// The banner of a card that isn't one of the COM ones.
  void drawForStyle(CardStyle style) {
    if (_firstPlaces[style.id] case (final where, _, final seed)) {
      final hue = _cardHue(style);
      back(where, hue, seed);
      return drawFirst(style.id, hue);
    }
    final decor = style.decor, place = _cardPlaces[style.id], hue = _cardHue(style);
    if (place?.$1 case final where?) {
      back(where, hue, place!.$3);
    } else {
      still(300, () {
        _wash([hue.top, hue.low, _mix(hue.low, hue.light, .3)]);
        glow(mid, 66, 250, _thin(hue.light, .34));
      });
      stars((end / 12).round(), _thin(_mix(hue.light, 0xffffffff, .6), .7));
    }
    if (decor.name.startsWith('gpt1')) {
      final (a, b, draw) = _gpt1Art(decor);
      final k = narrow ? 1.3 : 1.42;
      c.save();
      c.translate(mid, 64);
      c.scale(k);
      draw(_WideScenes(c, time, Color(a), Color(b), end / k, 104, (end - mid) / k));
      c.restore();
    } else if (_gpt2Art(decor) case (final a, final b, final draw)) {
      final k = narrow ? 1.12 : 1.22;
      c.save();
      c.translate(mid - 240 * k, 78 - 69 * k);
      c.scale(k);
      final scene = _WidePanorama(
        c, time, Color(a), Color(b), 160, 240 - mid / k, 240 + (end - mid) / k, _foregrounds[style.id] ?? 0, //
      );
      if (style.id == 'gpt2-sky-rail') {
        // Its train goes downhill: level here, and as long as the banner.
        c.translate(0, 26);
        c.rotate(-.105);
        for (final x in [-606.0, 0.0, 606.0]) {
          scene.at(x * cos(.105), x * sin(.105), () => draw(scene));
        }
      } else {
        draw(scene);
      }
      c.restore();
    } else if (_claude1Effects[decor] case final effect?) {
      final k = narrow ? .92 : 1.02;
      c.save();
      c.translate(mid - 232 * k, 0);
      c.scale(k);
      const area = Rect.fromLTRB(0, -10, 320, 175);
      // Where its ground ends with the card: that goes over into the banner's.
      final soft = _softEnds.contains(style.id);
      if (soft) c.saveLayer(area, Paint());
      effect.back(_C1Hero(c, const Size(320, 340), time));
      if (soft) {
        c.drawRect(
          area,
          pen(0xffffffff)
            ..blendMode = BlendMode.dstIn
            ..shader = const LinearGradient(
              colors: [Color(0x00ffffff), Color(0xffffffff), Color(0xffffffff), Color(0x00ffffff)],
              stops: [0, .22, .82, 1],
            ).createShader(area),
        );
        ink.blendMode = BlendMode.srcOver;
        c.restore();
      }
      if (_slopes[style.id] case (final y, final color)?) {
        c.drawPath(
          Path()
            ..moveTo(318, y)
            ..cubicTo(370, y + 2, 400, 138, 520, 142)
            ..lineTo(520, 200)
            ..lineTo(318, 200)
            ..close(),
          pen(color),
        );
      }
      c.restore();
    }
  }
}

/// The claude-1 cards whose ground or wall is cut off at the card's sides.
const _softEnds = {'claude1-dragon-hoard', 'claude1-obsidian', 'claude1-mist-forest', 'claude1-carbon', 'claude1-crimson-slash', 'claude1-magical-girl'};

/// The claude-1 cards with a cliff at their right side: how high it is there and its colour, to lead it down again.
const _slopes = <String, (double, int)>{'claude1-blood-moon': (107, 0xff0a0308), 'claude1-ronin': (84, 0xff14100f)};

/// A claude-1 scene without the sky or wall behind it: the banner has its own.
class _C1Hero extends _C1 {
  _C1Hero(Canvas canvas, Size size, double t) : super(canvas, size, t, _everywhere);
  static const _everywhere = Rect.fromLTRB(0, 0, 320, 170);

  @override
  void backdrop(void Function() draw) {}

  @override
  void shade(List<Color> colors, {Rect? area, Alignment begin = Alignment.topCenter, Alignment end = Alignment.bottomCenter, List<double>? stops}) {
    if (area == null || area.width >= w * .9) return;
    super.shade(colors, area: area, begin: begin, end: end, stops: stops);
  }
}

/// A gpt-1 scene with its scenery out to both ends of a banner.
class _WideScenes extends _Scenes {
  _WideScenes(super.canvas, super.t, super.a, super.b, super.w, super.h, this.right);
  @override
  final double right;
  @override
  int some(int n) => (n * w / 200).ceil();
}

/// What stands along the foot of a gpt-2 card, on its banner: once (1), again and again (2), or, for what crosses the
/// card, again at every so many units, which is how far it goes in a loop. The others' is as wide as a card and gives way
/// to the banner's own landscape.
const _foregrounds = <String, int>{
  'gpt2-bamboo-rain': 1,
  'gpt2-black-orchard': 1,
  'gpt2-bloodwood': 1,
  'gpt2-butterfly-ball': 2,
  'gpt2-coral-glow': 2,
  'gpt2-falling-silk': 1,
  'gpt2-firefly-hollow': 2,
  'gpt2-fox-shrine': 1,
  'gpt2-glasshouse': 2,
  'gpt2-golden-fall': 1,
  'gpt2-grim-tide': 1,
  'gpt2-hydra': 1,
  'gpt2-koi-pond': 2,
  'gpt2-lockdown': 1,
  'gpt2-magma': 2,
  'gpt2-moon-base': 2,
  'gpt2-night-camp': 1,
  'gpt2-northern-pass': 2,
  'gpt2-pale-rider': 530,
  'gpt2-paper-festival': 2,
  'gpt2-pearl-palace': 1,
  'gpt2-prism-break': 1,
  'gpt2-sandstorm': 477,
  'gpt2-sea-monster': 1,
  'gpt2-sky-forge': 2,
  'gpt2-star-chart': 1,
  'gpt2-sun-temple': 2,
  'gpt2-tea-party': 2,
  'gpt2-whale-song': 2,
  'gpt2-widow-glass': 2,
  'gpt2-world-tree': 1,
};

/// A gpt-2 scene on a banner from [from] to [to] on its own grid.
class _WidePanorama extends _Panorama {
  _WidePanorama(super.canvas, super.t, super.a, super.b, super.height, this.from, this.to, this.foreground);
  final double from, to;
  final int foreground;
  @override
  double get h => height;
  @override
  void sides(void Function() draw) {
    at(from, 0, draw);
    at(to, 0, draw, scale: -1, sy: 1);
  }

  @override
  void horizon(void Function() draw) {
    if (foreground == 0) return;
    at(0, h, draw);
    if (foreground == 1) return;
    if (foreground > 2) {
      for (double x = foreground.toDouble(); x < to + foreground || -x > from - foreground; x += foreground) {
        at(-x, h, draw);
        at(x, h, draw);
      }
      return;
    }
    // The next ones mirrored, so that each goes on where the last one stopped.
    for (int i = 1; from < 340 - i * 340 || to > i * 340; i++) {
      if (from < 340 - i * 340) i.isOdd ? at(340.0 - i * 340, h, draw, scale: -1, sy: 1) : at(-i * 340.0, h, draw);
      if (to > i * 340) i.isOdd ? at(340.0 + i * 340, h, draw, scale: -1, sy: 1) : at(i * 340.0, h, draw);
    }
  }

  // As wide as a card: the banner has land, water and clouds of its own.
  @override
  void hills({double lift = 0, bool sharp = false}) {}
  @override
  void pools() {}
  @override
  void haze(double y, {int rows = 3}) {}
  @override
  void dunes() {}
  @override
  void rocks() {}
  @override
  void clouds(double y) {}
  @override
  void city(double y) {}
  @override
  void pines(double y) {}
}
