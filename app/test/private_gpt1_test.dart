import 'package:destinova/ui/avatar_decorations.dart';
import 'package:destinova/ui/card_styles.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('unreleased artwork stays out of profile choices and saved card mixes', () {
    final ids = cardStyles.map((s) => s.id).toSet();
    final effects = CardParts.effectGroups.expand((g) => g.$2).toSet();
    const drafts = [...upcomingGpt1CardStyles, ...upcomingGpt2CardStyles];
    final privateEffects = CardDecor.values.where((d) => d.isPrivate).toSet();
    // (The private effects of batch claude-1 are checked in card_upcoming_claude1_test.dart.)
    final gptEffects = privateEffects.where((d) => d.name.startsWith('gpt')).toSet();
    expect(gptEffects, drafts.map((s) => s.decor).toSet());
    expect(gptEffects.length, drafts.length);
    expect(privateEffects.difference(gptEffects), upcomingClaude1CardStyles.map((s) => s.decor).toSet());
    expect(effects.intersection(privateEffects), isEmpty);
    for (final style in drafts) {
      expect(ids.add(style.id), isTrue);
      expect(style.id, matches(r'^gpt[12]-[a-z0-9-]+$'));
      expect(cardStyleOf(style.id).id, 'plain');
      expect(CardParts.of(style.id).id, isNull);
      expect(CardParts.of('mix_midnight_none_${style.decor.name}').decor, CardDecor.none);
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
