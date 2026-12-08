import 'package:flutter_test/flutter_test.dart';
import 'package:destinova/api.dart';
import 'package:destinova/markdown.dart';

void main() {
  test('custom emoji tokens', () {
    final e = CustomEmoji.fromToken('<:cool_cat:0f8a3c2e-1b2c-4d5e-8f90-123456789abc>')!;
    expect(e.name, 'cool_cat');
    expect(e.id, '0f8a3c2e-1b2c-4d5e-8f90-123456789abc');
    expect(e.token, '<:cool_cat:0f8a3c2e-1b2c-4d5e-8f90-123456789abc>');
    expect(CustomEmoji.fromToken(':cool_cat:'), isNull);
    expect(CustomEmoji.fromToken('<:cool_cat:0f8a3c2e-1b2c> x'), isNull);
    expect(plainMarkdown('hi <:cool_cat:0f8a3c2e-1b2c> and <:a_b:12345678-aa>'), 'hi :cool_cat: and :a_b:');
    final text = parseInline('x <:a_b:12345678-aa> y <:c_d:12345678-bb>').map((s) => s.text).join();
    expect(text, 'x <:a_b:12345678-aa> y <:c_d:12345678-bb>');
  });
}
