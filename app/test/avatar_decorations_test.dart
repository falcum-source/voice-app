import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:destinova/ui/avatar_decorations.dart';

void main() {
  test('decorations have unique ids and loop within the shared minute', () {
    final ids = upcomingAvatarDecors.map((d) => d.id).toSet();
    expect(ids.length, upcomingAvatarDecors.length);
    for (final d in upcomingAvatarDecors) {
      expect(60 % d.period.inSeconds, 0, reason: d.id);
      expect(d.period.inMilliseconds % 1000, 0, reason: d.id);
      expect(avatarDecorFor(d.id), same(d));
    }
    expect(avatarDecorFor('nope'), isNull);
  });

  testWidgets('every decoration draws round a picture without changing its size', (tester) async {
    for (final d in [null, ...upcomingAvatarDecors]) {
      await tester.pumpWidget(
        Center(
          child: AvatarDecoration(
            decor: d,
            size: 64,
            child: const SizedBox.square(dimension: 64, key: Key('pic')),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.byType(AvatarDecoration)), const Size(64, 64));
      expect(find.byKey(const Key('pic')), findsOneWidget);
    }
  });
}
