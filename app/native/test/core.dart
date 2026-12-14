// The same checks exercise Dart FFI and the Dart-to-JavaScript Wasm bridge.
import 'dart:typed_data';

import 'package:destinova/core/core.dart';
import 'package:destinova/core/search_filters.dart';
import 'package:destinova/markdown.dart';

void check(List<int>? actual, List<int> expected) {
  if (actual == null || actual.length != expected.length) {
    throw StateError('Expected $expected, got $actual');
  }
  for (var i = 0; i < actual.length; i++) {
    if (actual[i] != expected[i]) throw StateError('Expected $expected, got $actual');
  }
}

class _Message {
  _Message(this.text);
  String text;
}

Future<void> main() async {
  final pair = Uint16List.fromList([2, 0, 31, 2, 0, 255]);
  check(CoreOp.searchFilters.bytes(Uint8List.sublistView(pair)), [
    0x80000000, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0x80000000,
  ]);
  if (CoreOp.searchFilters.bytes(Uint8List.fromList([1, 0, 9])) != null) {
    throw StateError('Accepted partial UTF-16 data');
  }
  final rows = List.generate(600, (i) => _Message('CAFÉ 🎵 Ελληνικά 🧡 NUL\x00 e\u0301 这是一个测试 number $i'));
  final local = SearchFilters<_Message>((row) => row.text);
  await local.prepare(rows, () => true);
  rows[212].text = 'Changed';
  for (final words in [
    ['café', '🎵'],
    ['ελληνικά', '20'],
    ['e\u0301', '一个'],
    ['l\x00'],
    ['changed'],
    ['x'],
    ['abce'],
    ['\udfb5'],
  ]) {
    final hit = local.query(words);
    for (final row in rows) {
      if (hit(row) != words.every(row.text.toLowerCase().contains)) throw StateError('Local search mismatch for $words');
    }
  }
  check(CoreOp.picture.bytes(Uint8List.fromList([...'GIF89a'.codeUnits, 37, 0, 21, 0])), [1, 37, 21]);
  check(CoreOp.video.bytes(Uint8List.fromList('0000ftypqt  '.codeUnits)), [1]);
  check(CoreOp.bgra.bytes(Uint8List.fromList([1, 2, 3, 4, 9, 8, 7, 0])), [0x04010203, 0x00090807]);
  final fonts = Uint16List.fromList(['arial', 'arial', 'arial mt', 'new arial', 'xarial', 'arila', 'verdana'].join('\u0000').codeUnits);
  check(CoreOp.fontRanks.bytes(Uint8List.sublistView(fonts)), [0, 1, 2, 3, 4, 5]);
  check(CoreOp.gifLzw.bytes(Uint8List.fromList([51])), [7, 1728054280, 1028]);
  if (CoreOp.gifLzw.bytes(Uint8List(0)) != null) throw StateError('Accepted empty GIF image data');
  final overlay = Uint8List(1034)..setAll(4, [1, 2, 3, 255])..setAll(1024, [0, 1, 4, 5, 6, 7, 8, 9, 10, 11]);
  check(CoreOp.gifComposite.bytes(overlay), [0x07060504, 0xff030201]);
  if (CoreOp.gifComposite.bytes(Uint8List(1028)) != null) throw StateError('Accepted malformed GIF planes');
  final resize = Uint8List.fromList([2,0,0,0, 1,0,0,0, 1,0,0,0, 1,0,0,0, 8,4,0,255, 0,2,2,0]);
  check(CoreOp.gifResize.bytes(resize), [0x7f010304]);
  resize[8] = 3;
  if (CoreOp.gifResize.bytes(resize) != null) throw StateError('Accepted upscaling');
  final pixels = Uint8List(1024 + 20);
  for (var i = 0; i < 255; i++) {
    pixels[i * 4 + 1] = i;
  }
  pixels[1020] = 4;
  pixels.setAll(1024, [0, 7, 0, 128, 0, 50, 0, 127, 0, 11, 0, 255, 0, 254, 0, 255, 0, 2, 0, 255]);
  check(CoreOp.gifIndices.bytes(pixels), [0xfe0bff07, 2]);
  if (CoreOp.gifIndices.bytes(Uint8List.sublistView(pixels, 0, pixels.length - 1)) != null) {
    throw StateError('Accepted a truncated pixel');
  }
  final text = '😀 **nested _style_** ||secret||';
  final spans = parseInline(text);
  if (spans.length != 5 || spans[2].text != 'style' || !spans[2].bold || !spans[2].italic || spans.last.spoiler != 0) {
    throw StateError('Markdown span boundaries changed');
  }
  check(CoreOp.inline.bytes(Uint8List.view(Uint16List.fromList('**😀**'.codeUnits).buffer)), [2, 4, 1, 0]);
  check(CoreOp.waveform.numbers([3, 0, .1, .5, .75, 1, 0]), [1, 7, 9]);
  check(CoreOp.evict.numbers([10, 5, 7, 2, 1, 3, 5]), [1, 2]);
  check(CoreOp.page.numbers([1, 4, 1, 2, 3, 0, 2, 1, 3, 0, 4, 0]), [0, 5, 6, 3]);
  check(CoreOp.page.numbers([1, 3, 1, 2, 0]), [2]);
  check(CoreOp.unread.numbers([4, 8, 1, 5, 1, 6, 0, 7, 1, 8, 0, 9, 0]), [2, 1, 2]);
  check(CoreOp.unread.numbers([4, 8, 1, 6, 0]), [1, 0, 0]);
  check(CoreOp.poll.numbers([2, 0, 1, 1, 0, 1, 0, 0]), [1, 0, 1]);
  check(CoreOp.poll.numbers([2, 1, 1, 1, 0, 1, 0, 1]), [2, 0, 2]);
  check(CoreOp.stream.numbers([60, 300, 60, 0, 500, 40, 1]), [1, 3]);
  check(CoreOp.stream.numbers([60, 30, double.nan, 0]), [0, 1]);
  check(CoreOp.folders.numbers([4, 0, 0, 0, 1, -2, 3, 2, 2, 0, 1]), [4, 3, 1, 0xfffffffe, 1, 2]);
  check(CoreOp.folders.numbers([3, 1, 3, 2, 1, 2, 3]), [1, 0x80000000, 2, 2, 3]);
  check(CoreOp.refresh.numbers([1, 0, 2, 0]), [1]);
  check(CoreOp.refresh.numbers([1, 1, 2, 0]), [0]);
  check(CoreOp.trim.numbers([2, 10, 24, -1, 4, 10, 5]), [1, 2]);
  check(CoreOp.loss.numbers([50, 49, 1]), []);
  check(CoreOp.loss.numbers([50, 100, 8, 90, 10, 98, 2]), [2]);
  check(CoreOp.loss.numbers([50, 80, -1, 97, 3]), [3]);
  check(CoreOp.bounds.bytes(Uint8List.fromList([2, 0, 0, 0, 0, 0, 0, 8, 0, 0, 0, 9])), [1, 0, 2, 1]);
  check(CoreOp.delivered.numbers([3, 1, 0, 4, 0, 0, 1, 0, 0]), [0, 4, 1, 3]);
  check(CoreOp.delivered.numbers([3, 1, 0, 3, 2, 0, 1]), [0, 1]);
  final blocks = parseBlocks('# Title\n> hi\n```dart\n😀\n```\n>>> More\n  - item');
  if (blocks.length != 4 || (blocks[2] as MdCode).code != '😀' || (blocks[3] as MdFold).lines.single.indent != 1) {
    throw StateError('Markdown blocks changed');
  }
  // Grow Wasm memory between two small calls, including a zero-length result.
  check(CoreOp.picture.bytes(Uint8List(4 << 20)), [0, 0, 0]);
  check(CoreOp.refresh.numbers([1, 0, 0]), []);
  check(CoreOp.video.bytes(Uint8List(0)), [0]);
}
