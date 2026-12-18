// The card registry (every style in the app, upcoming batches too), which styles the pickers show you, and the
// owner's Cards screen (Settings → Admin → Cards; server/card-catalog.mjs).
import 'package:destinova/api.dart';
import 'package:destinova/card_access.dart';
import 'package:destinova/main.dart' show AppScope;
import 'package:destinova/state.dart' show AppState;
import 'package:destinova/ui/card_catalog_view.dart';
import 'package:destinova/ui/card_styles.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Api extends Fake implements Api {
  _Api(this.catalog);
  Map<String, dynamic> catalog;
  final registered = <Map<String, dynamic>>[];
  final changes = <(String, Map<String, dynamic>)>[];

  @override
  Future<Map<String, dynamic>> registerCards(Map<String, dynamic> registry) async {
    registered.add(registry);
    return catalog;
  }

  @override
  Future<Map<String, dynamic>> cardCatalog() async => catalog;

  @override
  Future<Map<String, dynamic>> setCard(String id, Map<String, dynamic> change) async {
    changes.add((id, change));
    final styles = [
      for (final s in catalog['styles'] as List)
        (s as Map<String, dynamic>)['id'] == id ? {...s, ...change, 'price': change['price'] ?? s['price']} : s,
    ];
    return catalog = {...catalog, 'styles': styles};
  }
}

class _State extends Fake implements AppState {
  _State(this.api);
  @override
  final Api api;
  @override
  Future<void> loadShop() async {}
}

Map<String, dynamic> _style(String id, String status, {int? price, String? batch}) => {
  'id': id,
  'status': status,
  'price': price,
  'from': null,
  'until': null,
  'seasonName': null,
  'batch': batch,
  'decor': null,
  'bundles': <String>[],
  'owners': 0,
  'apple': status == 'paid' ? 'style_${id.replaceAll('-', '_')}' : null,
  'forSale': status == 'paid',
  'claimable': false,
};

void main() {
  test('every style in the app has its own id the server takes', () {
    final ids = [for (final s in allCardStyles) s.id];
    expect(ids.toSet().length, ids.length);
    for (final id in ids) {
      expect(RegExp(r'^[a-z0-9][a-z0-9-]{0,47}$').hasMatch(id), isTrue, reason: id);
    }
    for (final batch in upcomingCardBatches.keys) {
      expect(RegExp(r'^[A-Za-z0-9][A-Za-z0-9 _-]{0,39}$').hasMatch(batch), isTrue, reason: batch);
    }
    final registry = cardRegistry();
    expect((registry['styles'] as List).length, allCardStyles.length);
    final storm = (registry['styles'] as List).cast<Map<String, dynamic>>().firstWhere((s) => s['id'] == 'storm');
    expect(storm, {'id': 'storm', 'batch': null, 'decor': 'lightning'});
    expect(registry['effects'], contains('snow'));
    expect(registry['effects'], isNot(contains('none')));
  });

  test('the pickers show what the owner made available; the owners see everything', () {
    addTearDown(CardAccess.clear);
    expect(cardStyleShown('midnight'), isTrue);
    CardAccess.take({
      'owner': false,
      'hidden': ['midnight'],
      'added': <String>[],
    });
    expect(CardAccess.now.value.known, isTrue);
    expect(cardStyleShown('midnight'), isFalse);
    expect(cardStyleShown('ocean'), isTrue);
    CardAccess.take({
      'owner': true,
      'hidden': ['midnight'],
      'added': <String>[],
    });
    expect(cardStyleShown('midnight'), isTrue);
    // A style of a batch that isn't out: only once it's added (or for the owners).
    for (final batch in upcomingCardBatches.values) {
      for (final s in batch) {
        expect(cardStyleShown(s.id, const CardAccess(known: true)), isFalse);
        expect(cardStyleShown(s.id, CardAccess(known: true, added: {s.id})), isTrue);
        expect(cardStyleShown(s.id, const CardAccess(owner: true, known: true)), isTrue);
      }
    }
  });

  testWidgets('the owner\'s Cards screen: sends the app\'s styles, filters, and makes a card paid', (tester) async {
    final api = _Api({
      'canManage': true,
      'now': DateTime(2026, 12, 20).millisecondsSinceEpoch,
      'statuses': ['hidden', 'free', 'paid', 'seasonal', 'off'],
      'prices': {'style': 99, 'bundle': 299, 'membership': 399},
      'styles': [_style('midnight', 'free'), _style('holo', 'paid', price: 99), _style('eclipse', 'hidden')],
      'bundles': <Map<String, dynamic>>[],
    });
    await tester.pumpWidget(
      AppScope(
        state: _State(api),
        child: const MaterialApp(home: CardCatalogScreen()),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(api.registered, hasLength(1));
    expect(find.text('Hidden (1)'), findsOneWidget);
    expect(find.text('€0.99'), findsOneWidget);

    await tester.tap(find.text('Hidden (1)'));
    await tester.pump();
    expect(find.text('Midnight'), findsNothing);

    await tester.tap(find.text('Eclipse'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.widgetWithText(ChoiceChip, 'Paid'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('style_eclipse'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Price in euro'), '1,49');
    await tester.tap(find.text('Save'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(api.changes.single.$1, 'eclipse');
    expect(api.changes.single.$2, {'status': 'paid', 'price': 149, 'from': null, 'until': null});
    await tester.pump(const Duration(seconds: 4));
  });
}
