import 'package:flutter_test/flutter_test.dart';
import 'package:destinova/markdown.dart';

String show(String s) => parseInline(s).map((x) {
  final marks = [
    if (x.bold) 'b',
    if (x.italic) 'i',
    if (x.underline) 'u',
    if (x.strike) 's',
    if (x.code) 'c',
    if (x.spoiler != null) 'h${x.spoiler}',
  ].join();
  return marks.isEmpty ? x.text : '[$marks:${x.text}]';
}).join();

void main() {
  test('inline marks', () {
    expect(show('**bold** and *it* and _it_'), '[b:bold] and [i:it] and [i:it]');
    expect(show('__under__ ~~gone~~ ||secret|| `a*b*c`'), '[u:under] [s:gone] [h0:secret] [c:a*b*c]');
    expect(show('***both*** **bold _and it_**'), '[bi:both] [b:bold ][bi:and it]');
    expect(show('snake_case_name and 2 * 3 * 4'), 'snake_case_name and 2 * 3 * 4');
    expect(show(r'\*not\* https://x.com/a_b_c_'), '*not* https://x.com/a_b_c_');
    expect(show('||a|| ||b||'), '[h0:a] [h1:b]');
  });
  test('blocks', () {
    final b = parseBlocks('# Title\n- one\n  - two\n1. first\n> quoted\n> more\nafter\n```\ncode *x*\n```\nend');
    expect(b.map((x) => x.runtimeType.toString()), ['MdWords', 'MdQuote', 'MdWords', 'MdCode', 'MdWords']);
    final w = (b[0] as MdWords).lines;
    expect([w[0].heading, w[1].bullet, w[2].indent, w[3].bullet], [1, '•', 1, '1.']);
    expect((b[3] as MdCode).code, 'code *x*');
    expect(plainMarkdown('**hi** _there_'), 'hi there');
    expect((parseBlocks('```js\nlet a\n```')[0] as MdCode).code, 'let a');
    expect((parseBlocks('```one line```')[0] as MdCode).code, 'one line');
  });
}
