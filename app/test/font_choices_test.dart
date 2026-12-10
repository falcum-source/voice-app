import 'dart:io';
import 'dart:typed_data';

import 'package:destinova/api.dart' show learnNames;
import 'package:destinova/ui/font_choices.dart';
import 'package:destinova/ui/role_name.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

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

  testWidgets('a name shows in the font its person picked, "You" in your own', (tester) async {
    learnNames({'username': 'ana#4821', 'nameFont': 'pacifico'});
    String? familyOf(String text) => tester.widget<Text>(find.text(text)).style?.fontFamily;
    await tester.pumpWidget(
      const MaterialApp(
        home: Column(
          children: [
            MemberName('ana#4821', group: null, userId: '1'),
            MemberName('You', fontOf: 'ana#4821', group: null, userId: '1'),
            MemberName('ben#1234', group: null, userId: '2'),
          ],
        ),
      ),
    );
    expect(familyOf('ana'), 'destinova-name-pacifico');
    expect(familyOf('You'), 'destinova-name-pacifico');
    expect(familyOf('ben'), isNot('destinova-name-pacifico'));
    learnNames({'username': 'ana#4821'}); // (no font any more)
    expect(nameStyleOf('ana#4821', null), isNull);
  });
}
