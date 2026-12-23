import 'package:destinova/card_access.dart';
import 'package:destinova/ui/avatar_decorations.dart';
import 'package:destinova/ui/card_styles.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // They're in the app's registry (allCardStyles, upcomingCardBatches) so the owner and admins can see and use them; the
  // pickers show them to nobody else until the owner makes them available (Settings → Admin → Cards; picked whole, not as
  // parts of a mix), and the server refuses them for everyone else (server/card-catalog.mjs).
  test('unreleased artwork stays out of profile choices', () {
    final ids = cardStyles.map((s) => s.id).toSet();
    final effects = CardParts.effectGroups.expand((g) => g.$2).toSet();
    const drafts = [...upcomingGpt1CardStyles, ...upcomingGpt2CardStyles];
    final privateEffects = CardDecor.values.where((d) => d.isPrivate).toSet();
    // (The private effects of the claude batches are checked in card_upcoming_claude1_test.dart and card_upcoming_claude2_test.dart.)
    final gptEffects = privateEffects.where((d) => d.name.startsWith('gpt')).toSet();
    expect(gptEffects, drafts.map((s) => s.decor).toSet());
    expect(gptEffects.length, drafts.length);
    expect(
      privateEffects.difference(gptEffects),
      [...upcomingClaude1CardStyles, ...upcomingClaude2CardStyles, ...upcomingComCardStyles].map((s) => s.decor).toSet(),
    );
    expect(effects.intersection(privateEffects), isEmpty);
    for (final style in drafts) {
      expect(ids.add(style.id), isTrue);
      expect(style.id, matches(r'^gpt[12]-[a-z0-9-]+$'));
      expect(cardBatchOf(style.id), isNotNull);
      expect(cardStyleShown(style.id, const CardAccess(known: true)), isFalse);
      expect(cardStyleShown(style.id, const CardAccess(all: true, known: true)), isTrue);
      expect(cardStyleOf(style.id).id, style.id);
      expect(CardParts.of(style.id).id, style.id);
      expect(CardParts.of('mix_midnight_none_${style.decor.name}').decor, CardDecor.none);
      // Not parts of the Customise menu: no mixes with them.
      expect(CardParts.of('mix_${style.id}_${style.id}_none').id, isNull);
      expect(CardParts.backgrounds.any((s) => s.id == style.id), isFalse);
      expect(CardParts.frames.any((s) => s.id == style.id), isFalse);
    }
    for (final d in upcomingAvatarDecors.where((d) => d.id.startsWith('gpt1-'))) {
      expect(ids.add(d.id), isTrue);
      expect(d.id, matches(r'^gpt1-[a-z0-9-]+$'));
    }
  });
}
