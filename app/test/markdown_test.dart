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
  test('drop-downs', () {
    final b = parseBlocks('Intro\n>>> **Voice**\n- rooms\n- cameras\n\n>>> Chat\n- DMs\nafter\n\nend');
    expect(b.map((x) => x.runtimeType.toString()), ['MdWords', 'MdFold', 'MdFold', 'MdWords']);
    final voice = b[1] as MdFold;
    expect([voice.title, voice.lines.length, voice.lines[0].bullet], ['**Voice**', 2, '•']);
    expect((b[2] as MdFold).lines.map((l) => l.text), ['DMs', 'after']);
    expect(plainMarkdown('>>> Voice\n- rooms'), 'Voice\n• rooms');
    expect(parseBlocks('> quote').single, isA<MdQuote>());
  });

  test('Windows line ends (pasted text)', () {
    final b = parseBlocks('Intro\r\n\r\n>>> Voice\r\n- rooms\r\n- cameras\r\n\r\nend');
    expect(b.map((x) => x.runtimeType.toString()), ['MdWords', 'MdFold', 'MdWords']);
    final voice = b[1] as MdFold;
    expect([voice.title, voice.lines.length, voice.lines[0].bullet, voice.lines[0].text], ['Voice', 2, '•', 'rooms']);
  });

  test('emoji codes kept beside the characters that stand in for them', () {
    expect(plainMarkdown('**hi** :joy_cat: _x_', keepEmojis: true), 'hi :joy_cat: x');
    // Words with those characters of their own: they used to throw, which broke every place that shows the message.
    expect(plainMarkdown(':joy: \uE0009\uE001', keepEmojis: true), ':joy: \uE0009\uE001');
    expect(plainMarkdown(':joy: \uE000${'9' * 40}\uE001', keepEmojis: true), ':joy: \uE000${'9' * 40}\uE001');
  });
}
