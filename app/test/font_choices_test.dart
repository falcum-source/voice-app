import 'dart:io';
import 'dart:typed_data';

import 'package:destinova/ui/font_choices.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the app has the same name fonts as the server', () {
    final server = File('../server/app.mjs').readAsStringSync();
    final list = RegExp(r"NAME_FONTS = \[([^\]]*)\]").firstMatch(server)![1]!;
    final ids = RegExp(r"'([a-z0-9]+)'").allMatches(list).map((m) => m[1]).toList();
    expect(nameFonts.map((f) => f.id).toList()..sort(), ids..sort());
  });

  test('every name font has its file, and it is a font', () {
    for (final font in nameFonts) {
      final file = File('assets/fonts/names/${font.file}');
      expect(file.existsSync(), isTrue, reason: font.file);
      expect(looksLikeFont(file.readAsBytesSync()), isTrue, reason: font.file);
    }
    expect(looksLikeFont(Uint8List.fromList('not a font at all'.codeUnits)), isFalse);
  });

  testWidgets('name fonts and own font files load', (tester) async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await tester.runAsync(() async {
      for (final font in nameFonts) {
        await loadNameFont(font);
      }
      final bytes = File('assets/fonts/Inter-Regular.ttf').readAsBytesSync();
      expect(await loadOwnFontFamily(bytes), isNotNull);
      expect(await loadOwnFontFamily(Uint8List(100)), isNull);
    });
  });
}
