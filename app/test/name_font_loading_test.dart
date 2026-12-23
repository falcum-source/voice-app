// The fonts people picked for their names: for each one that comes in, all the text there is is laid out again. So not
// while a page moves, and the ones wanted together in one go.
import 'dart:async' show unawaited;

import 'package:destinova/api.dart' show learnNames;
import 'package:destinova/calm.dart';
import 'package:destinova/ui/font_choices.dart';
import 'package:destinova/ui/role_name.dart';
import 'package:destinova/ui/swipe_back.dart' show SwipeBackRoute;
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'profile_scope.dart';

/// (Each font loads once per run, so every test has its own.)
void main() {
  var came = 0;
  void count() => came++;
  setUp(() {
    came = 0;
    PaintingBinding.instance.systemFonts.addListener(count);
  });
  tearDown(() => PaintingBinding.instance.systemFonts.removeListener(count));

  double widthOf(WidgetTester tester, String text) =>
      tester.renderObject<RenderParagraph>(find.descendant(of: find.text(text), matching: find.byType(RichText))).size.width;

  Future<void> app(WidgetTester tester) => tester.pumpWidget(
    profileScope(MaterialApp(navigatorObservers: [Calm()], home: const Scaffold(body: Text('some text')))),
  );

  /// Fonts are read and handed over outside the test's own time: gives them a little of that.
  Future<void> aMoment(WidgetTester tester) async {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 4)));
    await tester.idle();
  }

  /// Until [n] fonts came in.
  Future<void> fonts(WidgetTester tester, int n) async {
    for (var i = 0; came < n && i < 1000; i++) {
      await aMoment(tester);
    }
    expect(came, n);
  }

  for (final (on, font, other, hz) in const [
    (TargetPlatform.iOS, 'bangers', 'bebas', 60),
    (TargetPlatform.iOS, 'cinzel', 'orbitron', 120),
    (TargetPlatform.android, 'fredoka', 'marker', 120),
    (TargetPlatform.windows, 'pixel', 'righteous', 60),
  ]) {
    testWidgets('a page with new name fonts has them once it is in its place, not halfway ($hz Hz)', (tester) async {
      learnNames({'username': 'ana#4821', 'nameFont': font});
      learnNames({'username': 'ben#1234', 'nameFont': other});
      await app(tester);
      Widget page(BuildContext _) => const Scaffold(
        body: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            MemberName('ana#4821', group: null, userId: '1'),
            MemberName('ben#1234', group: null, userId: '2'),
          ],
        ),
      );
      tester
          .state<NavigatorState>(find.byType(Navigator))
          .push(
            on == TargetPlatform.windows ? MaterialPageRoute<void>(builder: page) : SwipeBackRoute<void>(builder: page),
          );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1));
      expect(tester.widget<Text>(find.text('ana')).style?.fontFamily, 'destinova-name-$font');
      final before = widthOf(tester, 'ana');
      var moved = 0;
      while (Calm.moving && moved < 60) {
        await aMoment(tester);
        expect(came, 0);
        expect(widthOf(tester, 'ana'), before);
        await tester.pump(Duration(microseconds: 1000000 ~/ hz));
        moved++;
      }
      expect(moved, greaterThan(10));
      // Both before the next frame: the text is laid out once for them.
      await fonts(tester, 2);
      await tester.pump();
      await tester.pump();
      expect(widthOf(tester, 'ana'), isNot(before));
      await tester.pumpAndSettle();
      expect(came, 2);
    }, variant: TargetPlatformVariant.only(on));
  }

  testWidgets('with nothing moving a name has its font at once', (tester) async {
    learnNames({'username': 'cas#4821', 'nameFont': 'creepster'});
    await tester.pumpWidget(
      profileScope(const MaterialApp(home: Scaffold(body: Center(child: MemberName('cas#4821', group: null, userId: '1'))))),
    );
    final before = widthOf(tester, 'cas');
    await fonts(tester, 1);
    await tester.pump();
    await tester.pump();
    expect(widthOf(tester, 'cas'), isNot(before));
  });

  testWidgets('fonts read ahead come in together, and a page that shows them then has them from the start', (tester) async {
    await app(tester);
    unawaited(loadNameFonts(['lobster', 'monoton', 'a font from a newer app', 'pacifico']));
    await fonts(tester, 3);
    await tester.pumpAndSettle();
    learnNames({'username': 'dee#4821', 'nameFont': 'lobster'});
    await tester.pumpWidget(
      profileScope(const MaterialApp(home: Scaffold(body: Center(child: MemberName('dee#4821', group: null, userId: '1'))))),
    );
    final first = widthOf(tester, 'dee');
    await tester.pumpAndSettle();
    expect(widthOf(tester, 'dee'), first);
    await loadNameFonts(['lobster', 'pacifico']);
    expect(came, 3, reason: 'once each');
  });
}
