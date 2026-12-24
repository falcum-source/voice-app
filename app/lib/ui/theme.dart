import 'dart:async';
import 'dart:math';
import 'dart:ui' show ImageFilter;
import 'dart:ui' as ui;
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPageTransitionsBuilder, CupertinoSwitch;
import 'package:flutter/rendering.dart' show PipelineOwner, RenderProxyBox;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api.dart' show shownName;
import '../avatars.dart';
import '../desktop.dart';
import '../font_file.dart';
import '../graphics_cache.dart' show LargeBlur;
import '../save_soon.dart';
import '../sounds.dart';
import 'font_choices.dart';
import 'glass_window.dart';
import 'glow_picture.dart';
import 'small_picture.dart';
import 'motion.dart';
import 'steady_starts.dart' show GlidesOn;
import 'window_active.dart' show WhileActive;

export 'motion.dart';

/// A test app (built with TEST_APP=true): it talks to the test site, has a purple icon and says "Test build" in its
/// title bar.
const isTestApp = bool.fromEnvironment('TEST_APP');

/// The app's name as people see it.
const appName = isTestApp ? 'Destinova Test' : 'Destinova';

// The app's colours: an accent (lime green unless you pick another in Settings → Appearance) on near-black greys.
// They change when you change your appearance (see [Appearance]), so they're variables, not constants.
const defaultAccent = Color(0xFFC9F569);
Color accent = defaultAccent;
Color accentInk = const Color(0xFF182509); // text and icons on the accent
const speakingGreen = Color(0xFFC9F569);
const danger = Color(0xFFF0475A);
Color railColor = const Color(0xFF111215);
Color panelColor = const Color(0xFF151619);
Color surfaceColor = const Color(0xFF191B20);
Color cardColor = const Color(0xFF22281C); // the accent mixed into the greys: selected things, chips
const mutedText = Color(0xFFB6BBC5);
Color dialogColor = const Color(0xFF1E2026); // dialogs, menus and sheets

/// A whole page opened in a dialog (a profile, a scoreboard). In glass it takes the look's own colour (the accent's or
/// the seasonal theme's glow) and gets darker with the glass sliders, but always covers what's behind enough to read:
/// [panelColor] alone let the page behind show through the words.
Color get pageDialogColor {
  final look = Appearance.instance;
  if (!look.glassy) return panelColor;
  final glow = look.seasonGlows?.first ?? accent;
  final dark = look.seeThrough && canSeeThrough ? look.seeThroughShade : look.glassTint;
  return Color.lerp(const Color(0xFF111216), glow, .1)!.withValues(alpha: .86 + .1 * dark);
}
const lineColor = Color(0x14FFFFFF); // thin borders around them

/// The colours people can pick as the app's accent.
const accentChoices = <(String, Color)>[
  ('Lime', defaultAccent),
  ('Mint', Color(0xFF6EE7B7)),
  ('Teal', Color(0xFF5EEAD4)),
  ('Sky', Color(0xFF7DD3FC)),
  ('Blue', Color(0xFF8AA8FF)),
  ('Violet', Color(0xFFC4B5FD)),
  ('Pink', Color(0xFFF9A8D4)),
  ('Red', Color(0xFFFF8A8A)),
  ('Orange', Color(0xFFFDBA74)),
  ('Yellow', Color(0xFFFDE68A)),
];

/// A seasonal look (Settings → Appearance → Seasonal theme): its own accent, a tint over the dark panels, the colours
/// of the glow behind frosted glass, falling snow, and its own sounds (`assets/sounds/<id>_*.wav`, see sounds.dart).
class SeasonalTheme {
  const SeasonalTheme({
    required this.id,
    required this.name,
    required this.description,
    required this.icon,
    required this.accent,
    required this.tint,
    required this.glows,
  });
  final String id;
  final String name;
  final String description;
  final IconData icon;
  final Color accent;
  final Color tint; // mixed faintly into the panels' greys
  final List<Color> glows; // three, for the glows behind frosted glass
}

const seasonalThemes = <SeasonalTheme>[
  SeasonalTheme(
    id: 'winter',
    name: 'Winter',
    description: 'Icy blues, falling snow and crystal chimes.',
    icon: Icons.ac_unit,
    accent: Color(0xFF9AD8FF),
    tint: Color(0xFF5AA0E6),
    glows: [Color(0xFF6FB6FF), Color(0xFFBFE6FF), Color(0xFF7C8CFF)],
  ),
  SeasonalTheme(
    id: 'christmas',
    name: 'Christmas',
    description: 'Red, green and gold, falling snow and sleigh bells.',
    icon: Icons.park_outlined,
    accent: Color(0xFFFF6B6B),
    tint: Color(0xFF2F9E5B),
    glows: [Color(0xFFE53935), Color(0xFFFFC857), Color(0xFF2EAD5F)],
  ),
];

/// How a message that @mentions you, or replies to one of yours, stands out (Settings → Appearance → Mentions and
/// replies): 'classic' (the gold it always had), 'theme' (the accent, or the seasonal theme's colours), one of
/// [highlightPresets], or 'custom' (two colours of your own, see [Appearance.highlightFrom]).
const highlightPresets = <(String, String, List<Color>)>[
  ('sunset', 'Sunset', [Color(0xFFFF5F6D), Color(0xFFFFC371)]),
  ('ocean', 'Ocean', [Color(0xFF2E9BFF), Color(0xFF5EEAD4)]),
  ('aurora', 'Aurora', [Color(0xFF6EE7B7), Color(0xFF8A7CFF)]),
  ('candy', 'Candy', [Color(0xFFF472B6), Color(0xFFA78BFA)]),
  ('ember', 'Ember', [Color(0xFFFF3D3D), Color(0xFFFF9A3D)]),
  ('ice', 'Ice', [Color(0xFFBFE6FF), Color(0xFF7C8CFF)]),
];

/// A message bubble that @mentions you or replies to you: the classic gold, or the picked colours as a gradient, dark
/// enough for white text, with a brighter outline in the same colours.
BoxDecoration highlightDecoration({
  BorderRadius borderRadius = const BorderRadius.all(Radius.circular(14)),
  List<BoxShadow>? boxShadow,
}) {
  final colors = Appearance.instance.highlightColors;
  if (colors.isEmpty) {
    return BoxDecoration(
      color: const Color(0xFF2C2A18),
      borderRadius: borderRadius,
      border: Border.all(color: const Color(0xFF7A6E2A)),
      boxShadow: boxShadow,
    );
  }
  const dark = Color(0xFF17181C);
  return BoxDecoration(
    gradient: LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [for (final c in colors) Color.alphaBlend(c.withValues(alpha: .25), dark)],
    ),
    borderRadius: borderRadius,
    border: GradientBoxBorder([for (final c in colors) Color.lerp(dark, c, .75)!]),
    boxShadow: boxShadow,
  );
}

SeasonalTheme? seasonalTheme(String? id) {
  for (final theme in seasonalThemes) {
    if (theme.id == id) return theme;
  }
  return null;
}

/// How the app looks: its accent colour, how big its text is, and the frosted glass look. Kept on this device.
class Appearance extends ChangeNotifier {
  Appearance._();
  static final instance = Appearance._();

  Color accentColor = defaultAccent;
  double textScale = 1;
  bool frosted = false;
  bool seeThrough = false; // the Windows app's window shows what's behind it (see glass_window.dart)
  String glassStyle = defaultGlassStyle; // ...in which of the glassStyles (see glass_window.dart)
  double glassBlur = .5; // how blurred it is with the custom blur style: 0 not at all, 1 the most
  double glassLevel = .5; // how see-through the glass is: 0 nearly solid, 1 nearly clear
  double glassTint = .5; // how dark the see-through window's tint is, from [glassLevel] (see _apply)
  double glassDarkness = 0; // extra darkness over the see-through window: 0 none, 1 nearly black (its own slider)
  String? season; // the seasonal theme in use (see [seasonalThemes]), or null for none
  bool snow = true; // whether snow falls with a seasonal theme
  bool snowAlone = false; // whether snow falls with no seasonal theme (see [snowing])
  String seasonSounds = 'theme'; // which sounds play: 'theme' (the seasonal theme's), 'usual', or a theme's id
  bool snowPile = true; // ...and piles up along the bottom
  bool snowSweep = true; // ...where the mouse (or a finger) brushes it away
  double snowSpeed = 1; // how fast the snow falls: 1 the usual (see [snowRange])
  double snowAmount = 1; // how much of it falls: 1 the usual
  double snowSize = 1; // how big the flakes are: 1 the usual
  // How much the snow may cost: 'low', 'medium' (the usual) or 'high' (see [snowQualities]). Kept per device, not on
  // the account: a phone and a gaming PC want different ones.
  String snowQuality = 'medium';
  bool snowPauseSharing = true; // the snow stops while you share your screen (it competes with the encoder)
  // Effects (snow, moving profile cards, sliding role names) only move while the app is the window you're using (on
  // a phone: open), and stop as soon as you switch away. Kept per device, not on the account.
  bool effectsOnlyInFront = true;
  // Moving pictures (GIF profile pictures) play all the time rather than only while you point at them, and with
  // [effectsOnlyInFront] off, they, banners, server icons and role pictures keep moving behind other windows too.
  // Kept per device, not on the account: it costs more processor (and battery on a phone).
  bool alwaysAnimate = false;

  /// [alwaysAnimate] and [animateBehind], for what shows moving pictures to follow without rebuilding on every other
  /// appearance change.
  static final picturesAlwaysMove = ValueNotifier<bool>(false);
  static final picturesMoveBehind = ValueNotifier<bool>(false);
  void _syncMoving() {
    picturesAlwaysMove.value = alwaysAnimate;
    picturesMoveBehind.value = animateBehind;
  }
  // How messages that @mention you or reply to you stand out (see [highlightPresets]), and the custom one's colours.
  String highlight = 'classic';
  int highlightFrom = 0xFF5F6D;
  int highlightTo = 0xFFC371;
  // The app's font (see font_choices.dart's appFontChoices), kept per device, not on the account: installed fonts and
  // your own file are this device's. [appFontName]: the installed font's name; [ownFontName]: your file's name.
  String appFont = 'inter';
  String appFontName = '';
  String ownFontName = '';
  String? _ownFamily; // your file, once loaded

  static String _knownHighlight(Object? v) =>
      v == 'theme' || v == 'custom' || highlightPresets.any((p) => p.$1 == v) ? v as String : 'classic';

  /// The colours of the highlight in use, from one side of the message to the other: empty for the classic gold.
  List<Color> get highlightColors {
    switch (highlight) {
      case 'theme':
        final glows = seasonGlows;
        return glows != null ? [glows[0], glows[1]] : [accentColor, accentColor];
      case 'custom':
        return [Color(0xFF000000 | highlightFrom), Color(0xFF000000 | highlightTo)];
    }
    for (final (id, _, colors) in highlightPresets) {
      if (id == highlight) return colors;
    }
    return const [];
  }

  void setHighlight(String choice) {
    highlight = _knownHighlight(choice);
    unawaited(_prefs?.setString('appearance.highlight', highlight));
    _changed();
  }

  /// The custom highlight's two colours (RGB, no alpha); picking one also picks the custom highlight.
  void setHighlightColors({int? from, int? to}) {
    highlightFrom = (from ?? highlightFrom) & 0xFFFFFF;
    highlightTo = (to ?? highlightTo) & 0xFFFFFF;
    highlight = 'custom';
    unawaited(_prefs?.setInt('appearance.highlightFrom', highlightFrom));
    unawaited(_prefs?.setInt('appearance.highlightTo', highlightTo));
    unawaited(_prefs?.setString('appearance.highlight', highlight));
    _changed();
  }

  /// The snow's quality choices: id, name and what it does.
  static const snowQualities = [
    ('low', 'Low', 'Fewer flakes, drawn less often, nothing settles on the bars. Stops as soon as the app isn\'t the focused window.'),
    ('medium', 'Medium', 'The usual.'),
    ('high', 'High', 'The best look: smoother movement, soft glowing flakes, a few big ones up close and gusts of wind. Uses the most.'),
  ];
  static String _knownQuality(Object? v) => snowQualities.any((q) => q.$1 == v) ? v as String : 'medium';

  /// The lowest and highest each snow slider goes, as a multiple of the usual.
  static const snowRange = (min: .25, max: 3.0);
  static double _snowValue(Object? v) => v is num ? v.toDouble().clamp(snowRange.min, snowRange.max) : 1.0;

  SeasonalTheme? get seasonTheme => seasonalTheme(season);

  /// The seasonal theme's own glow colours, while its accent is still in use. Once another accent is picked, the
  /// glow behind frosted glass (and the "theme" highlight) follow that accent instead.
  List<Color>? get seasonGlows {
    final theme = seasonTheme;
    return theme != null && theme.accent.toARGB32() == accentColor.toARGB32() ? theme.glows : null;
  }

  /// Whether snow falls now: with a seasonal theme its own switch, without one a switch of its own, so snow can be
  /// had without the theme's colours (and a theme without snow).
  bool get snowing => seasonTheme != null ? snow : snowAlone;

  /// The sounds' choices: the seasonal theme's (whichever is on), the usual ones, or a theme's, whatever the look.
  static String _knownSounds(Object? v) =>
      v == 'usual' || seasonalThemes.any((t) => t.id == v) ? v as String : 'theme';

  /// The seasonal sounds playing ('winter', 'christmas'), or null for the usual ones.
  String? get soundSet => switch (seasonSounds) {
    'theme' => season,
    'usual' => null,
    final id => id,
  };

  /// How dark the black tint over the see-through window is: the see-through slider's tint, with the darkness slider's
  /// extra black on top (it darkens what shows through without making the panels any more solid).
  double get seeThroughShade => (glassTint + (1 - glassTint) * glassDarkness * .9).clamp(0, .97);
  SharedPreferences? _prefs;

  /// Whether the panels are see-through: frosted glass, or the see-through window.
  bool get glassy => frosted || (seeThrough && canSeeThrough);

  static const minTextScale = .8;
  static const maxTextScale = 1.4;

  Future<void> load() async {
    final prefs = _prefs = await SharedPreferences.getInstance();
    accentColor = Color(prefs.getInt('appearance.accent') ?? defaultAccent.toARGB32());
    textScale = (prefs.getDouble('appearance.textScale') ?? 1).clamp(minTextScale, maxTextScale);
    frosted = prefs.getBool('appearance.frosted') ?? false;
    glassLevel = (prefs.getDouble('appearance.glassLevel') ?? .5).clamp(0, 1);
    glassBlur = (prefs.getDouble('appearance.glassBlur') ?? .5).clamp(0, 1);
    glassDarkness = (prefs.getDouble('appearance.glassDarkness') ?? 0).clamp(0, 1);
    seeThrough = canSeeThrough && (prefs.getBool('appearance.seeThrough') ?? false);
    // Before the styles, Mica was a switch of its own.
    glassStyle = _knownStyle(
      prefs.getString('appearance.glassStyle') ?? (prefs.getBool('appearance.wallpaperGlass') == true ? 'wallpaper' : null),
    );
    season = seasonalTheme(prefs.getString('appearance.season'))?.id;
    snow = prefs.getBool('appearance.snow') ?? true;
    snowAlone = prefs.getBool('appearance.snowAlone') ?? false;
    seasonSounds = _knownSounds(prefs.getString('appearance.seasonSounds'));
    snowPile = prefs.getBool('appearance.snowPile') ?? true;
    snowSweep = prefs.getBool('appearance.snowSweep') ?? true;
    snowSpeed = _snowValue(prefs.getDouble('appearance.snowSpeed'));
    snowAmount = _snowValue(prefs.getDouble('appearance.snowAmount'));
    snowSize = _snowValue(prefs.getDouble('appearance.snowSize'));
    snowQuality = _knownQuality(prefs.getString('appearance.snowQuality'));
    snowPauseSharing = prefs.getBool('appearance.snowPauseSharing') ?? true;
    effectsOnlyInFront = prefs.getBool('appearance.effectsOnlyInFront') ?? true;
    alwaysAnimate = prefs.getBool('appearance.alwaysAnimate') ?? false;
    _syncMoving();
    highlight = _knownHighlight(prefs.getString('appearance.highlight'));
    highlightFrom = (prefs.getInt('appearance.highlightFrom') ?? highlightFrom) & 0xFFFFFF;
    highlightTo = (prefs.getInt('appearance.highlightTo') ?? highlightTo) & 0xFFFFFF;
    appFont = _knownFont(prefs.getString('appearance.font'));
    appFontName = prefs.getString('appearance.fontName') ?? '';
    ownFontName = prefs.getString('appearance.ownFontName') ?? '';
    if (appFont == 'file') unawaited(_loadOwnFont());
    _apply();
    if (seeThrough) unawaited(setSeeThrough(true, style: glassStyle, blur: glassBlur));
  }

  static String _knownFont(Object? v) => appFontChoices.any((c) => c.$1 == v) ? v as String : 'inter';

  /// Your font file, from this device (the app opens in Inter until it's in).
  Future<void> _loadOwnFont() async {
    final bytes = await readOwnFont();
    final family = bytes == null ? null : await loadOwnFontFamily(bytes);
    if (family == null || appFont != 'file') return;
    _ownFamily = family;
    _changed();
  }

  /// Picks the app's font: 'inter', 'system', or 'installed' / 'file' once one is given (see [setInstalledFont] and
  /// [setOwnFont]).
  void setAppFont(String choice) {
    appFont = _knownFont(choice);
    unawaited(_prefs?.setString('appearance.font', appFont));
    if (appFont == 'file' && _ownFamily == null && ownFontName.isNotEmpty) unawaited(_loadOwnFont());
    _changed();
  }

  /// The app in a font installed on this computer, by its name ("Segoe UI", "Comic Sans MS").
  void setInstalledFont(String name) {
    appFontName = name.trim();
    unawaited(_prefs?.setString('appearance.fontName', appFontName));
    setAppFont(appFontName.isEmpty ? 'inter' : 'installed');
  }

  /// The app in a font file you picked ([name]: the file's name, to show). Gives what went wrong, or null.
  Future<String?> setOwnFont(Uint8List bytes, String name) async {
    if (bytes.length > maxOwnFontBytes) return 'That file is too big. Fonts can be up to ${maxOwnFontBytes >> 20} MB.';
    final family = await loadOwnFontFamily(bytes);
    if (family == null) return 'That isn’t a font the app can use. Pick a .ttf or .otf file.';
    try {
      await writeOwnFont(bytes);
    } catch (e) {
      return 'Couldn’t keep the font on this device: $e';
    }
    _ownFamily = family;
    ownFontName = name;
    unawaited(_prefs?.setString('appearance.ownFontName', name));
    setAppFont('file');
    return null;
  }

  /// The family the app's text is in, from the choice (Inter where the choice can't be used, or isn't loaded yet).
  String? get _fontFamily => switch (appFont) {
    'system' => kIsWeb ? 'Inter' : null,
    'installed' => canUseInstalledFonts && appFontName.isNotEmpty ? appFontName : 'Inter',
    'file' => _ownFamily ?? 'Inter',
    _ => 'Inter',
  };

  void setAccent(Color color) {
    accentColor = color;
    unawaited(_prefs?.setInt('appearance.accent', color.toARGB32()));
    _changed();
  }

  /// Picks a seasonal theme ([id] null for none). It brings its own accent colour, which can still be changed after.
  void setSeason(String? id) {
    final theme = seasonalTheme(id);
    season = theme?.id;
    accentColor = theme?.accent ?? defaultAccent;
    unawaited(_prefs?.setInt('appearance.accent', accentColor.toARGB32()));
    if (season == null) {
      unawaited(_prefs?.remove('appearance.season'));
    } else {
      unawaited(_prefs?.setString('appearance.season', season!));
    }
    _changed();
  }

  /// Snow on or off: with a seasonal theme for it, without one on its own (see [snowing]).
  void setSnow(bool on) {
    if (seasonTheme != null) {
      snow = on;
      unawaited(_prefs?.setBool('appearance.snow', on));
    } else {
      snowAlone = on;
      unawaited(_prefs?.setBool('appearance.snowAlone', on));
    }
    _changed();
  }

  void setSeasonSounds(String choice) {
    seasonSounds = _knownSounds(choice);
    unawaited(_prefs?.setString('appearance.seasonSounds', seasonSounds));
    _changed();
  }

  void setSnowPile(bool on) {
    snowPile = on;
    unawaited(_prefs?.setBool('appearance.snowPile', on));
    _changed();
  }

  void setSnowSweep(bool on) {
    snowSweep = on;
    unawaited(_prefs?.setBool('appearance.snowSweep', on));
    _changed();
  }

  void setSnowSpeed(double v) {
    snowSpeed = _snowValue(v);
    _saveSlider('snowSpeed', () => snowSpeed);
    _changed();
  }

  void setSnowAmount(double v) {
    snowAmount = _snowValue(v);
    _saveSlider('snowAmount', () => snowAmount);
    _changed();
  }

  void setSnowSize(double v) {
    snowSize = _snowValue(v);
    _saveSlider('snowSize', () => snowSize);
    _changed();
  }

  void setSnowQuality(String quality) {
    snowQuality = _knownQuality(quality);
    unawaited(_prefs?.setString('appearance.snowQuality', snowQuality));
    _changed();
  }

  void setSnowPauseSharing(bool on) {
    snowPauseSharing = on;
    unawaited(_prefs?.setBool('appearance.snowPauseSharing', on));
    _changed();
  }

  void setEffectsOnlyInFront(bool on) {
    effectsOnlyInFront = on;
    unawaited(_prefs?.setBool('appearance.effectsOnlyInFront', on));
    _syncMoving();
    _changed();
  }

  void setAlwaysAnimate(bool on) {
    alwaysAnimate = on;
    unawaited(_prefs?.setBool('appearance.alwaysAnimate', on));
    _syncMoving();
    _changed();
  }

  /// Whether pictures that move should keep moving now that the app isn't the window you're using: only with
  /// [alwaysAnimate] on and [effectsOnlyInFront] off.
  bool get animateBehind => alwaysAnimate && !effectsOnlyInFront;

  void setTextScale(double scale) {
    textScale = scale.clamp(minTextScale, maxTextScale);
    _saveSlider('textScale', () => textScale);
    _changed();
  }

  void setFrosted(bool on) {
    frosted = on;
    unawaited(_prefs?.setBool('appearance.frosted', on));
    _changed();
  }

  void setSeeThroughWindow(bool on) {
    seeThrough = on && canSeeThrough;
    unawaited(_prefs?.setBool('appearance.seeThrough', seeThrough));
    unawaited(setSeeThrough(seeThrough, style: glassStyle, blur: glassBlur));
    _changed();
  }

  void setGlassStyle(String style) {
    glassStyle = _knownStyle(style);
    unawaited(_prefs?.setString('appearance.glassStyle', glassStyle));
    unawaited(setSeeThrough(seeThrough, style: glassStyle, blur: glassBlur));
    _changed();
  }

  // [style] if this PC has it, else the default (Windows acrylic where Windows has it, else clear).
  static String _knownStyle(String? style) =>
      glassStyles.any((s) => s.$1 == style) ? style! : defaultGlassStyle;

  void setGlassLevel(double level) {
    glassLevel = level.clamp(0, 1);
    _saveSlider('glassLevel', () => glassLevel);
    _changed();
  }

  void setGlassBlur(double blur) {
    glassBlur = blur.clamp(0, 1);
    _saveSlider('glassBlur', () => glassBlur);
    unawaited(setCustomBlur(glassBlur));
    _changed();
  }

  void setGlassDarkness(double darkness) {
    glassDarkness = darkness.clamp(0, 1);
    _saveSlider('glassDarkness', () => glassDarkness);
    _changed();
  }

  void reset() {
    glassLevel = .5;
    glassBlur = .5;
    glassDarkness = 0;
    if (seeThrough) unawaited(setSeeThrough(false));
    seeThrough = false;
    glassStyle = defaultGlassStyle;
    accentColor = defaultAccent;
    textScale = 1;
    frosted = false;
    season = null;
    snow = true;
    snowAlone = false;
    seasonSounds = 'theme';
    snowPile = true;
    snowSweep = true;
    snowSpeed = 1;
    snowAmount = 1;
    snowSize = 1;
    snowQuality = 'medium';
    snowPauseSharing = true;
    effectsOnlyInFront = true;
    alwaysAnimate = false;
    _syncMoving();
    highlight = 'classic';
    highlightFrom = 0xFF5F6D;
    highlightTo = 0xFFC371;
    appFont = 'inter';
    for (final key in ['appearance.font', 'appearance.highlight', 'appearance.highlightFrom', 'appearance.highlightTo', 'appearance.snowQuality', 'appearance.snowPauseSharing', 'appearance.effectsOnlyInFront', 'appearance.alwaysAnimate', 'appearance.season', 'appearance.snow', 'appearance.snowAlone', 'appearance.seasonSounds', 'appearance.snowPile', 'appearance.snowSweep', 'appearance.snowSpeed', 'appearance.snowAmount', 'appearance.snowSize', 'appearance.accent', 'appearance.textScale', 'appearance.frosted', 'appearance.seeThrough', 'appearance.glassLevel', 'appearance.glassBlur', 'appearance.glassDarkness', 'appearance.wallpaperGlass', 'appearance.glassStyle']) {
      dropSoon(key);
      unawaited(_prefs?.remove(key));
    }
    _changed();
  }

  /// A slider: the look follows it at once, the choice is saved once it has stopped.
  void _saveSlider(String name, double Function() value) {
    final prefs = _prefs;
    if (prefs == null) return;
    saveSoon('appearance.$name', () => unawaited(prefs.setDouble('appearance.$name', value())));
  }

  void _changed() {
    _apply();
    notifyListeners();
  }

  // Sets the colour variables above from the choices.
  void _apply() {
    final glass = glassy;
    final theme = seasonTheme;
    Sounds.instance.soundSet = soundSet;
    appFontFamily = _fontFamily;
    accent = accentColor;
    // Dark text on light accents, white on dark ones; tinted with the accent so it doesn't look grey.
    accentInk = accent.computeLuminance() > .35 ? Color.lerp(Colors.black, accent, .14)! : Colors.white;
    Color tint(int rgb, double alpha) => Color(rgb).withValues(alpha: alpha.clamp(0, .96));
    if (seeThrough && canSeeThrough) {
      // See-through window: the slider's tint is drawn once, behind everything (see AppBackground). The panels lie
      // on top of each other (the page on the panel on the rail), so each only adds a faint shade: with a full tint
      // each, they added up to nearly solid black. Over Windows' own milky glass (acrylic, Mica) the tint stays
      // darker, as less of it there only lets more of Windows' grey layer through, not more of what's behind.
      // At the clear end, fade out the last of the black tint and halve the stacked panel
      // shades. Keep the usual midpoint, darker tint slider and Windows acrylic/Mica unchanged.
      final milky = isMilkyGlass(glassStyle);
      final clearer = milky ? 0.0 : (2 * glassLevel - 1).clamp(0.0, 1.0);
      glassTint = milky ? .8 - .4 * glassLevel : .75 - .72 * glassLevel - .03 * clearer;
      railColor = tint(0xFF0B0C0F, .14 - .07 * clearer);
      panelColor = tint(0xFF111216, .07 - .035 * clearer);
      surfaceColor = const Color(0x00000000);
    } else {
      // In frosted glass, the panels are see-through so the glow behind the app shows through them, each a dark
      // tint as see-through as the slider says.
      final see = (.80 - .72 * glassLevel).clamp(.06, .95);
      glassTint = see;
      railColor = glass ? tint(0xFF0B0C0F, see + .12) : const Color(0xFF111215);
      panelColor = glass ? tint(0xFF111216, see + .05) : const Color(0xFF151619);
      surfaceColor = glass ? tint(0xFF16181C, see) : const Color(0xFF191B20);
      // A seasonal theme mixes its colour faintly into the solid panels (only there: the glass keeps its tints).
      if (theme != null && !glass) {
        Color season(Color base, double amount) => Color.alphaBlend(theme.tint.withValues(alpha: amount), base);
        railColor = season(railColor, .05);
        panelColor = season(panelColor, .06);
        surfaceColor = season(surfaceColor, .07);
      }
    }
    // Dialogs and menus stay nearly solid, so what's behind doesn't show through their words.
    dialogColor = glass ? const Color(0xF21E2026) : const Color(0xFF1E2026);
    cardColor = Color.alphaBlend(accent.withValues(alpha: .1), const Color(0xFF1C1E22));
    if (glass) cardColor = cardColor.withValues(alpha: (glassTint * .6 + .2).clamp(.2, .9));
  }
}

/// Behind the whole app in frosted glass: soft glows in the accent colour (and colours next to it) on near-black,
/// which show through the see-through panels. Plain near-black otherwise.
class AppBackground extends StatelessWidget {
  const AppBackground({super.key, required this.child, this.grain = true});
  final Widget child;

  /// Lays [_Grain] over everything. Off where another AppBackground with it already covers this one.
  final bool grain;

  /// How many pages cover the whole screen with something opaque: a stream or camera watched full screen on a phone.
  /// Nothing of the background shows then, so the app's own isn't drawn. An Android phone draws the whole screen again
  /// for every picture of the video, with everything under and over it.
  static final covers = ValueNotifier(0);

  @override
  Widget build(BuildContext context) {
    final look = Appearance.instance;
    if (!look.glassy) return child;
    // See-through window: Windows paints the blurred desktop behind. A black tint goes over it first, so a bright
    // desktop doesn't make the app bright, then (with frosted glass on) faint glows.
    final clear = look.seeThrough && canSeeThrough;
    final glow0 = clear ? (look.frosted ? .25 : 0.0) : 1.0; // how strong the glows are
    final hsl = HSLColor.fromColor(accent);
    final seasonGlows = look.seasonGlows;
    // A seasonal theme glows in its own colours (until another accent is picked); otherwise the accent and the
    // colours next to it.
    Color hue(double shift, double alpha) => seasonGlows != null
        ? seasonGlows[shift == 0 ? 0 : (shift > 0 ? 1 : 2)].withValues(alpha: alpha)
        : hsl.withHue((hsl.hue + shift) % 360).withSaturation(min(1, hsl.saturation * .9)).toColor().withValues(alpha: alpha);
    final base = clear ? Colors.black.withValues(alpha: look.seeThroughShade) : const Color(0xFF07080A);
    final glows = [
      (const Alignment(-1, -1.1), hue(0, .6 * glow0), 1.2),
      (const Alignment(1.1, -.2), hue(55, .45 * glow0), 1.0),
      (const Alignment(-.2, 1.2), hue(-50, .5 * glow0), 1.1),
    ];
    return Stack(
      children: [
        // Drawn once and kept: nothing in it moves, so it isn't painted again while the app is used.
        Positioned.fill(
          child: _BackgroundLayer(
            goes: grain && !clear,
            child: !kIsWeb && !clear && defaultTargetPlatform == TargetPlatform.android
                ? GlowPicture(base: base, glows: glows, main: grain)
                : Stack(
                    children: [
                      Positioned.fill(child: ColoredBox(color: base)),
                      // (fully transparent ones would still be blended over the whole window every frame)
                      if (glow0 > 0) for (final (at, color, radius) in glows)
                        Positioned.fill(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: RadialGradient(center: at, radius: radius, colors: [color, color.withValues(alpha: 0)]),
                            ),
                          ),
                        ),
                    ],
                  ),
          ),
        ),
        Positioned.fill(child: RepaintBoundary(child: child)),
        // Not in the see-through window: there Windows blends it with the desktop behind and it shows as grain.
        if (grain && !clear) const Positioned.fill(child: IgnorePointer(child: _BackgroundLayer(child: _Grain()))),
      ],
    );
  }
}

/// Kept as it was painted, as in a [RepaintBoundary], and left out while a page covers the screen
/// ([AppBackground.covers]) if it [goes] then. What's in it stays made, with the picture kept of the glows, so it's
/// there again in the very frame in which a menu or another page opens over that page.
class _BackgroundLayer extends SingleChildRenderObjectWidget {
  const _BackgroundLayer({this.goes = true, super.child});
  final bool goes;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderBackgroundLayer(goes);

  @override
  void updateRenderObject(BuildContext context, _RenderBackgroundLayer renderObject) => renderObject.goes = goes;
}

class _RenderBackgroundLayer extends RenderProxyBox {
  _RenderBackgroundLayer(this._goes);
  bool _goes;
  set goes(bool value) {
    if (value == _goes) return;
    _goes = value;
    markNeedsPaint();
  }

  @override
  bool get isRepaintBoundary => true;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    AppBackground.covers.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    AppBackground.covers.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_goes && AppBackground.covers.value > 0) return;
    super.paint(context, offset);
  }
}

/// Faint noise over the whole app in frosted glass (not in the see-through window, where it showed as grain). The glows are soft and dark, and the see-through panels on top
/// squeeze them into a few shades, so on a screen's 256 levels they showed as flat steps with hard edges (banding).
/// Adding 0-2 levels of random noise at the very end breaks those edges up, which the glows' own smoothing can't, as
/// the panels' tint undoes it. Too faint to see as grain. Made per pixel by a shader (shaders/grain.frag): a repeated
/// noise picture showed its repeats as a grid.
class _Grain extends StatefulWidget {
  const _Grain();

  @override
  State<_Grain> createState() => _GrainState();
}

class _GrainState extends State<_Grain> {
  static Future<ui.FragmentProgram?>? _loading;
  ui.FragmentShader? _shader;

  @override
  void initState() {
    super.initState();
    (_loading ??= ui.FragmentProgram.fromAsset('shaders/grain.frag').then<ui.FragmentProgram?>(
      (program) => program,
      onError: (Object e) {
        debugPrint('Grain shader: $e');
        return null;
      },
    )).then((program) {
      if (mounted && program != null) setState(() => _shader = program.fragmentShader());
    });
  }

  @override
  void dispose() {
    _shader?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final shader = _shader;
    if (shader == null) return const SizedBox.expand();
    return CustomPaint(painter: _GrainPainter(shader), size: Size.infinite);
  }
}

class _GrainPainter extends CustomPainter {
  _GrainPainter(this.shader);
  final ui.FragmentShader shader;

  // Added (plus): each pixel gets 0-2 levels lighter, and where the window is see-through nothing shows.
  @override
  void paint(Canvas canvas, Size size) => canvas.drawRect(
    Offset.zero & size,
    Paint()
      ..shader = shader
      ..blendMode = BlendMode.plus,
  );

  @override
  bool shouldRepaint(_GrainPainter old) => old.shader != shader;
}

/// [showDialog], with what's behind the dialog blurred in frosted glass.
Future<T?> showAppDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  Color? barrierColor,
}) {
  // A toast from the previous screen can cover a new dialog's action buttons on phones.
  _dismissToast();
  return showDialog<T>(
  context: context,
  animationStyle: MediaQuery.disableAnimationsOf(context)
      ? AnimationStyle.noAnimation
      : const AnimationStyle(duration: Duration(milliseconds: 180), curve: Curves.easeOutCubic, reverseCurve: Curves.easeInQuad),
  barrierDismissible: barrierDismissible,
  barrierColor: barrierColor ??
      (Appearance.instance.glassy ? Colors.black.withValues(alpha: _blurBehind(context) ? .24 : .35) : null),
  builder: (context) => _blurBehind(context)
      ? LargeBlur(child: BackdropFilter(filter: popupBlur(context), child: builder(context)))
      : builder(context),
  );
}

// Large blurs can look blocky on Windows when the renderer stretches a downsampled backdrop.
// Keep one pass near 14 physical pixels at desktop scaling, with enough softness on high-DPI screens.
ImageFilter popupBlur(BuildContext context, {double mobileSigma = 14}) {
  if (_mobilePlatform) return ImageFilter.blur(sigmaX: mobileSigma, sigmaY: mobileSigma);
  final sigma = (14 / MediaQuery.devicePixelRatioOf(context)).clamp(8.0, 10.0).toDouble();
  return ImageFilter.blur(sigmaX: sigma, sigmaY: sigma, tileMode: ui.TileMode.mirror);
}

bool get _mobilePlatform =>
    defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS;

/// A colour filter that makes colours [s] times as saturated (1: as they are).
ColorFilter saturate(double s) {
  const r = .2126, g = .7152, b = .0722;
  final i = 1 - s;
  return ColorFilter.matrix([
    r * i + s, g * i, b * i, 0, 0, //
    r * i, g * i + s, b * i, 0, 0,
    r * i, g * i, b * i + s, 0, 0,
    0, 0, 0, 1, 0,
  ]);
}

/// Disposes [owned] (a dialog's text controllers) once [child] leaves the screen for good: for a dialog, after its
/// closing animation. Not right after `await showDialog`, which returns as the dialog starts closing, while its
/// text fields are still drawn.
class DisposeWith extends StatefulWidget {
  const DisposeWith(this.owned, {super.key, required this.child});
  final List<ChangeNotifier> owned;
  final Widget child;

  @override
  State<DisposeWith> createState() => _DisposeWithState();
}

class _DisposeWithState extends State<DisposeWith> {
  @override
  void dispose() {
    for (final thing in widget.owned) {
      thing.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

// The blur behind a popup: only on PCs and big screens. A blur is redone every frame something moves on screen
// (even a blinking cursor), which phones feel; there the popup just gets a darker backdrop.
bool _blurBehind(BuildContext context) =>
    Appearance.instance.glassy &&
    !_mobilePlatform &&
    MediaQuery.sizeOf(context).shortestSide >= 600;

/// The app's theme, in the colours, font and look of now. The same one again while nothing it's made of has changed:
/// two made alike are never equal (their buttons' colours are functions), so the app took any change in Appearance, also
/// one without a colour (the snow, the text size, a sound), for another theme. It blended from one to the other, which
/// builds most of the app in every frame for a fifth of a second, and with a slider at every step.
ThemeData buildTheme() {
  // Everything [_newTheme] reads that can change. Something new it reads has to be added here.
  final from = [
    accent,
    accentInk,
    cardColor,
    surfaceColor,
    railColor,
    panelColor,
    dialogColor,
    appFontFamily,
    Appearance.instance.glassy,
    defaultTargetPlatform, // (only in tests)
  ];
  if (_theme case final last? when listEquals(from, _themeOf)) return last;
  _themeOf = from;
  return _theme = _newTheme();
}

ThemeData? _theme;
List<Object?> _themeOf = const [];

ThemeData _newTheme() {
  final scheme = ColorScheme.fromSeed(seedColor: accent, brightness: Brightness.dark).copyWith(
    primary: accent,
    onPrimary: accentInk,
    secondaryContainer: cardColor,
    onSecondaryContainer: accent,
    surface: surfaceColor,
    error: danger,
    // Plain dark greys for dialogs, menus and sheets, like the rest of the app (the default is tinted olive green).
    surfaceTint: Colors.transparent,
    surfaceContainerLowest: railColor,
    surfaceContainerLow: panelColor,
    surfaceContainer: surfaceColor,
    surfaceContainerHigh: dialogColor,
    surfaceContainerHighest: const Color(0xFF262930),
  );
  // The controls look like Apple's (iPhone and Mac) rather than Android's: continuous, gently rounded corners (the
  // squircle Apple uses, see [soft]) instead of circles and pills, filled controls without outlines, the iPhone's
  // switch and segmented control, a white slider knob, and no ripples.
  final phone = defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS;
  final control = soft(8);
  final framed = soft(12, side: const BorderSide(color: lineColor));
  WidgetStateProperty<T> by<T>(T Function(Set<WidgetState> s) f) => WidgetStateProperty.resolveWith(f);
  final hover = Colors.white.withValues(alpha: .06), press = Colors.white.withValues(alpha: .1);
  final overlay = by<Color?>(
    (s) => s.contains(WidgetState.pressed)
        ? press
        : s.contains(WidgetState.hovered) || s.contains(WidgetState.focused)
        ? hover
        : null,
  );
  // Apple's buttons dim a little when pressed rather than getting a coloured wash.
  final dim = by<Color?>(
    (s) => s.contains(WidgetState.pressed)
        ? Colors.black.withValues(alpha: .14)
        : s.contains(WidgetState.hovered)
        ? Colors.white.withValues(alpha: .07)
        : null,
  );
  TextStyle font(double size, FontWeight weight, [Color? color]) =>
      TextStyle(
        fontFamily: appFontFamily,
        fontFamilyFallback: appFontFallback,
        fontSize: size,
        fontWeight: weight,
        color: color,
        letterSpacing: -.1,
      );
  final menuStyle = MenuStyle(
    backgroundColor: WidgetStatePropertyAll(dialogColor),
    surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
    shape: WidgetStatePropertyAll(framed),
    elevation: const WidgetStatePropertyAll(12),
    shadowColor: const WidgetStatePropertyAll(Colors.black),
    padding: const WidgetStatePropertyAll(EdgeInsets.all(5)),
  );
  final density = phone ? const VisualDensity(horizontal: -1, vertical: -2) : VisualDensity.compact;
  final theme = ThemeData(
    colorScheme: scheme,
    fontFamily: appFontFamily,
    fontFamilyFallback: appFontFallback,
    visualDensity: density,
    materialTapTargetSize: phone ? MaterialTapTargetSize.padded : MaterialTapTargetSize.shrinkWrap,
    // In frosted glass, pages open at once: the usual zoom paints a solid backdrop over the glow while it runs,
    // and a fade over the glass was slow and choppy. Otherwise phones slide pages in as on the iPhone (Android
    // too), and PCs and the website fade them in, as on a Mac.
    pageTransitionsTheme: PageTransitionsTheme(
      builders: {
        for (final p in TargetPlatform.values)
          p: Appearance.instance.glassy
              ? const _NoTransitions()
              : p == TargetPlatform.android || p == TargetPlatform.iOS
              ? const CupertinoPageTransitionsBuilder()
              : const _SoftTransitions(),
      },
    ),
    scaffoldBackgroundColor: surfaceColor,
    canvasColor: panelColor,
    dividerColor: Colors.white10,
    splashFactory: NoSplash.splashFactory,
    splashColor: Colors.transparent,
    highlightColor: press,
    hoverColor: hover,
    focusColor: hover,
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: accent,
      selectionColor: accent.withValues(alpha: .3),
      selectionHandleColor: accent,
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: panelColor,
      elevation: 0,
      scrolledUnderElevation: 0,
      surfaceTintColor: Colors.transparent,
      centerTitle: defaultTargetPlatform == TargetPlatform.iOS || defaultTargetPlatform == TargetPlatform.android,
      toolbarHeight: phone ? 50 : 46,
      titleTextStyle: font(16, FontWeight.w600, Colors.white),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: railColor,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      hintStyle: TextStyle(color: mutedText.withValues(alpha: .7)),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide.none),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: ButtonStyle(
        minimumSize: WidgetStatePropertyAll(Size(0, phone ? 40 : 34)),
        padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 16)),
        shape: WidgetStatePropertyAll(control),
        overlayColor: dim,
        textStyle: WidgetStatePropertyAll(font(14, FontWeight.w600)),
        splashFactory: NoSplash.splashFactory,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: ButtonStyle(
        shape: WidgetStatePropertyAll(control),
        overlayColor: by(
          (s) => s.contains(WidgetState.pressed)
              ? accent.withValues(alpha: .14)
              : s.contains(WidgetState.hovered)
              ? accent.withValues(alpha: .08)
              : null,
        ),
        textStyle: WidgetStatePropertyAll(font(14, FontWeight.w500)),
        splashFactory: NoSplash.splashFactory,
      ),
    ),
    // Apple's grey "bordered" button: filled, no outline.
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: ButtonStyle(
        minimumSize: WidgetStatePropertyAll(Size(0, phone ? 40 : 34)),
        padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 16)),
        shape: WidgetStatePropertyAll(control),
        foregroundColor: by((s) => s.contains(WidgetState.disabled) ? Colors.white38 : Colors.white),
        backgroundColor: by((s) => Colors.white.withValues(alpha: s.contains(WidgetState.disabled) ? .05 : .11)),
        side: const WidgetStatePropertyAll(BorderSide.none),
        overlayColor: dim,
        textStyle: WidgetStatePropertyAll(font(14, FontWeight.w500)),
        splashFactory: NoSplash.splashFactory,
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ButtonStyle(
        shape: WidgetStatePropertyAll(control),
        elevation: const WidgetStatePropertyAll(0),
        backgroundColor: WidgetStatePropertyAll(Colors.white.withValues(alpha: .11)),
        foregroundColor: const WidgetStatePropertyAll(Colors.white),
        overlayColor: dim,
        textStyle: WidgetStatePropertyAll(font(14, FontWeight.w500)),
        splashFactory: NoSplash.splashFactory,
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(
        shape: WidgetStatePropertyAll(control),
        overlayColor: overlay,
        splashFactory: NoSplash.splashFactory,
      ),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: accent,
      foregroundColor: accentInk,
      elevation: 3,
      focusElevation: 3,
      hoverElevation: 5,
      highlightElevation: 2,
      splashColor: Colors.transparent,
      shape: soft(14),
      smallSizeConstraints: const BoxConstraints.tightFor(width: 38, height: 38),
      extendedTextStyle: font(14, FontWeight.w600),
    ),
    // The few plain switches left look like the iPhone's: a white knob, the accent when on, grey when off (most use
    // [SmallSwitch], the iPhone's switch itself).
    switchTheme: SwitchThemeData(
      thumbColor: by((s) => s.contains(WidgetState.disabled) ? const Color(0xFF9A9DA4) : Colors.white),
      trackColor: by(
        (s) => s.contains(WidgetState.selected)
            ? accent.withValues(alpha: s.contains(WidgetState.disabled) ? .35 : 1)
            : Colors.white.withValues(alpha: .16),
      ),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
      trackOutlineWidth: const WidgetStatePropertyAll(0),
      thumbIcon: const WidgetStatePropertyAll(Icon(null)), // one knob size, on and off
      overlayColor: const WidgetStatePropertyAll(Colors.transparent),
      splashRadius: 0,
    ),
    checkboxTheme: CheckboxThemeData(
      shape: soft(5),
      side: WidgetStateBorderSide.resolveWith(
        (s) => s.contains(WidgetState.selected)
            ? BorderSide.none
            : BorderSide(color: Colors.white.withValues(alpha: s.contains(WidgetState.hovered) ? .45 : .3), width: 1.4),
      ),
      fillColor: by(
        (s) => s.contains(WidgetState.selected)
            ? accent.withValues(alpha: s.contains(WidgetState.disabled) ? .35 : 1)
            : Colors.white.withValues(alpha: .06),
      ),
      checkColor: WidgetStatePropertyAll(accentInk),
      overlayColor: const WidgetStatePropertyAll(Colors.transparent),
      splashRadius: 0,
    ),
    radioTheme: RadioThemeData(
      fillColor: by((s) => s.contains(WidgetState.selected) ? accent : Colors.white.withValues(alpha: .3)),
      overlayColor: const WidgetStatePropertyAll(Colors.transparent),
      splashRadius: 0,
    ),
    // Apple's slider: a thin track and a plain white knob with a soft shadow, no glow around it.
    sliderTheme: SliderThemeData(
      trackHeight: 4,
      activeTrackColor: accent,
      inactiveTrackColor: Colors.white.withValues(alpha: .14),
      secondaryActiveTrackColor: accent.withValues(alpha: .35),
      disabledActiveTrackColor: Colors.white24,
      disabledInactiveTrackColor: Colors.white10,
      thumbColor: Colors.white,
      disabledThumbColor: const Color(0xFF8A8D94),
      overlayColor: Colors.transparent,
      trackShape: const RoundedRectSliderTrackShape(),
      thumbShape: RoundSliderThumbShape(enabledThumbRadius: phone ? 11 : 9, elevation: 3, pressedElevation: 4),
      overlayShape: RoundSliderOverlayShape(overlayRadius: phone ? 16 : 12),
      tickMarkShape: SliderTickMarkShape.noTickMark,
      valueIndicatorShape: const RectangularSliderValueIndicatorShape(),
      valueIndicatorColor: dialogColor,
      valueIndicatorTextStyle: font(12, FontWeight.w600, Colors.white),
      showValueIndicator: ShowValueIndicator.onlyForDiscrete,
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: accent,
      linearTrackColor: Colors.white.withValues(alpha: .12),
      circularTrackColor: Colors.transparent,
      linearMinHeight: 4,
      borderRadius: BorderRadius.circular(2),
      strokeCap: StrokeCap.round,
      strokeWidth: 2.5,
    ),
    // The iPhone's segmented control: a grey track, the chosen part a lighter raised grey with white text, no
    // outlines and no tick.
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        shape: WidgetStatePropertyAll(control),
        side: WidgetStatePropertyAll(BorderSide(color: Colors.white.withValues(alpha: .07), width: 2)),
        backgroundColor: by(
          (s) => s.contains(WidgetState.selected)
              ? const Color(0xFF5B5E66).withValues(alpha: .75)
              : Colors.white.withValues(alpha: .07),
        ),
        foregroundColor: by(
          (s) => s.contains(WidgetState.disabled)
              ? Colors.white38
              : s.contains(WidgetState.selected)
              ? Colors.white
              : mutedText,
        ),
        iconColor: by((s) => s.contains(WidgetState.selected) ? Colors.white : mutedText),
        overlayColor: overlay,
        textStyle: WidgetStatePropertyAll(font(13, FontWeight.w600)),
        splashFactory: NoSplash.splashFactory,
      ),
    ),
    chipTheme: ChipThemeData(
      showCheckmark: false,
      backgroundColor: Colors.white.withValues(alpha: .08),
      selectedColor: accent.withValues(alpha: .22),
      disabledColor: Colors.white.withValues(alpha: .04),
      side: BorderSide.none,
      shape: soft(8),
      labelStyle: font(13, FontWeight.w500, Colors.white),
      secondaryLabelStyle: font(13, FontWeight.w600, accent),
      iconTheme: const IconThemeData(size: 16, color: mutedText),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    ),
    listTileTheme: ListTileThemeData(
      shape: control,
      iconColor: mutedText,
      selectedColor: accent,
      selectedTileColor: cardColor,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14),
      horizontalTitleGap: 12,
      minLeadingWidth: 22,
      minVerticalPadding: 6,
      titleTextStyle: font(14, FontWeight.w500, Colors.white),
      subtitleTextStyle: font(12.5, FontWeight.w400, mutedText).copyWith(height: 1.35),
    ),
    expansionTileTheme: ExpansionTileThemeData(
      shape: const Border(),
      collapsedShape: const Border(),
      iconColor: accent,
      collapsedIconColor: mutedText,
    ),
    tooltipTheme: TooltipThemeData(
      decoration: ShapeDecoration(
        color: dialogColor.withValues(alpha: 1),
        shape: soft(6, side: const BorderSide(color: lineColor)),
        shadows: const [BoxShadow(color: Colors.black45, blurRadius: 10, offset: Offset(0, 3))],
      ),
      textStyle: font(12, FontWeight.w500, Colors.white),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      waitDuration: const Duration(milliseconds: 450),
      exitDuration: Duration.zero,
    ),
    scrollbarTheme: ScrollbarThemeData(
      thickness: const WidgetStatePropertyAll(6),
      radius: const Radius.circular(3),
      thumbColor: by(
        (s) => Colors.white.withValues(alpha: s.contains(WidgetState.dragged) || s.contains(WidgetState.hovered) ? .32 : .18),
      ),
      crossAxisMargin: 2,
    ),
    dividerTheme: const DividerThemeData(color: Color(0x14FFFFFF), thickness: 1, space: 1),
    cardTheme: CardThemeData(
      color: surfaceColor,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: soft(12, side: const BorderSide(color: lineColor)),
    ),
    tabBarTheme: TabBarThemeData(
      labelColor: Colors.white,
      unselectedLabelColor: mutedText,
      indicatorColor: accent,
      indicatorSize: TabBarIndicatorSize.label,
      dividerColor: Colors.transparent,
      labelStyle: font(14, FontWeight.w600),
      unselectedLabelStyle: font(14, FontWeight.w500),
      overlayColor: overlay,
      splashFactory: NoSplash.splashFactory,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: dialogColor,
      surfaceTintColor: Colors.transparent,
      shape: soft(16, side: const BorderSide(color: lineColor)),
      titleTextStyle: font(17, FontWeight.w600, Colors.white).copyWith(letterSpacing: -.3),
      actionsPadding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
      barrierColor: Colors.black.withValues(alpha: .5),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: dialogColor,
      surfaceTintColor: Colors.transparent,
      shape: framed,
      elevation: 12,
      shadowColor: Colors.black,
      menuPadding: const EdgeInsets.all(5),
      labelTextStyle: WidgetStatePropertyAll(font(13.5, FontWeight.w400, Colors.white)),
    ),
    menuTheme: MenuThemeData(style: menuStyle),
    dropdownMenuTheme: DropdownMenuThemeData(menuStyle: menuStyle),
    menuButtonTheme: MenuButtonThemeData(
      style: ButtonStyle(
        shape: WidgetStatePropertyAll(soft(6)),
        overlayColor: by((s) => s.contains(WidgetState.hovered) || s.contains(WidgetState.focused) ? accent.withValues(alpha: .2) : null),
        splashFactory: NoSplash.splashFactory,
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: dialogColor,
      surfaceTintColor: Colors.transparent,
      dragHandleColor: Colors.white24,
      dragHandleSize: const Size(36, 5),
      shape: const RoundedSuperellipseBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
        side: BorderSide(color: lineColor),
      ),
      clipBehavior: Clip.antiAlias,
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: dialogColor.withValues(alpha: 1),
      contentTextStyle: font(14, FontWeight.w400, Colors.white),
      actionTextColor: accent,
      elevation: 8,
      shape: soft(14, side: const BorderSide(color: lineColor)),
    ),
    datePickerTheme: DatePickerThemeData(
      backgroundColor: dialogColor,
      surfaceTintColor: Colors.transparent,
      shape: soft(16, side: const BorderSide(color: lineColor)),
      headerBackgroundColor: panelColor,
      headerForegroundColor: Colors.white,
      dividerColor: lineColor,
      dayShape: const WidgetStatePropertyAll(CircleBorder()),
      dayOverlayColor: overlay,
      yearShape: WidgetStatePropertyAll(control),
      todayBorder: BorderSide.none,
      todayForegroundColor: by((s) => s.contains(WidgetState.selected) ? accentInk : accent),
      cancelButtonStyle: ButtonStyle(foregroundColor: const WidgetStatePropertyAll(mutedText), shape: WidgetStatePropertyAll(control)),
      confirmButtonStyle: ButtonStyle(shape: WidgetStatePropertyAll(control)),
    ),
    badgeTheme: BadgeThemeData(backgroundColor: danger, textColor: Colors.white),
  );
  // Tighter letters than Android's (it spaces small text out), titles semibold as on Apple's, list titles a size
  // down.
  TextStyle? tight(TextStyle? t) =>
      t?.copyWith(letterSpacing: (t.fontSize ?? 14) >= 20 ? -.4 : ((t.fontSize ?? 14) >= 15 ? -.2 : -.08));
  final text = theme.textTheme;
  return theme.copyWith(
    textTheme: text.copyWith(
      displayLarge: tight(text.displayLarge),
      displayMedium: tight(text.displayMedium),
      displaySmall: tight(text.displaySmall),
      headlineLarge: tight(text.headlineLarge),
      headlineMedium: tight(text.headlineMedium),
      headlineSmall: tight(text.headlineSmall),
      titleLarge: tight(text.titleLarge?.copyWith(fontSize: 19, fontWeight: FontWeight.w600)),
      titleMedium: tight(text.titleMedium?.copyWith(fontSize: 15, fontWeight: FontWeight.w600)),
      titleSmall: tight(text.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
      bodyLarge: tight(text.bodyLarge?.copyWith(fontSize: 15)),
      bodyMedium: tight(text.bodyMedium),
      bodySmall: tight(text.bodySmall),
      labelLarge: tight(text.labelLarge?.copyWith(fontWeight: FontWeight.w600)),
      labelMedium: tight(text.labelMedium),
      labelSmall: tight(text.labelSmall),
    ),
  );
}

/// Apple's rounded corner: a continuous curve (a squircle) rather than a quarter circle, so a corner flows into
/// its sides instead of looking stuck on.
RoundedSuperellipseBorder soft(double radius, {BorderSide side = BorderSide.none}) =>
    RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(radius), side: side);

/// Something inside a message that's dragged itself (a video's or voice message's seek bar): dragging the mouse on
/// it doesn't start highlighting messages (see the chat's `_dragDown`).
class DragsItself extends StatelessWidget {
  const DragsItself({super.key, required this.child});
  final Widget child;
  static const mark = #dragsItself;

  @override
  Widget build(BuildContext context) => MetaData(metaData: mark, child: child);
}

/// Scrolling as on the iPhone everywhere it's done by finger: lists bounce at their ends, instead of Android's
/// stretch.
class AppScrollBehavior extends MaterialScrollBehavior {
  const AppScrollBehavior();

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) => switch (getPlatform(context)) {
    TargetPlatform.android || TargetPlatform.iOS => const GlidesOn(parent: BouncingScrollPhysics()),
    _ => GlidesOn(parent: super.getScrollPhysics(context)),
  };

  @override
  Widget buildOverscrollIndicator(BuildContext context, Widget child, ScrollableDetails details) =>
      getPlatform(context) == TargetPlatform.android ? child : super.buildOverscrollIndicator(context, child, details);
}

/// A settings row with a switch: a list row with the iPhone's switch on the right, a size smaller on a PC (as on a
/// Mac). The whole row toggles it.
class AppSwitchTile extends StatelessWidget {
  const AppSwitchTile({
    super.key,
    required this.value,
    required this.onChanged,
    this.title,
    this.subtitle,
    this.secondary,
    this.isThreeLine = false,
    this.contentPadding,
  });
  final bool value;
  final ValueChanged<bool>? onChanged;
  final Widget? title;
  final Widget? subtitle;
  final Widget? secondary;
  final bool isThreeLine;
  final EdgeInsetsGeometry? contentPadding;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: ListTile(
      leading: secondary,
      title: title,
      subtitle: subtitle,
      isThreeLine: isThreeLine,
      contentPadding: contentPadding,
      enabled: onChanged != null,
      onTap: onChanged == null ? null : () => onChanged!(!value),
      trailing: SmallSwitch(value: value, onChanged: onChanged),
    ),
  );
}

/// The app's switch: the iPhone's, in the accent colour; smaller on a PC.
class SmallSwitch extends StatelessWidget {
  const SmallSwitch({super.key, required this.value, required this.onChanged});
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final phone = defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS;
    return SizedBox(
      width: phone ? 46 : 36,
      height: phone ? 28 : 22,
      child: FittedBox(
        child: CupertinoSwitch(
          value: value,
          onChanged: onChanged,
          activeTrackColor: accent,
          inactiveTrackColor: Colors.white.withValues(alpha: .16),
          thumbColor: Colors.white,
        ),
      ),
    );
  }
}

/// A dropdown button in a rounded filled box, with its menu rounded too (instead of Android's underlined one).
class DropdownBox<T> extends StatelessWidget {
  const DropdownBox({
    super.key,
    required this.value,
    required this.items,
    required this.onChanged,
    this.isExpanded = false,
  });
  final T value;
  final List<DropdownMenuItem<T>> items;
  final ValueChanged<T?>? onChanged;
  final bool isExpanded;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: railColor,
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: lineColor),
    ),
    child: Padding(
      padding: const EdgeInsets.only(left: 12, right: 6),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: value,
          items: items,
          onChanged: onChanged,
          isExpanded: isExpanded,
          isDense: true,
          padding: const EdgeInsets.symmetric(vertical: 8),
          borderRadius: BorderRadius.circular(10),
          dropdownColor: dialogColor.withValues(alpha: 1),
          icon: const Icon(Icons.unfold_more_rounded, color: mutedText, size: 16),
          style: TextStyle(
            fontFamily: appFontFamily,
            fontFamilyFallback: appFontFallback,
            fontSize: 13.5,
            fontWeight: FontWeight.w500,
            color: Colors.white,
          ),
          focusColor: Colors.transparent,
        ),
      ),
    ),
  );
}

/// A round picture: someone's profile picture, or their initials coloured by their name until they set one.
/// Groups ([group] true) always show their initials.
class Avatar extends StatelessWidget {
  const Avatar(
    this.name, {
    super.key,
    this.size = 36,
    this.speaking = false,
    this.group = false,
    this.status,
    this.statusRing,
  });
  final String name;
  final double size;
  final bool speaking;
  final bool group;

  /// Someone's status ('online', 'idle', 'dnd' or 'offline'), shown as a dot on the picture's bottom-right; none if
  /// null.
  final String? status;

  /// What's behind the picture (the side panel's colour if null): the dot has a ring of it, so it looks cut out of the
  /// picture.
  final Color? statusRing;

  static const _colors = [
    Color(0xFF8B5CF6),
    Color(0xFF3B82F6),
    Color(0xFF10B981),
    Color(0xFFF59E0B),
    Color(0xFFEF4444),
    Color(0xFFEC4899),
    Color(0xFF14B8A6),
  ];

  /// The colour someone's picture (and profile card banner) has.
  static Color colorFor(String name) => _colors[name.codeUnits.fold(0, (a, b) => a + b) % _colors.length];

  @override
  Widget build(BuildContext context) {
    // Always a [size] square, centred in whatever space it's given: a parent forcing a different width or height (the
    // chat's 34-wide avatar column) would otherwise stretch the picture into an oval.
    return Align(widthFactor: 1, heightFactor: 1, child: _withStatus(context));
  }

  Widget _withStatus(BuildContext context) {
    final picture = _picture(context);
    if (status == null) return picture;
    final dot = math.max(12.0, size * .36);
    // The dot's centre sits on the picture's edge, down and to the right (the picture is inset by the speaking ring).
    final radius = size / 2 - 4.5;
    final at = size / 2 + radius * math.sqrt1_2 - dot / 2;
    return SizedBox.square(
      dimension: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          picture,
          Positioned(left: at, top: at, child: StatusDot(status!, size: dot, ring: (statusRing ?? panelColor).withValues(alpha: 1))),
        ],
      ),
    );
  }

  Widget _picture(BuildContext context) {
    final color = colorFor(name);
    // A person's initials come from the name people see (their display name, if they chose one).
    final shown = (group ? name : shownName(name)).trim();
    final letters = shown.isEmpty ? '?' : shown.characters.take(2).toString().toUpperCase();
    // What a CircleAvatar makes of these, without its parts for a colour that fades, icons and pictures: there is one of
    // these in nearly every row of the app's lists.
    final initials = DecoratedBox(
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      child: Center(
        child: DefaultTextStyle(
          style: Theme.of(context).textTheme.titleMedium!,
          child: Text(
            letters,
            textScaler: TextScaler.noScaling,
            style: TextStyle(fontSize: size * 0.34, fontWeight: FontWeight.w700, color: Colors.white),
          ),
        ),
      ),
    );
    return SpeakingFade(
      speaking: speaking,
      builder: (context, t, child) => Container(
        width: size,
        height: size,
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: speakingGreen.withValues(alpha: t), width: 2.5),
          // A soft glow that grows and fades with the ring.
          boxShadow: t == 0 ? null : [BoxShadow(color: speakingGreen.withValues(alpha: .35 * t), blurRadius: 8 * t)],
        ),
        child: child,
      ),
      child: group || name.trim().isEmpty
          ? initials
          : ValueListenableBuilder(
              valueListenable: Avatars.instance.of(name),
              builder: (context, picture, _) => picture == null
                  ? initials
                  : PlayGifsOnHover(
                      child: Builder(
                        builder: (context) {
                          // Not a CircleAvatar: it fades from one picture to the next, so a GIF starting to move
                          // would blend in from its still frame. This swaps at once.
                          ResizeImage sized(Uint8List bytes) => smallPicture(context, bytes, size);
                          // [until]: what shows till the picture has its first frame.
                          Widget show(ImageProvider image, [Widget? until]) => ClipOval(
                            child: Image(
                              image: image,
                              fit: BoxFit.cover,
                              gaplessPlayback: true,
                              frameBuilder: until == null ? null : (_, child, frame, _) => frame == null ? until : child,
                              errorBuilder: (_, _, _) => initials,
                            ),
                          );
                          final moves = Avatars.instance.moves(name);
                          if (!moves && !isGif(picture)) return show(sized(picture));
                          // A moving picture (GIF) only moves while [GifsPlay] says so, or always with "Keep profile
                          // pictures moving" on (then, like banners, only while the app is in use: [WhileActive]);
                          // otherwise its first frame shows.
                          return ValueListenableBuilder(
                            valueListenable: Appearance.picturesAlwaysMove,
                            builder: (context, always, _) {
                              // Isolate each animated picture so its next frame doesn't repaint the whole row.
                              Widget playing(Uint8List gif, [Widget? until]) => WhileActive(
                                stillWhileScrolling: mobilePictures,
                                decorative: true,
                                child: RepaintBoundary(child: show(sized(gif), until)),
                              );
                              final plays = always || GifsPlay.of(context);
                              // Only the first frame is here: the GIF itself is fetched where it plays, and the still
                              // one shows until then.
                              if (moves && plays) {
                                final still = show(sized(picture));
                                return ValueListenableBuilder(
                                  valueListenable: Avatars.instance.playing(name),
                                  builder: (_, gif, _) => gif == null ? still : playing(gif, still),
                                );
                              }
                              if (plays) return playing(picture);
                              // Forget the playing GIF, so next time it plays from the start rather than where it
                              // stopped. Another avatar of theirs that is playing carries on.
                              final played = moves ? Avatars.instance.played(name) : picture;
                              if (played != null) forgetPreview(sized(played));
                              if (moves) return show(sized(picture));
                              final still = stillReady(picture);
                              if (still != null) return show(sized(still));
                              return FutureBuilder(
                                future: stillOf(picture),
                                builder: (context, s) =>
                                    s.hasData ? show(sized(s.data!)) : CircleAvatar(backgroundColor: color),
                              );
                            },
                          );
                        },
                      ),
                    ),
            ),
    );
  }
}

/// How much someone's speaking ring shows, from 0 to 1. Phone tiles hold
/// the ring briefly between words rather than redrawing on each refresh.
/// Behind a game that covers the whole window it changes in one frame.
class SpeakingFade extends StatelessWidget {
  const SpeakingFade({super.key, required this.speaking, required this.builder, this.child});
  final bool speaking;
  final Widget Function(BuildContext context, double t, Widget? child) builder;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final target = speaking ? 1.0 : 0.0;
    if (mobilePictures || MediaQuery.disableAnimationsOf(context)) return builder(context, target, child);
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(end: target),
      duration: Desktop.covered.value ? Duration.zero : Motion.time(context, speaking ? 220 : 450),
      curve: speaking ? Curves.easeOutCubic : Curves.easeInOutCubic,
      builder: builder,
      child: child,
    );
  }
}

/// Whether moving profile pictures (GIFs) inside play: on in a profile card, and while the mouse is over a message,
/// someone in a list, your own bar or the picture itself (see [PlayGifsOnHover]). Off everywhere else.
class GifsPlay extends InheritedWidget {
  const GifsPlay({super.key, required this.playing, required super.child});
  final bool playing;

  static bool of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<GifsPlay>()?.playing ?? false;

  @override
  bool updateShouldNotify(GifsPlay old) => old.playing != playing;
}

/// Plays the moving pictures inside while the mouse is over it (or while something around it already plays them).
class PlayGifsOnHover extends StatefulWidget {
  const PlayGifsOnHover({super.key, required this.child});
  final Widget child;

  @override
  State<PlayGifsOnHover> createState() => _PlayGifsOnHoverState();
}

class _PlayGifsOnHoverState extends State<PlayGifsOnHover> {
  bool hovered = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (_) => setState(() => hovered = true),
    onExit: (_) => setState(() => hovered = false),
    child: GifsPlay(playing: hovered || GifsPlay.of(context), child: widget.child),
  );
}

/// Shows what went wrong in a small pop-up at the bottom of the window (see [showMessage]).
void showError(BuildContext context, Object error) => _showToast(context, error.toString(), error: true);

/// Shows [message] in a small rounded pop-up at the bottom middle of the window for a few seconds.
void showMessage(BuildContext context, String message) => _showToast(context, message);

/// Where pop-ups asked for from beside the pages go (the incoming call banner, the small player): those have no overlay
/// of their own above them. The app sets it (main.dart).
OverlayState? Function()? pagesOverlay;

OverlayEntry? _toast;

void _dismissToast() {
  final entry = _toast;
  _toast = null;
  entry?.remove();
}

void _showToast(BuildContext context, String message, {bool error = false}) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true) ?? pagesOverlay?.call();
  if (overlay == null) return;
  _dismissToast(); // one at a time: the newest replaces the last
  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (context) => _Toast(
      message: message,
      error: error,
      onDone: () {
        if (_toast == entry) _dismissToast();
      },
    ),
  );
  _toast = entry;
  overlay.insert(entry);
}

class _Toast extends StatefulWidget {
  const _Toast({required this.message, required this.error, required this.onDone});
  final String message;
  final bool error;
  final VoidCallback onDone;

  @override
  State<_Toast> createState() => _ToastState();
}

class _ToastState extends State<_Toast> with SingleTickerProviderStateMixin {
  late final controller = AnimationController(vsync: this, duration: const Duration(milliseconds: 220))..forward();
  late final _eased = CurvedAnimation(parent: controller, curve: Motion.enter, reverseCurve: Motion.exit);
  Timer? timer;

  @override
  void initState() {
    super.initState();
    // Longer messages stay up longer.
    final seconds = (2.5 + widget.message.length / 30).clamp(2.5, 7.0);
    timer = Timer(Duration(milliseconds: (seconds * 1000).round()), _hide);
  }

  Future<void> _hide() async {
    timer?.cancel();
    if (!mounted) return;
    if (!MediaQuery.disableAnimationsOf(context)) await controller.reverse();
    widget.onDone();
  }

  @override
  void dispose() {
    timer?.cancel();
    _eased.dispose();
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final curve = MediaQuery.disableAnimationsOf(context) ? kAlwaysCompleteAnimation : _eased;
    final bottom = MediaQuery.viewInsetsOf(context).bottom + MediaQuery.paddingOf(context).bottom + 84;
    return Positioned(
      left: 16,
      right: 16,
      bottom: bottom,
      child: Center(
        child: FadeTransition(
          opacity: curve,
          child: SlideTransition(
            position: Tween(begin: const Offset(0, .4), end: Offset.zero).animate(curve),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Material(
                color: dialogColor,
                elevation: 8,
                shadowColor: Colors.black,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: BorderSide(color: widget.error ? danger.withValues(alpha: .5) : lineColor),
                ),
                child: InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: _hide, // tap to close it early
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 11, 18, 11),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          widget.error ? Icons.error_outline_rounded : Icons.check_circle_rounded,
                          size: 20,
                          color: widget.error ? danger : accent,
                        ),
                        const SizedBox(width: 10),
                        Flexible(
                          child: Text(
                            widget.message,
                            style: const TextStyle(color: Colors.white, fontSize: 14, height: 1.3),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The colour and words for a status.
(Color, String) statusLook(String status) => switch (status) {
  'idle' => (const Color(0xFFF0B232), 'Idle'),
  'dnd' => (danger, 'Do not disturb'),
  'offline' => (const Color(0xFF80848E), 'Offline'),
  _ => (const Color(0xFF23A55A), 'Online'),
};

/// A status as a dot: green for online, a yellow moon for idle, red with a bar for do not disturb, a grey ring for
/// offline.
class StatusDot extends StatelessWidget {
  const StatusDot(this.status, {super.key, this.size = 12, this.ring});
  final String status;
  final double size;

  /// A ring of the background around the dot (as on a picture); none if null.
  final Color? ring;

  @override
  Widget build(BuildContext context) {
    final (color, _) = statusLook(status);
    final border = ring == null ? 0.0 : math.max(2.0, size * .2);
    final inner = size - border * 2;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: ring, shape: BoxShape.circle),
      alignment: Alignment.center,
      child: AnimatedContainer(
        duration: Motion.time(context, 160),
        curve: Motion.enter,
        width: inner,
        height: inner,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: status == 'offline' ? Colors.transparent : color,
          border: status == 'offline' ? Border.all(color: color, width: math.max(2.0, inner * .28)) : null,
        ),
        alignment: Alignment.center,
        child: status == 'dnd'
            ? Container(
                width: inner * .6,
                height: math.max(1.5, inner * .2),
                decoration: BoxDecoration(color: ring ?? Colors.black, borderRadius: BorderRadius.circular(2)),
              )
            : status == 'idle'
            // The moon: a bite of the background out of the dot's top left.
            ? Align(
                alignment: Alignment.topLeft,
                child: Container(
                  width: inner * .6,
                  height: inner * .6,
                  decoration: BoxDecoration(color: ring ?? Colors.black, shape: BoxShape.circle),
                ),
              )
            : null,
      ),
    );
  }
}

/// Pages fade in while sliding a little from the right, and fade out the same way (instead of Android's zoom).
class _SoftTransitions extends PageTransitionsBuilder {
  const _SoftTransitions();

  @override
  Duration get transitionDuration => const Duration(milliseconds: 220);

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return EasedMotion(
      animation: MediaQuery.disableAnimationsOf(context) ? kAlwaysCompleteAnimation : animation,
      curve: Motion.enter,
      reverseCurve: Motion.exit,
      builder: (context, eased, child) => FadeTransition(
        opacity: eased,
        child: SlideTransition(
          position: eased.drive(Tween(begin: const Offset(.015, 0), end: Offset.zero)),
          child: child,
        ),
      ),
      child: child,
    );
  }
}

/// Pages appear and go at once, with nothing drawn behind them, so the frosted glow stays in view.
class _NoTransitions extends PageTransitionsBuilder {
  const _NoTransitions();

  @override
  Duration get transitionDuration => Duration.zero;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => child;
}


/// The gap a bar at the bottom edge of the screen (the message box, your bar) keeps under its contents. On an iPhone
/// or iPad the inset there is the home indicator's: only a little of it, so the bar sits low, just clear of the
/// indicator, with no empty band below. On Android it's the navigation buttons or a tablet's taskbar, which are drawn
/// over the app: all of it, or the bar is hidden behind them. Keep the two apart.
double bottomBarInset(BuildContext context) {
  final inset = MediaQuery.paddingOf(context).bottom;
  return defaultTargetPlatform == TargetPlatform.iOS ? inset * .4 : inset;
}

/// For a bar at the bottom of the screen (the message box): like SafeArea, with [bottomBarInset] under it (as your
/// bar).
class BottomBarSafeArea extends StatelessWidget {
  const BottomBarSafeArea({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    bottom: false,
    child: Padding(padding: EdgeInsets.only(bottom: bottomBarInset(context)), child: child),
  );
}

/// A thin outline that runs through [colors] from the top left to the bottom right, for a box with rounded corners
/// (a highlighted message's bubble, see [Appearance.highlightColors]).
class GradientBoxBorder extends BoxBorder {
  const GradientBoxBorder(this.colors, {this.width = 1});
  final List<Color> colors;
  final double width;

  @override
  BorderSide get top => BorderSide(width: width);

  @override
  BorderSide get bottom => BorderSide(width: width);

  @override
  bool get isUniform => true;

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.all(width);

  @override
  ShapeBorder scale(double t) => GradientBoxBorder(colors, width: width * t);

  @override
  void paint(
    Canvas canvas,
    Rect rect, {
    TextDirection? textDirection,
    BoxShape shape = BoxShape.rectangle,
    BorderRadius? borderRadius,
  }) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: colors.length == 1 ? [colors[0], colors[0]] : colors,
      ).createShader(rect);
    final inner = rect.deflate(width / 2);
    if (shape == BoxShape.circle) {
      canvas.drawCircle(inner.center, inner.shortestSide / 2, paint);
    } else if (borderRadius != null) {
      canvas.drawRRect(borderRadius.toRRect(rect).deflate(width / 2), paint);
    } else {
      canvas.drawRect(inner, paint);
    }
  }
}
