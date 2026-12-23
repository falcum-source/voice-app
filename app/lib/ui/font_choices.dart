// Fonts: the ones people can pick for their name (everyone sees their name in it, wherever it shows), and the font the
// whole app is in, which each person picks for themselves on each device (Settings → Appearance → Font).
//
// The name fonts are carried by the apps (assets/fonts/names, unmodified from Google Fonts; licences in LICENSES.txt
// there) and only loaded once a name needs one, so the website doesn't download them all up front. The server knows
// their ids (NAME_FONTS in server/app.mjs): keep both lists the same.
import 'dart:async';

import 'package:flutter/foundation.dart' show Uint8List, kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:flutter/services.dart' show ByteData, FontLoader, rootBundle;
import 'package:material_ui/material_ui.dart';

import '../api.dart' show nameFontOf;
import '../calm.dart';

export '../core/font_match.dart' show likelyFonts, fontStartingWith;

/// A font someone can pick for their name. [weight]: where the file has several weights in one (a variable font), the
/// one names use.
class NameFont {
  const NameFont(this.id, this.label, this.file, {this.weight});
  final String id;
  final String label;
  final String file;
  final double? weight;

  /// The family it's loaded as (not its own name, so it can't clash with a font installed on the computer).
  String get family => 'destinova-name-$id';
}

const nameFonts = [
  NameFont('bangers', 'Bangers', 'Bangers-Regular.ttf'),
  NameFont('bebas', 'Bebas Neue', 'BebasNeue-Regular.ttf'),
  NameFont('caveat', 'Caveat', 'Caveat-Variable.ttf', weight: 700),
  NameFont('cinzel', 'Cinzel', 'Cinzel-Variable.ttf', weight: 700),
  NameFont('comfortaa', 'Comfortaa', 'Comfortaa-Variable.ttf', weight: 700),
  NameFont('creepster', 'Creepster', 'Creepster-Regular.ttf'),
  NameFont('fredoka', 'Fredoka', 'Fredoka-Variable.ttf', weight: 600),
  NameFont('lobster', 'Lobster', 'Lobster-Regular.ttf'),
  NameFont('monoton', 'Monoton', 'Monoton-Regular.ttf'),
  NameFont('orbitron', 'Orbitron', 'Orbitron-Variable.ttf', weight: 700),
  NameFont('pacifico', 'Pacifico', 'Pacifico-Regular.ttf'),
  NameFont('marker', 'Permanent Marker', 'PermanentMarker-Regular.ttf'),
  NameFont('pixel', 'Press Start 2P', 'PressStart2P-Regular.ttf'),
  NameFont('righteous', 'Righteous', 'Righteous-Regular.ttf'),
  NameFont('spacemono', 'Space Mono', 'SpaceMono-Regular.ttf'),
];

/// The name font with [id], or null for none or one this app doesn't have (from a newer app).
NameFont? nameFontById(String? id) {
  for (final font in nameFonts) {
    if (font.id == id) return font;
  }
  return null;
}

final _loads = <String, Future<void>>{};
final _wanted = <NameFont>{};

/// Loads [font]'s file, once. Text already in its family is laid out again when it's in.
Future<void> loadNameFont(NameFont font) => _loads[font.id] ?? _load([font]);

/// Loads the fonts [ids] stand for, the ones that aren't yet, once nothing moves. Every text in the app is laid out again
/// when a font comes in, so they're read first and then handed over in one go.
Future<void> loadNameFonts(Iterable<String> ids) => _load([for (final id in ids) ?nameFontById(id)], calmly: true);

Future<void> _load(Iterable<NameFont> fonts, {bool calmly = false}) async {
  final all = [for (final font in fonts) if (!_loads.containsKey(font.id)) font];
  // (The website has to download them: there each comes in as soon as it's here.)
  for (final some in kIsWeb ? [for (final font in all) [font]] : [all]) {
    final loaded = _loadTogether(some, calmly);
    for (final font in some) {
      _loads[font.id] = loaded;
    }
  }
  await Future.wait([for (final font in all) _loads[font.id]!]);
}

Future<void> _loadTogether(List<NameFont> fonts, bool calmly) async {
  final files = await Future.wait([for (final font in fonts) _file(font)]);
  if (calmly) await Calm.still();
  await Future.wait([for (final (i, file) in files.indexed) if (file != null) _handOver(fonts[i], file)]);
}

// (One that can't be read or used: names stay in the app's font.)
Future<ByteData?> _file(NameFont font) async {
  try {
    return await rootBundle.load('assets/fonts/names/${font.file}');
  } catch (_) {
    return null;
  }
}

Future<void> _handOver(NameFont font, ByteData file) async {
  try {
    await (FontLoader(font.family)..addFont(Future.value(file))).load();
  } catch (_) {}
}

/// A name in [font] is being built: loads it if nothing did yet, together with the others built in the same frame.
void _want(NameFont font) {
  if (_loads.containsKey(font.id) || !_wanted.add(font) || _wanted.length > 1) return;
  scheduleMicrotask(() {
    final fonts = _wanted.toList();
    _wanted.clear();
    unawaited(_load(fonts, calmly: true));
  });
}

/// [base] in the name font [id], or [base] as it is for none (or one this app doesn't have). Letters the font lacks
/// (emoji, other alphabets) come from the app's font.
TextStyle? nameFontStyle(String? id, TextStyle? base) {
  final font = nameFontById(id);
  if (font == null) return base;
  _want(font);
  return (base ?? const TextStyle()).copyWith(
    fontFamily: font.family,
    fontFamilyFallback: appFontFallback,
    // The font's own weight: a bold made up from a one-weight font looks smudged.
    fontWeight: FontWeight.w400,
    fontVariations: font.weight == null ? null : [FontVariation.weight(font.weight!)],
  );
}

/// [base] in the font [username] picked for their name (see [nameFontStyle]).
TextStyle? nameStyleOf(String username, TextStyle? base) => nameFontStyle(nameFontOf(username), base);

// ---------- The app's font ----------

/// The choices for the app's font: id, name, and what it is. Only the ones this device can use.
List<(String, String, String)> get appFontChoices => [
  ('inter', 'Inter', 'Destinova’s own font.'),
  if (!kIsWeb) ('system', 'System font', 'The one your ${_deviceName()} uses everywhere else.'),
  if (canUseInstalledFonts) ('installed', 'A font on this computer', 'Any font installed on this computer, by its name.'),
  ('file', 'Your own font file', 'A .ttf or .otf file. Only you see it, on this device.'),
];

String _deviceName() => switch (defaultTargetPlatform) {
  TargetPlatform.android || TargetPlatform.iOS => 'phone',
  _ => 'computer',
};

/// Whether fonts installed on the device can be used by name: in the desktop apps (the website and phones can't).
bool get canUseInstalledFonts =>
    !kIsWeb &&
    const [TargetPlatform.windows, TargetPlatform.macOS, TargetPlatform.linux].contains(defaultTargetPlatform);

/// The family the app's text is in now (null: the system's own), set by [Appearance] from the choice above.
String? appFontFamily = 'Inter';

/// Where letters the app's font lacks come from.
List<String> get appFontFallback => appFontFamily == 'Inter' ? const [] : const ['Inter'];

var _ownFonts = 0;

/// Loads the bytes of a font file as a family of its own (a new one each time, as a family can't be emptied), and
/// gives its name; null if it isn't a font file this app can use.
Future<String?> loadOwnFontFamily(Uint8List bytes) async {
  if (!looksLikeFont(bytes)) return null;
  final family = 'destinova-own-${++_ownFonts}';
  try {
    await (FontLoader(family)..addFont(Future.value(bytes.buffer.asByteData(bytes.offsetInBytes, bytes.length)))).load();
    return family;
  } catch (_) {
    return null;
  }
}

/// Whether [bytes] start like a TrueType or OpenType font (what the app can draw with).
bool looksLikeFont(Uint8List bytes) {
  if (bytes.length < 12) return false;
  final tag = String.fromCharCodes(bytes.sublist(0, 4));
  return (bytes[0] == 0 && bytes[1] == 1 && bytes[2] == 0 && bytes[3] == 0) || tag == 'OTTO' || tag == 'true';
}
