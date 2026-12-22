// Markdown in chat messages, the way chat apps do it:
//   **bold**  *italic* or _italic_  __underline__  ~~strikethrough~~  ||spoiler||  `code`
//   ```code block```  > quote  # heading (also ## and ###)  - list (also * and 1.)
//   >>> Title  a drop-down: a button with the title that shows the lines under it (up to a blank line) when pressed
// A backslash keeps a mark as it is (\*not italic\*). Web addresses are never formatted inside.
// The words sent stay as typed: only how they show changes (older apps show the marks).

import 'dart:typed_data';

import 'core/core.dart';

/// A part of a message: words (with headings and lists), a code block or a quote.
sealed class MdBlock {
  const MdBlock();
}

class MdWords extends MdBlock {
  const MdWords(this.lines);
  final List<MdLine> lines;
}

class MdCode extends MdBlock {
  const MdCode(this.code);
  final String code;
}

class MdQuote extends MdBlock {
  const MdQuote(this.lines);
  final List<MdLine> lines;
}

/// A drop-down (">>> Title"): a button named [title] that shows [lines] when pressed.
class MdFold extends MdBlock {
  const MdFold(this.title, this.lines);
  final String title;
  final List<MdLine> lines;
}

/// One line of words: a heading (level 1–3), a list point ([bullet]: "•" or "1."), or plain (level 0).
class MdLine {
  const MdLine(this.text, {this.heading = 0, this.bullet, this.indent = 0});
  final String text;
  final int heading;
  final String? bullet;
  final int indent;
}

/// A run of words in one style.
class MdSpan {
  const MdSpan(
    this.text, {
    this.bold = false,
    this.italic = false,
    this.underline = false,
    this.strike = false,
    this.code = false,
    this.spoiler,
  });
  final String text;
  final bool bold, italic, underline, strike, code;

  /// Which spoiler it is part of (null: not hidden), so all of one spoiler shows at once when tapped.
  final int? spoiler;

  MdSpan copyWith({String? text, bool? bold, bool? italic, bool? underline, bool? strike, bool? code, int? spoiler}) =>
      MdSpan(
        text ?? this.text,
        bold: bold ?? this.bold,
        italic: italic ?? this.italic,
        underline: underline ?? this.underline,
        strike: strike ?? this.strike,
        code: code ?? this.code,
        spoiler: spoiler ?? this.spoiler,
      );
}

/// Whether [text] has anything markdown would change (so plain messages skip the work).
bool hasMarkdown(String text) => _markdownChars.hasMatch(text);
final _markdownChars = RegExp(r'[*_~`|\\>#]|^\s*([-*]|\d+\.) ', multiLine: true);

final _fence = RegExp(r'^\s*```');
final _fold = RegExp(r'^>>>\s*(\S.*)$');
final _heading = RegExp(r'^(#{1,3}) +(.+)$');
final _bullet = RegExp(r'^( *)[-*] +(.*)$');
final _numbered = RegExp(r'^( *)(\d{1,3})\. +(.*)$');

MdLine _line(String raw) {
  final heading = _heading.firstMatch(raw);
  if (heading != null) return MdLine(heading[2]!, heading: heading[1]!.length);
  final bullet = _bullet.firstMatch(raw);
  if (bullet != null) return MdLine(bullet[2]!, bullet: '•', indent: bullet[1]!.length >= 2 ? 1 : 0);
  final numbered = _numbered.firstMatch(raw);
  if (numbered != null) {
    return MdLine(numbered[3]!, bullet: '${numbered[2]}.', indent: numbered[1]!.length >= 2 ? 1 : 0);
  }
  return MdLine(raw);
}

/// Splits a message into words, code blocks and quotes. Kept for the most recent messages: a chat is rebuilt often
/// (each refresh, each message), and parsing every message shown each time made phones stutter. Read only.
List<MdBlock> parseBlocks(String text) {
  final known = _parsed.remove(text);
  if (known != null) return _parsed[text] = known; // now the most recent
  final blocks = _parseBlocks(text);
  _parsed[text] = blocks;
  if (_parsed.length > 400) _parsed.remove(_parsed.keys.first);
  return blocks;
}

// A block can start with indentation, a fence, a heading, a quote or a
// list marker. Leave Unicode whitespace and unusual prefixes to the parser.
bool _plainLine(String text) {
  if (text.isEmpty) return true;
  final c = text.codeUnitAt(0);
  if (c <= 32 || c >= 127 || c == 35 || c == 45 || c == 62 || c == 96 || (c >= 48 && c <= 57)) return false;
  if (c == 42 && text.startsWith('* ')) return false;
  return !text.contains('\n') && !text.contains('\r');
}

final _parsed = <String, List<MdBlock>>{};

List<MdBlock>? _nativeBlocks(String text) {
  if (!coreAvailable) return null;
  final tokens = CoreOp.blocks.bytes(Uint8List.view(Uint16List.fromList(text.codeUnits).buffer));
  if (tokens == null) return null;
  final out = <MdBlock>[];
  var lines = <MdLine>[];
  var last = -1;
  for (var i = 0; i < tokens.length; i += 7) {
    final kind = tokens[i];
    final value = text.substring(tokens[i + 1], tokens[i + 2]);
    if (kind == 2) {
      out.add(MdCode(value));
    } else if (kind == 3) {
      lines = [];
      out.add(MdFold(value, lines));
    } else {
      if (kind != last && kind != 4) {
        lines = [];
        out.add(kind == 1 ? MdQuote(lines) : MdWords(lines));
      }
      final marker = text.substring(tokens[i + 4], tokens[i + 5]);
      lines.add(
        MdLine(
          value,
          heading: tokens[i + 3],
          bullet: marker.isEmpty
              ? null
              : marker.length == 1
              ? '•'
              : marker,
          indent: tokens[i + 6],
        ),
      );
    }
    last = kind;
  }
  return out;
}

List<MdBlock> _parseBlocks(String text) {
  // Single-line chat messages usually have no block syntax. Inline
  // formatting is still parsed independently by parseInline.
  if (_plainLine(text)) return [MdWords([MdLine(text)])];
  // Text pasted on Windows has \r\n line ends: a \r left on a line would stop >>> drop-downs, lists and headings from
  // matching (. and $ stop at it).
  final normalized = !text.contains('\r') ? text : text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  final native = _nativeBlocks(normalized);
  if (native != null) return native;
  final blocks = <MdBlock>[];
  final lines = normalized.split('\n');
  var words = <MdLine>[];
  var quote = <MdLine>[];
  void flush() {
    if (words.isNotEmpty) blocks.add(MdWords(words));
    if (quote.isNotEmpty) blocks.add(MdQuote(quote));
    words = [];
    quote = [];
  }

  for (var i = 0; i < lines.length; i++) {
    final raw = lines[i];
    if (_fence.hasMatch(raw)) {
      // ```code``` on one line, or a block up to the closing ``` (a missing one runs to the end).
      final rest = raw.trimLeft().substring(3);
      final closesHere = rest.indexOf('```');
      if (closesHere >= 0) {
        flush();
        blocks.add(MdCode(rest.substring(0, closesHere)));
        final after = rest.substring(closesHere + 3).trim();
        if (after.isNotEmpty) words.add(_line(after));
        continue;
      }
      final code = <String>[];
      // The first line's word (```dart) names the language: not shown.
      if (rest.trim().isNotEmpty && rest.trim().contains(' ')) code.add(rest);
      var j = i + 1;
      while (j < lines.length && !lines[j].trimRight().endsWith('```')) {
        code.add(lines[j]);
        j++;
      }
      if (j < lines.length) {
        final last = lines[j].trimRight();
        final before = last.substring(0, last.length - 3);
        if (before.trim().isNotEmpty) code.add(before);
      }
      flush();
      blocks.add(MdCode(code.join('\n')));
      i = j;
      continue;
    }
    final fold = _fold.firstMatch(raw);
    if (fold != null) {
      // A drop-down holds the lines under it, up to a blank line, a code block or the next drop-down.
      flush();
      final inside = <MdLine>[];
      var j = i + 1;
      while (j < lines.length &&
          lines[j].trim().isNotEmpty &&
          !_fold.hasMatch(lines[j]) &&
          !_fence.hasMatch(lines[j])) {
        inside.add(_line(lines[j]));
        j++;
      }
      blocks.add(MdFold(fold[1]!.trim(), inside));
      if (j < lines.length && lines[j].trim().isEmpty) j++; // the blank line that ends it
      i = j - 1;
      continue;
    }
    if (raw.startsWith('> ') || raw == '>') {
      if (words.isNotEmpty) {
        blocks.add(MdWords(words));
        words = [];
      }
      quote.add(_line(raw.length > 2 ? raw.substring(2) : ''));
      continue;
    }
    if (quote.isNotEmpty) {
      blocks.add(MdQuote(quote));
      quote = [];
    }
    words.add(_line(raw));
  }
  flush();
  return blocks;
}

// Marks, in the order they win when two start at the same place. Web addresses and `code` are taken as they are.
final _url = RegExp(r'https?://[^\s<>"]+[^\s<>".,;:!?)\]]', caseSensitive: false);
final _marks = <(RegExp, String)>[
  (RegExp(r'`([^`\n]+)`'), 'code'),
  (_url, 'url'),
  (RegExp(r'\\([*_~`|\\>#-])'), 'escape'),
  (RegExp(r'\|\|(.+?)\|\|', dotAll: true), 'spoiler'),
  (RegExp(r'\*\*\*(?!\s)(.+?)(?<!\s)\*\*\*', dotAll: true), 'bolditalic'),
  (RegExp(r'\*\*(?!\s)(.+?)(?<!\s)\*\*', dotAll: true), 'bold'),
  (RegExp(r'__(?!\s)(.+?)(?<!\s)__', dotAll: true), 'underline'),
  (RegExp(r'~~(?!\s)(.+?)(?<!\s)~~', dotAll: true), 'strike'),
  (RegExp(r'\*(?![\s*])(.+?)(?<![\s*])\*', dotAll: true), 'italic'),
  // _italic_ only between words, so snake_case_names stay as they are.
  (RegExp(r'(?<![A-Za-z0-9_])_(?![\s_])(.+?)(?<![\s_])_(?![A-Za-z0-9_])', dotAll: true), 'italic'),
];

/// The styled runs of one line or paragraph. Kept for recent lines, like [parseBlocks]. Read only.
List<MdSpan> parseInline(String text) {
  final known = _inline.remove(text);
  if (known != null) return _inline[text] = known;
  final spans = _parseInline(text);
  _inline[text] = spans;
  if (_inline.length > 600) _inline.remove(_inline.keys.first);
  return spans;
}

// URLs also form separate spans even when they contain no styling.
bool _hasInlineSyntax(String text) {
  for (var i = 0; i < text.length; i++) {
    switch (text.codeUnitAt(i)) {
      case 42: // *
      case 58: // :
      case 92: // backslash
      case 95: // _
      case 96: // backtick
      case 124: // |
      case 126: // ~
        return true;
    }
  }
  return false;
}

final _inline = <String, List<MdSpan>>{};

List<MdSpan> _parseInline(String text) {
  if (text.isEmpty) return [];
  if (!_hasInlineSyntax(text)) return [MdSpan(text)];
  final runs = coreAvailable ? CoreOp.inline.bytes(Uint8List.view(Uint16List.fromList(text.codeUnits).buffer)) : null;
  if (runs != null) {
    return [
      for (var i = 0; i < runs.length; i += 4)
        MdSpan(
          text.substring(runs[i], runs[i + 1]),
          bold: runs[i + 2] & 1 != 0,
          italic: runs[i + 2] & 2 != 0,
          underline: runs[i + 2] & 4 != 0,
          strike: runs[i + 2] & 8 != 0,
          code: runs[i + 2] & 16 != 0,
          spoiler: runs[i + 3] == 0 ? null : runs[i + 3] - 1,
        ),
    ];
  }
  var spoilers = 0;
  List<MdSpan> walk(String s, MdSpan style) {
    final out = <MdSpan>[];
    var at = 0;
    while (at < s.length) {
      RegExpMatch? best;
      String? kind;
      for (final (pattern, name) in _marks) {
        final m = pattern.firstMatch(s.substring(at));
        if (m != null && (best == null || m.start < best.start)) {
          best = m;
          kind = name;
        }
      }
      if (best == null) {
        out.add(style.copyWith(text: s.substring(at)));
        break;
      }
      if (best.start > 0) out.add(style.copyWith(text: s.substring(at, at + best.start)));
      final inner = best.groupCount >= 1 ? best[1] ?? '' : '';
      switch (kind) {
        case 'code':
          out.add(style.copyWith(text: inner, code: true));
        case 'url':
          out.add(style.copyWith(text: best[0]));
        case 'escape':
          out.add(style.copyWith(text: inner));
        case 'spoiler':
          out.addAll(walk(inner, style.copyWith(spoiler: spoilers++)));
        case 'bolditalic':
          out.addAll(walk(inner, style.copyWith(bold: true, italic: true)));
        case 'bold':
          out.addAll(walk(inner, style.copyWith(bold: true)));
        case 'underline':
          out.addAll(walk(inner, style.copyWith(underline: true)));
        case 'strike':
          out.addAll(walk(inner, style.copyWith(strike: true)));
        case 'italic':
          out.addAll(walk(inner, style.copyWith(italic: true)));
      }
      at += best.end;
    }
    return out;
  }

  return walk(text, const MdSpan(''));
}

/// The words without their marks, for previews and notifications ("**hi**" → "hi"); custom emojis (<:name:id>) as
/// :name:. With [keepEmojis], emoji codes (<:name:id> and :name:) stay as they are, for showing them as pictures.
String plainMarkdown(String words, {bool keepEmojis = false}) {
  if (keepEmojis) {
    // Set the codes aside while the marks come off, so underscores in their names aren't taken for italics.
    final codes = <String>[];
    final hidden = words.replaceAllMapped(
      RegExp(r'<:[A-Za-z0-9_]{2,32}:[A-Za-z0-9-]{8,64}>|:[A-Za-z0-9_]{2,32}:'),
      (m) => '\uE000${(codes..add(m[0]!)).length - 1}\uE001',
    );
    if (codes.isEmpty) return plainMarkdown(words);
    return plainMarkdown(hidden).replaceAllMapped(RegExp('\uE000(\\d+)\uE001'), (m) {
      final n = int.tryParse(m[1]!);
      // The message's own words can have these characters too: one that isn't a code set aside stays as it is.
      return n != null && n < codes.length ? codes[n] : m[0]!;
    });
  }
  final text = words.contains('<:')
      ? words.replaceAllMapped(RegExp(r'<:([A-Za-z0-9_]{2,32}):[A-Za-z0-9-]{8,64}>'), (m) => ':${m[1]}:')
      : words;
  if (!hasMarkdown(text)) return text;
  return parseBlocks(text)
      .map(
        (b) => switch (b) {
          MdCode(:final code) => code,
          MdFold(:final title, :final lines) => [
            parseInline(title).map((s) => s.text).join(),
            for (final l in lines)
              '${l.bullet == null ? '' : '${l.bullet} '}${parseInline(l.text).map((s) => s.text).join()}',
          ].join('\n'),
          MdWords(:final lines) || MdQuote(:final lines) =>
            lines
                .map((l) => '${l.bullet == null ? '' : '${l.bullet} '}${parseInline(l.text).map((s) => s.text).join()}')
                .join('\n'),
        },
      )
      .join('\n');
}
