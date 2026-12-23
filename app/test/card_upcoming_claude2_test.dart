// The private styles of the batch claude-2 (card_upcoming_claude2.dart), one for every scene of the COM banners: nobody may
// see, pick or save them until the owner releases them, and they must draw on a card without trouble.
import 'dart:io';

import 'package:destinova/card_access.dart';
import 'package:destinova/ui/card_styles.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  final styles = upcomingClaude2CardStyles;

  test('there is one for every banner, with its name and an effect of its own', () {
    final banners = [...newComBanners, ...moreComBanners];
    expect([for (final s in styles) s.id], [for (final b in banners) 'claude2-${b.id}']);
    expect([for (final s in styles) s.name], [for (final b in banners) b.name]);
    expect({for (final s in styles) s.decor}, hasLength(styles.length));
    final others = [for (final s in allCardStyles) if (!styles.contains(s)) s];
    final names = {for (final s in others) s.name.toLowerCase()}, ids = {for (final s in others) s.id};
    for (final s in styles) {
      expect(s.id, matches(RegExp(r'^[a-z0-9][a-z0-9-]{0,47}$'))); // What the server's card list takes.
      expect(s.decor.name, matches(RegExp(r'^[A-Za-z][A-Za-z0-9]{0,47}$')));
      expect(s.decor.isPrivate && s.decor.isScene && s.decor.behind, isTrue, reason: s.id);
      expect(s.colors, isNotNull, reason: s.id);
      expect(ids, isNot(contains(s.id)));
      expect(names, isNot(contains(s.name.toLowerCase())), reason: s.id);
    }
  });

  test('only the owners and admins see them, whole, never in a mix', () {
    expect(upcomingCardBatches['claude-2'], same(styles));
    expect(cardStyles.where((s) => s.id.startsWith('claude2-') || s.decor.isScene), isEmpty);
    for (final s in [...CardParts.backgrounds, ...CardParts.frames]) {
      expect(s.decor.isScene, isFalse, reason: s.id);
    }
    for (final (_, effects) in CardParts.effectGroups) {
      expect(effects.any((d) => d.isScene), isFalse);
    }
    for (final (_, picks) in [...CardParts.colourGroups, ...CardParts.frameGroups]) {
      expect(picks.any((p) => p.id.startsWith('claude2-')), isFalse);
    }
    for (final s in styles) {
      expect(cardStyleOf(s.id).id, s.id);
      expect(cardBatchOf(s.id), 'claude-2');
      expect(cardStyleShown(s.id, const CardAccess(known: true)), isFalse, reason: s.id);
      expect(cardStyleShown(s.id, const CardAccess(all: true, known: true)), isTrue, reason: s.id);
      expect(cardStyleOf('mix_midnight_gold_${s.decor.name}').decor, CardDecor.none, reason: s.id);
      expect(CardParts.of('mix_${s.id}_${s.id}_none').id, isNull, reason: s.id);
    }
    expect(File('../server/shop.mjs').readAsStringSync(), isNot(contains('claude2')));
  });

  testWidgets('each draws on a card, over its banner or with it kept, and lets clicks through', (tester) async {
    for (final s in styles) {
      for (final keep in [false, true]) {
        var taps = 0;
        await tester.pumpWidget(
          MaterialApp(
            home: Center(
              child: SizedBox(
                width: 300,
                height: 420,
                child: StyledCard(
                  style: s,
                  banner: const Color(0xFF336699),
                  blur: false,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      CardEffectOver(keepScene: keep, child: Container(height: 100, color: const Color(0xFF336699))),
                      Expanded(child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => taps++)),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        for (var i = 0; i < 4; i++) {
          await tester.pump(const Duration(milliseconds: 1700));
          expect(tester.takeException(), isNull, reason: s.id);
        }
        await tester.tapAt(tester.getCenter(find.byType(StyledCard)));
        expect(taps, 1, reason: s.id);
      }
      expect(s.light(const Color(0xFF336699)), isFalse, reason: s.id);
    }
    // And as the picker's small sample, still or moving.
    await tester.pumpWidget(
      MaterialApp(
        home: Material(
          child: SingleChildScrollView(
            child: Wrap(
              children: [
                for (final s in styles) ...[
                  CardStyleSample(still: true, style: s, banner: Colors.blue, selected: false, onTap: () {}),
                  CardStyleSample(style: s, banner: Colors.blue, selected: false, onTap: () {}),
                ],
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
  });
}
