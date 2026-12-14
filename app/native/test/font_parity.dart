import 'dart:io';
import 'dart:math';

import 'package:destinova/core/font_match.dart';

void main() {
  final random = Random(31);
  const alphabet = 'abcdef';
  String word(int n) => List.generate(n, (_) => alphabet[random.nextInt(alphabet.length)]).join();
  for (var i = 0; i < 150; i++) {
    final query = word(1 + i % 16);
    final fonts = <String>[
      query,
      'A-$query',
      'a\u00a0$query',
      'É_$query',
      '$query UI',
      '🎶 $query',
      '文$query',
      for (var j = 0; j < 80; j++) word(1 + random.nextInt(20)),
    ];
    for (var j = 0; j < query.length; j++) {
      fonts.add(query.replaceRange(j, j + 1, ''));
      fonts.add(query.replaceRange(j, j + 1, 'X'));
      fonts.add(query.replaceRange(j, j, 'Aa'));
      if (j > 0) fonts.add(query.replaceRange(j - 1, j + 1, query[j] + query[j - 1]));
    }
    stdout.writeln(likelyFonts(query, fonts, limit: 500));
  }
}
