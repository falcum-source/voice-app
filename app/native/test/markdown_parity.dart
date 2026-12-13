// Run twice with the same seed, once with the Dart fallback and once with
// the production Rust library. Compare the entire parse, including offsets
// around emoji, style combinations, empty lines and malformed delimiters.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:destinova/markdown.dart';

void main() {
  final random = Random(72);
  const fragments = [
    '_',
    '*',
    '*',
    '\\',
    '`',
    '`',
    '||',
    '~',
    '~',
    '__',
    '**',
    'a',
    'b',
    ' ',
    ' ',
    '.',
    ':',
    'é',
    '😀',
    'http://abc',
    '[',
    ']',
    '\n',
    '\r',
    '>>> T',
    '```',
    '> ',
    '  - ',
    '1. ',
    '## ',
    '# ',
    '\t',
    '\n',
    '\n',
  ];
  for (var i = 0; i < 20000; i++) {
    final text = List.generate(random.nextInt(20), (_) => fragments[random.nextInt(fragments.length)]).join();
    final inline = parseInline(text)
        .map((s) => [s.text, s.bold, s.italic, s.underline, s.strike, s.code, s.spoiler])
        .toList();
    final blocks = parseBlocks(text).map((b) {
      if (b is MdCode) return ['code', b.code];
      final lines = switch (b) {
        MdQuote(:final lines) || MdWords(:final lines) || MdFold(:final lines) => lines,
        MdCode() => throw StateError('Code already handled'),
      };
      return [
        b is MdQuote
            ? 'quote'
            : b is MdFold
            ? 'fold ${b.title}'
            : 'words',
        for (final l in lines) [l.text, l.heading, l.bullet, l.indent],
      ];
    }).toList();
    stdout.writeln(jsonEncode([text, inline, blocks]));
  }
}
