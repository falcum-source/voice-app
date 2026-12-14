import 'dart:typed_data';

import 'core.dart';

/// Rank an entire list in one call. Five means no match. Fall back for
/// unusually long input and when a name contains the batch delimiter.
Uint32List? fontRanks(String query, List<String> names) {
  if (!coreAvailable || query.length > 128 || query.contains('\u0000')) return null;
  var length = query.length;
  for (final name in names) {
    length += 1 + name.length;
    if (length > 1 << 20 || name.contains('\u0000')) return null;
  }
  final batch = Uint16List(length)..setAll(0, query.codeUnits);
  var offset = query.length;
  for (final name in names) {
    batch.setAll(++offset, name.codeUnits);
    offset += name.length;
  }
  final ranks = CoreOp.fontRanks.bytes(Uint8List.sublistView(batch));
  return ranks?.length == names.length ? ranks : null;
}

/// A font's name as it's compared: lower case, without spaces, hyphens or underscores ("Segoe UI" and "segoeui" are
/// the same).
String _plainFontName(String name) => name.toLowerCase().replaceAll(RegExp(r'[\s\-_]+'), '');

/// The fonts in [fonts] that someone typing [typed] most likely means, the likeliest first (at most [limit]): the one
/// called just that, then names starting with it, names with a word starting with it, names with it anywhere, and
/// last names it's a letter or two off ("Segeo UI"). Among equals, the shortest name first ("Arial" before "Arial
/// Black"). Empty for nothing typed or nothing like it.
List<String> likelyFonts(String typed, Iterable<String> fonts, {int limit = 8}) {
  final wanted = typed.trim().toLowerCase();
  final plain = _plainFontName(wanted);
  if (plain.isEmpty) return const [];
  // How many wrong letters still count: none in a few letters, where nearly anything would be close.
  final slips = plain.length < 4 ? 0 : (plain.length < 8 ? 1 : 2);
  final found = <(int, String)>[];
  final list = fonts is List<String> ? fonts : fonts.toList();
  final names = [for (final font in list) font.toLowerCase()];
  final ranks = fontRanks(wanted, names);
  for (var i = 0; i < list.length; i++) {
    final font = list[i];
    if (ranks != null) {
      if (ranks[i] < 5) found.add((ranks[i], font));
      continue;
    }
    final name = names[i];
    final plainName = _plainFontName(name);
    final int rank;
    if (name == wanted || plainName == plain) {
      rank = 0;
    } else if (name.startsWith(wanted) || plainName.startsWith(plain)) {
      rank = 1;
    } else if (name.split(RegExp(r'[\s\-_]+')).any((word) => word.startsWith(wanted)) || name.contains(' $wanted')) {
      rank = 2;
    } else if (name.contains(wanted) || plainName.contains(plain)) {
      rank = 3;
    } else if (slips > 0 && _slipsToStart(plain, plainName, slips) <= slips) {
      rank = 4;
    } else {
      continue;
    }
    found.add((rank, font));
  }
  found.sort((a, b) {
    if (a.$1 != b.$1) return a.$1.compareTo(b.$1);
    if (a.$2.length != b.$2.length) return a.$2.length.compareTo(b.$2.length);
    return a.$2.toLowerCase().compareTo(b.$2.toLowerCase());
  });
  return [for (final (_, font) in found.take(limit)) font];
}

/// The font [typed] is the start of, to fill the rest in while typing: the likeliest of [fonts] that begins with
/// exactly those letters (in any case). Null if there's none.
String? fontStartingWith(String typed, Iterable<String> fonts) {
  if (typed.trim().isEmpty) return null;
  final start = typed.toLowerCase();
  for (final font in likelyFonts(typed, fonts, limit: 1 << 20)) {
    if (font.toLowerCase().startsWith(start)) return font;
  }
  return null;
}

/// How many slips (a letter wrong, missing, too many, or two swapped) turn [typed] into the start of [name]; some
/// number above [most] once it's more than that.
int _slipsToStart(String typed, String name, int most) {
  // The edit distance from [typed] to each start of [name], row by row; the answer is the smallest in the last row.
  final width = name.length < typed.length + most ? name.length : typed.length + most;
  List<int>? twoBefore;
  var before = [for (var j = 0; j <= width; j++) j];
  for (var i = 1; i <= typed.length; i++) {
    final row = List.filled(width + 1, i);
    var least = i;
    for (var j = 1; j <= width; j++) {
      final same = typed.codeUnitAt(i - 1) == name.codeUnitAt(j - 1);
      var best = before[j - 1] + (same ? 0 : 1);
      if (before[j] + 1 < best) best = before[j] + 1;
      if (row[j - 1] + 1 < best) best = row[j - 1] + 1;
      if (twoBefore != null &&
          j > 1 &&
          typed.codeUnitAt(i - 1) == name.codeUnitAt(j - 2) &&
          typed.codeUnitAt(i - 2) == name.codeUnitAt(j - 1) &&
          twoBefore[j - 2] + 1 < best) {
        best = twoBefore[j - 2] + 1;
      }
      row[j] = best;
      if (best < least) least = best;
    }
    if (least > most) return most + 1;
    twoBefore = before;
    before = row;
  }
  return before.reduce((a, b) => a < b ? a : b);
}
