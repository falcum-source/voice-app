// The pages with a grid of cards to pick from (the Customise menu, the beta testers' page, the owner's Cards page) only
// make the rows on screen and a little past it, and otherwise work as when every card was made at once.
import 'package:destinova/api.dart' show Api, ShopInfo, User;
import 'package:destinova/beta_claims.dart';
import 'package:destinova/card_access.dart';
import 'package:destinova/features.dart';
import 'package:destinova/main.dart' show AppScope;
import 'package:destinova/state.dart' show AppState;
import 'package:destinova/ui/beta_cards_view.dart';
import 'package:destinova/ui/card_catalog_view.dart';
import 'package:destinova/ui/card_customiser.dart';
import 'package:destinova/ui/card_styles.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

final _new = [for (final batch in upcomingCardBatches.values) ...batch];

class _Shop extends Fake implements ShopInfo {
  /// One card further down that's only in the shop.
  static final locked = _new[_new.length ~/ 2].id;
  @override
  bool usable(String id) => id != locked;
}

class _Api extends Fake implements Api {
  @override
  bool get owner => false;
  @override
  Future<Map<String, dynamic>> cardCatalog() async => {
    'canManage': false,
    'styles': [
      for (final s in cardStyles) {'id': s.id, 'status': 'free'},
      for (final s in _new) {'id': s.id, 'status': 'hidden', 'batch': 'New'},
    ],
    'bundles': <Map<String, dynamic>>[],
  };
}

class _State extends Fake implements AppState {
  @override
  final ShopInfo shop = _Shop();
  @override
  final Api api = _Api();
  @override
  User? get user => null;
  @override
  Future<void> loadShop() async {}
}

final _made = find.byType(CardStyleSample, skipOffstage: false);
Finder _card(String id) => find.byWidgetPredicate((w) => w is CardStyleSample && w.style.id == id);
Finder get _list => find.byType(Scrollable).last;

void _screen(WidgetTester tester, Size size) {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

/// Opens the Customise menu on the card saved as [start], at the step called [step].
Future<void> _customise(
  WidgetTester tester,
  String step, {
  String? start,
  Map<String, Object> access = const {'all': true},
}) async {
  CardAccess.take(access);
  await tester.pumpWidget(
    AppScope(
      state: _State(),
      child: MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => customiseCard(context, start: start, banner: const Color(0xFF336699)),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pump(const Duration(seconds: 1));
  await tester.tap(find.descendant(of: find.byType(SegmentedButton<int>), matching: find.textContaining(step)));
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  tearDown(() {
    CardAccess.clear();
    BetaClaims.clear();
    Features.clear();
  });

  testWidgets('rows of cards are where a Wrap puts them', (tester) async {
    _screen(tester, const Size(1400, 900));
    for (final centred in [false, true]) {
      for (final width in [90.0, 292.0, 391.9, 392.0, 520.0, 1167.5]) {
        for (final count in [1, 4, 23]) {
          final cards = [
            for (var i = 0; i < count; i++) SizedBox(key: ValueKey(i), width: 92, height: 80 + 7.0 * (i % 3)),
          ];
          Future<List<Rect>> rects(List<Widget> children) async {
            await tester.pumpWidget(
              SingleChildScrollView(
                child: Align(
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                    width: width,
                    child: Directionality(
                      textDirection: TextDirection.ltr,
                      child: Column(
                        crossAxisAlignment: centred ? CrossAxisAlignment.center : CrossAxisAlignment.start,
                        children: children,
                      ),
                    ),
                  ),
                ),
              ),
            );
            return [for (var i = 0; i < count; i++) tester.getRect(find.byKey(ValueKey(i)))];
          }

          final wrap = await rects([Wrap(spacing: 8, runSpacing: 10, children: cards)]);
          final rows = await rects(
            cardRows(cards, width: width, tile: 92, spacing: 8, runSpacing: 10, centred: centred)
                .map((row) => Align(alignment: Alignment.topLeft, child: row))
                .toList(),
          );
          for (var i = 0; i < count; i++) {
            expect(rows[i], rectMoreOrLessEquals(wrap[i], epsilon: .001), reason: '$i of $count in $width, $centred');
          }
        }
      }
    }
  });

  for (final (name, size) in [('a phone', const Size(390, 844)), ('a desktop', const Size(1200, 900))]) {
    testWidgets('Full cards makes the rows on screen, and the rest as they come, on $name', (tester) async {
      _screen(tester, size);
      await _customise(tester, 'Full cards');
      expect(_card(_new.first.id), findsOneWidget);
      expect(_made.evaluate().length, inInclusiveRange(4, 60));
      expect(_new.length, greaterThan(150));
      await tester.scrollUntilVisible(_card(_new.last.id), 200, scrollable: _list, maxScrolls: 100);
      expect(_card(_new.last.id), findsOneWidget);
      expect(_made.evaluate().length, inInclusiveRange(4, 60));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a pick keeps the place in the list, and the marks are there when a card comes back', (tester) async {
    _screen(tester, const Size(1200, 900));
    await _customise(tester, 'Full cards');
    final locked = _card(_Shop.locked);
    await tester.scrollUntilVisible(locked, 200, scrollable: _list, maxScrolls: 100);
    await tester.pump();
    final lock = find.descendant(
      of: find.ancestor(of: locked, matching: find.byType(Stack)).first,
      matching: find.byIcon(Icons.lock_rounded),
    );
    expect(lock, findsOneWidget);

    final position = tester.state<ScrollableState>(_list).position;
    final at = position.pixels;
    await tester.tap(locked);
    await tester.pump(const Duration(milliseconds: 400));
    expect(position.pixels, at);
    expect(tester.widget<CardStyleSample>(locked).selected, isTrue);
    expect(find.text('Get it in the shop'), findsOneWidget);

    position.jumpTo(0);
    await tester.pump();
    expect(locked, findsNothing);
    position.jumpTo(at);
    await tester.pump();
    expect(tester.widget<CardStyleSample>(locked).selected, isTrue);
    expect(lock, findsOneWidget);
  });

  testWidgets('a list that fits stays where it is when a finger pulls it', (tester) async {
    _screen(tester, const Size(390, 844));
    await _customise(
      tester,
      'Full cards',
      access: {
        'added': [for (final s in _new.take(3)) s.id],
      },
    );
    expect(_made, findsNWidgets(3));
    final at = tester.getRect(_made.first);
    final finger = await tester.startGesture(at.center);
    await finger.moveBy(const Offset(0, 30));
    await finger.moveBy(const Offset(0, 40));
    await tester.pump();
    expect(tester.getRect(_made.first), at);
    await finger.up();
    await tester.pumpAndSettle();
  }, variant: TargetPlatformVariant.mobile());

  testWidgets('your own gradient\'s controls come and go without moving the list', (tester) async {
    _screen(tester, const Size(1200, 900));
    await _customise(tester, 'Colours');
    final position = tester.state<ScrollableState>(_list).position;
    position.jumpTo(60);
    await tester.pump();
    expect(find.text('Your gradient', skipOffstage: false), findsNothing);
    await tester.tap(find.text('Custom gradient'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(position.pixels, 60);
    expect(find.text('Your gradient', skipOffstage: false), findsOneWidget);
    // They stay as they are while they're scrolled away.
    final top = tester.element(find.text('Top', skipOffstage: false));
    position.jumpTo(position.maxScrollExtent);
    await tester.pump();
    position.jumpTo(60);
    await tester.pump();
    expect(tester.element(find.text('Top', skipOffstage: false)), same(top));
    await tester.tap(find.text('Midnight'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(position.pixels, 60);
    expect(find.text('Your gradient', skipOffstage: false), findsNothing);
  });

  testWidgets('Tab goes through every card in order, bringing each into view', (tester) async {
    _screen(tester, const Size(1200, 900));
    await _customise(tester, 'Full cards');
    final view = tester.getRect(_list);
    final seen = <String>[];
    for (var i = 0; i < 400 && seen.length < _new.length; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final focus = FocusManager.instance.primaryFocus!.context!;
      final card = focus.findAncestorWidgetOfExactType<CardStyleSample>();
      if (card == null) continue;
      seen.add(card.style.id);
      final box = focus.findRenderObject()! as RenderBox;
      expect(view.contains(box.localToGlobal(box.size.center(Offset.zero))), isTrue, reason: card.style.id);
    }
    expect(seen, [for (final s in _new) s.id]);
  });

  testWidgets('the beta testers\' page makes the rows on screen, with a tap showing on top of the section', (tester) async {
    _screen(tester, const Size(390, 844));
    Features.take([betaClaimsFeature]);
    BetaClaims.take({
      'claims': 5,
      'left': 4,
      'claimed': [_new.last.id],
      'betaOnly': <String>[],
      'owned': <String>[],
      'unreleased': [for (final s in _new) s.id],
      'claimable': [for (final s in _new) if (s != _new.last) s.id],
    });
    await tester.pumpWidget(AppScope(state: _State(), child: const MaterialApp(home: BetaCardsScreen())));
    await tester.pump();
    expect(_made.evaluate().length, inInclusiveRange(1, 30));
    await tester.scrollUntilVisible(_card(_new.last.id), 300, scrollable: _list, maxScrolls: 100);
    await tester.pump();
    expect(_made.evaluate().length, inInclusiveRange(1, 30));
    // The one that's claimed still says so.
    expect(find.text('Yours'), findsOneWidget);
    // A tap's splash is drawn on the nearest Material: on the page's it would be hidden by the section's colour.
    final section = find.ancestor(of: _card(_new.last.id), matching: find.byType(DecoratedSliver));
    expect(section, findsOneWidget);
    expect(
      find.ancestor(
        of: _card(_new.last.id),
        matching: find.descendant(of: section, matching: find.byType(Material)),
      ),
      findsOneWidget,
    );
  });

  testWidgets('a card that comes back looks the same, and nothing is kept of it', (tester) async {
    _screen(tester, const Size(390, 844));
    addTearDown(trimCardLayers);
    await tester.pumpWidget(AppScope(state: _State(), child: const MaterialApp(home: CardCatalogScreen())));
    await tester.pump();
    await tester.pump();
    final list = find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).last;
    final position = tester.state<ScrollableState>(list).position;
    // One whose artwork a whole card keeps as pictures.
    final card = _card('com-frost');
    await tester.scrollUntilVisible(card, 400, scrollable: list, maxScrolls: 200);
    await tester.pump();
    final at = position.pixels;
    Future<List<int>> look() async => (await tester.runAsync(() async {
      final layer = tester.renderObject<RenderRepaintBoundary>(
        find.descendant(of: card, matching: find.byType(RepaintBoundary)).first,
      );
      final image = await layer.toImage();
      final bytes = await image.toByteData();
      image.dispose();
      return bytes!.buffer.asUint8List();
    }))!;
    final first = await look();
    for (var i = 0; i < 3; i++) {
      position.jumpTo(0);
      await tester.pump();
      expect(card, findsNothing);
      position.jumpTo(at);
      await tester.pump();
      expect(await look(), first);
    }
    expect(cardLayerBytes, 0);
    await tester.pump(const Duration(seconds: 9));
  });

  testWidgets('the owner\'s Cards page makes the rows on screen', (tester) async {
    _screen(tester, const Size(390, 844));
    await tester.pumpWidget(AppScope(state: _State(), child: const MaterialApp(home: CardCatalogScreen())));
    await tester.pump();
    await tester.pump();
    expect(_made.evaluate().length, lessThan(40));
    final list = find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).last;
    await tester.scrollUntilVisible(_card(_new.last.id), 400, scrollable: list, maxScrolls: 200);
    expect(_card(_new.last.id), findsOneWidget);
    expect(_made.evaluate().length, lessThan(40));
    await tester.pump(const Duration(seconds: 9));
  });
}
