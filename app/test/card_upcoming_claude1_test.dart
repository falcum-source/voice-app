// The private styles of the batch claude-1 (card_upcoming_claude1.dart): nobody may see, pick or save them until the
// owner releases them, and they must draw on a card without trouble.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:destinova/card_access.dart';
import 'package:destinova/ui/card_styles.dart';

void main() {
  final styles = upcomingClaude1CardStyles;

  test('the private styles have ids, names and effects of their own', () {
    expect(styles.length, 54);
    final valid = RegExp(r'^claude1-[a-z0-9]+(-[a-z0-9]+)*$');
    for (final s in styles) {
      expect(s.id, matches(valid));
      expect(s.id.length, lessThanOrEqualTo(64));
      expect(s.decor.isPrivate, isTrue, reason: s.id);
      expect(s.decor.behind, isTrue, reason: s.id);
      expect(s.colors, isNotNull, reason: s.id);
      expect(s.decor.label, isNot(s.decor.name), reason: s.id);
    }
    expect({for (final s in styles) s.id}.length, styles.length);
    expect({for (final s in styles) s.name}.length, styles.length);
    expect({for (final s in styles) s.decor}.length, styles.length);
    // Every private effect belongs to a private style of one of the batches.
    expect(
      {
        for (final s in styles) s.decor,
        for (final s in upcomingGpt1CardStyles) s.decor,
        for (final s in upcomingGpt2CardStyles) s.decor,
        for (final s in upcomingClaude2CardStyles) s.decor,
        for (final s in upcomingComCardStyles) s.decor,
      },
      CardDecor.values.where((d) => d.isPrivate).toSet(),
    );
    // No private style of this batch shares a name with one of the other batches.
    final others = {
      for (final s in [...upcomingGpt1CardStyles, ...upcomingGpt2CardStyles]) s.name.toLowerCase(),
    };
    for (final s in styles) {
      expect(others, isNot(contains(s.name.toLowerCase())), reason: s.id);
    }
    // None shares an id or a name with a released style.
    final ids = {for (final s in cardStyles) s.id}, names = {for (final s in cardStyles) s.name};
    for (final s in styles) {
      expect(ids, isNot(contains(s.id)));
      expect(names, isNot(contains(s.name)), reason: s.id);
    }
  });

  test('nothing that lists styles to people has them', () {
    final private = {for (final s in styles) s.decor};
    for (final s in cardStyles) {
      expect(s.id, isNot(startsWith('claude1-')));
      expect(private, isNot(contains(s.decor)), reason: s.id);
    }
    for (final s in [...CardParts.backgrounds, ...CardParts.frames]) {
      expect(s.id, isNot(startsWith('claude1-')));
      expect(private, isNot(contains(s.decor)), reason: s.id);
    }
    for (final (_, effects) in CardParts.effectGroups) {
      for (final d in effects) {
        expect(d.isPrivate, isFalse, reason: d.name);
      }
    }
    for (final (_, picks) in [...CardParts.colourGroups, ...CardParts.frameGroups]) {
      for (final p in picks) {
        expect(p.id, isNot(startsWith('claude1-')));
      }
    }
    // In the app's card list as the batch 'claude-1', so the owners and admins can see and use them; the server keeps
    // them hidden from everyone else until the owner makes them available.
    expect(upcomingCardBatches['claude-1'], same(upcomingClaude1CardStyles));
    expect(cardStyles.where((s) => s.id.startsWith('claude1-')), isEmpty);
    // The shop and its bundles and seasons don't know them.
    final shop = File('../server/shop.mjs').readAsStringSync();
    expect(shop, isNot(contains('claude1')));
  });

  test('a private style shows only to the owners and admins, whole, never in a mix', () {
    for (final s in styles) {
      // By its id: the style itself (the owners and admins use it), but the pickers show it to nobody else.
      expect(cardStyleOf(s.id).id, s.id);
      expect(cardBatchOf(s.id), 'claude-1');
      expect(cardStyleShown(s.id, const CardAccess(known: true)), isFalse, reason: s.id);
      expect(cardStyleShown(s.id, const CardAccess(all: true, known: true)), isTrue, reason: s.id);
      // In a mix: the colours and the frame, without the effect.
      for (final name in {s.decor.name, s.decor.savedName(null), '${s.decor.name}-purple'}) {
        final mixed = cardStyleOf('mix_midnight_gold_$name');
        expect(mixed.decor, CardDecor.none, reason: name);
        expect(mixed.colors, cardStyleOf('midnight').colors);
        expect(CardParts.of('mix_midnight_gold_$name').decor, CardDecor.none, reason: name);
      }
      // Not colours or a frame of a mix.
      expect(CardParts.of('mix_${s.id}_${s.id}_none').id, isNull, reason: s.id);
    }
  });

  testWidgets('each private style draws on a card and lets clicks through', (tester) async {
    for (final s in styles) {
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
                    CardEffectOver(child: Container(height: 100, color: const Color(0xFF336699))),
                    Expanded(child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => taps++)),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 1000));
        expect(tester.takeException(), isNull, reason: s.id);
      }
      await tester.tapAt(tester.getCenter(find.byType(StyledCard)));
      expect(taps, 1, reason: s.id);
      // The words on it stay white: none of them is a white card.
      expect(s.light(const Color(0xFF336699)), isFalse, reason: s.id);
    }
    // And as the picker's small sample, still or moving, should it ever be listed.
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
