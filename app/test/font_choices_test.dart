import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui show ImageByteFormat;

import 'package:destinova/api.dart' show learnNames;
import 'package:destinova/ui/font_choices.dart';
import 'package:destinova/ui/role_name.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'profile_scope.dart';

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

  test('the likeliest installed font for what is typed', () {
    const fonts = [
      'Arial', 'Arial Black', 'Arial Rounded MT', 'Bahnschrift', 'Calibri', 'Cambria', 'Comic Sans MS', 'Consolas',
      'Segoe Print', 'Segoe Script', 'Segoe UI', 'Segoe UI Emoji', 'Times New Roman', 'Trebuchet MS', 'Verdana',
    ];
    expect(likelyFonts('', fonts), isEmpty);
    expect(likelyFonts('zzzz', fonts), isEmpty);
    // The shortest name starting with it comes first, then the others.
    expect(likelyFonts('ar', fonts), ['Arial', 'Arial Black', 'Arial Rounded MT']);
    expect(likelyFonts('seg', fonts).first, 'Segoe UI');
    expect(likelyFonts('SEGOE UI', fonts), ['Segoe UI', 'Segoe UI Emoji']);
    // Spaces don't matter, a word inside the name counts, and so does a letter wrong.
    expect(likelyFonts('segoeui', fonts).first, 'Segoe UI');
    expect(likelyFonts('timesnew', fonts), ['Times New Roman']);
    expect(likelyFonts('sans', fonts), ['Comic Sans MS']);
    expect(likelyFonts('roman', fonts), ['Times New Roman']);
    expect(likelyFonts('Segeo UI', fonts).first, 'Segoe UI');
    expect(likelyFonts('verdanna', fonts), ['Verdana']);
    expect(likelyFonts('c', fonts, limit: 2), ['Calibri', 'Cambria']);

    // Filling a name in while typing: only one that starts with exactly what's typed.
    expect(fontStartingWith('seg', fonts), 'Segoe UI');
    expect(fontStartingWith('Segoe UI', fonts), 'Segoe UI');
    expect(fontStartingWith('segoe ui ', fonts), 'Segoe UI Emoji');
    expect(fontStartingWith('arial b', fonts), 'Arial Black');
    expect(fontStartingWith('segoeui', fonts), isNull);
    expect(fontStartingWith('sans', fonts), isNull);
    expect(fontStartingWith(' ', fonts), isNull);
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
    // Loaded first: arriving as the test ends, it would still have a frame to draw.
    await tester.runAsync(() => loadNameFont(nameFonts.firstWhere((f) => f.id == 'pacifico')));
    await tester.pump();
    learnNames({'username': 'ana#4821', 'nameFont': 'pacifico'});
    String? familyOf(String text) => tester.widget<Text>(find.text(text)).style?.fontFamily;
    await tester.pumpWidget(profileScope(
      const MaterialApp(
        home: Column(
          children: [
            MemberName('ana#4821', group: null, userId: '1'),
            MemberName('You', fontOf: 'ana#4821', group: null, userId: '1'),
            MemberName('ben#1234', group: null, userId: '2'),
          ],
        ),
      ),
    ));
    expect(familyOf('ana'), 'destinova-name-pacifico');
    expect(familyOf('You'), 'destinova-name-pacifico');
    expect(familyOf('ben'), isNot('destinova-name-pacifico'));
    learnNames({'username': 'ana#4821'}); // (no font any more)
    expect(nameStyleOf('ana#4821', null), isNull);
  });

  testWidgets('a role’s gradient covers the whole letters in every name font, also what leans out of the text’s box', (tester) async {
    await tester.runAsync(() async {
      for (final font in nameFonts) {
        await loadNameFont(font);
      }
    });
    final area = GlobalKey();
    for (final font in nameFonts) {
      for (final animated in [false, true]) {
        for (final name in ['MY NAME IS GOSTAVO', 'jolly fluff']) {
          await tester.pumpWidget(MaterialApp(
            home: Center(
              child: RepaintBoundary(
                key: area,
                child: Padding(
                  padding: const EdgeInsets.all(40),
                  // No green in either colour: any that shows is a letter (or a bit of one) the gradient missed.
                  child: RoleName(name, color: 0x7F00FF, color2: 0xE100FF, animated: animated, style: nameFontStyle(font.id, const TextStyle(fontSize: 32))),
                ),
              ),
            ),
          ));
          final pixels = (await tester.runAsync(() async {
            final image = await (area.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
            final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
            image.dispose();
            return bytes!;
          }))!;
          var coloured = 0, missed = 0;
          for (var at = 0; at < pixels.lengthInBytes; at += 4) {
            if (pixels.getUint8(at + 3) == 0) continue;
            pixels.getUint8(at + 1) > 8 ? missed++ : coloured++;
          }
          expect(coloured, greaterThan(100), reason: '${font.id}: $name');
          expect(missed, 0, reason: '${font.id}: $name');
        }
      }
    }
    await tester.pumpWidget(const SizedBox());
  });
}
