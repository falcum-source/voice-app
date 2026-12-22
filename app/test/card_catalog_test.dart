// The card registry (every style in the app, upcoming batches too), which styles the pickers show you, and the
// owner's Cards screen (Settings → Admin → Cards; server/card-catalog.mjs).
import 'package:destinova/api.dart';
import 'package:destinova/card_access.dart';
import 'package:destinova/main.dart' show AppScope;
import 'package:destinova/state.dart' show AppState;
import 'package:destinova/ui/beta_cards_view.dart' show CardOnMyProfile;
import 'package:destinova/ui/card_catalog_view.dart';
import 'package:destinova/ui/card_styles.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Api extends Fake implements Api {
  _Api(this.catalog, {this.owner = true});
  Map<String, dynamic> catalog;
  @override
  bool owner;
  final registered = <Map<String, dynamic>>[];
  final changes = <(String, Map<String, dynamic>)>[];

  @override
  Future<Map<String, dynamic>> registerCards(Map<String, dynamic> registry) async {
    registered.add(registry);
    return catalog;
  }

  @override
  Future<Map<String, dynamic>> cardCatalog() async => catalog;

  final worn = <String?>[];
  @override
  Future<ProfileLook> setCardStyle(String? style, {bool? keepBannerEffect}) async {
    worn.add(style);
    return ProfileLook(cardStyle: style);
  }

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
  User? get user => null;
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

  test('the pickers show what the owner made available; the owners and admins see everything', () {
    addTearDown(CardAccess.clear);
    expect(cardStyleShown('midnight'), isTrue);
    CardAccess.take({
      'all': false,
      'hidden': ['midnight'],
      'added': <String>[],
    });
    expect(CardAccess.now.value.known, isTrue);
    expect(cardStyleShown('midnight'), isFalse);
    expect(cardStyleShown('ocean'), isTrue);
    CardAccess.take({
      'all': true,
      'hidden': ['midnight'],
      'added': <String>[],
    });
    expect(cardStyleShown('midnight'), isTrue);
    // A style of a batch that isn't out: only once it's added (or for the owners).
    for (final batch in upcomingCardBatches.values) {
      for (final s in batch) {
        expect(cardStyleShown(s.id, const CardAccess(known: true)), isFalse);
        expect(cardStyleShown(s.id, CardAccess(known: true, added: {s.id})), isTrue);
        expect(cardStyleShown(s.id, const CardAccess(all: true, known: true)), isTrue);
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
    await tester.ensureVisible(find.text('Eclipse'));
    await tester.pump();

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

  // (Wrong only where the clocks change: run with TZ=Europe/Brussels.)
  for (final day in [DateTime(2027, 3, 28), DateTime(2027, 10, 31)]) {
    testWidgets('a card\'s last day is the whole day picked, also when the clocks change (${day.month})', (tester) async {
      final next = DateTime(day.year, day.month, day.day + 1);
      final api = _Api({
        'canManage': true,
        'now': DateTime(2026, 12, 20).millisecondsSinceEpoch,
        'statuses': ['hidden', 'free', 'paid', 'seasonal', 'off'],
        'prices': {'style': 99, 'bundle': 299, 'membership': 399},
        'styles': [
          {..._style('midnight', 'paid', price: 99), 'until': DateTime(day.year, day.month, 11).millisecondsSinceEpoch},
        ],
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
      await tester.tap(find.text('Midnight').last);
      await tester.pumpAndSettle();
      final until = find.byIcon(Icons.event_outlined).last;
      await tester.ensureVisible(until);
      await tester.pumpAndSettle();
      await tester.tap(until);
      await tester.pumpAndSettle();
      await tester.tap(find.text('${day.day}'));
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(DateTime.fromMillisecondsSinceEpoch(api.changes.last.$2['until'] as int), next);
      await tester.pump(const Duration(seconds: 8));
    });
  }

  testWidgets('private previews browse hidden cards or the filtered grid without saving', (tester) async {
    final api = _Api({
      'canManage': false,
      'styles': [
        _style('midnight', 'free'),
        _style('eclipse', 'hidden'),
        _style('unknown-card', 'hidden'),
        _style('ocean', 'hidden', batch: 'Waves'),
      ],
      'bundles': <Map<String, dynamic>>[],
    }, owner: false);
    await tester.pumpWidget(
      AppScope(
        state: _State(api),
        child: const MaterialApp(home: CardCatalogScreen()),
      ),
    );
    await tester.pump();
    await tester.pump();
    final preview = find.byType(CardOnMyProfile);
    String current() => tester.widget<CardOnMyProfile>(preview).style.id;
    Future<void> tap(Finder target) async {
      await tester.ensureVisible(target);
      await tester.pump();
      await tester.tap(target);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    expect(find.text('Hidden (3)'), findsOneWidget);
    await tap(find.text('Preview all hidden cards (2)'));
    expect(current(), 'eclipse');
    await tap(find.byTooltip('Next card'));
    expect(current(), 'ocean');
    final before = tester.element(preview);
    await tap(find.byTooltip('Replay animation'));
    expect(tester.element(preview), isNot(same(before)));
    expect(current(), 'ocean');
    await tester.fling(preview, const Offset(-160, 0), 800);
    await tester.pump();
    expect(current(), 'eclipse');
    await tap(find.byTooltip('Previous card'));
    expect(current(), 'ocean');
    await tap(find.byTooltip('Close'));

    await tester.enterText(find.byType(TextField), 'WAVES');
    await tester.pump();
    await tap(find.text('Preview'));
    expect(current(), 'ocean');
    expect(find.text('1 of 1'), findsOneWidget);
    await tap(find.byTooltip('Close'));
    expect(api.worn, isEmpty);
    expect(api.changes, isEmpty);
  });

  testWidgets('an admin sees every card, hidden ones too, but can\'t change anything', (tester) async {
    final api = _Api({
      'canManage': false,
      'now': DateTime(2026, 12, 20).millisecondsSinceEpoch,
      'prices': {'style': 99, 'bundle': 299},
      'styles': [_style('midnight', 'free'), _style('eclipse', 'hidden')],
      'bundles': <Map<String, dynamic>>[],
    }, owner: false);
    await tester.pumpWidget(
      AppScope(
        state: _State(api),
        child: const MaterialApp(home: CardCatalogScreen()),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(api.registered, isEmpty);
    expect(find.textContaining('Only the owner can change the cards'), findsOneWidget);
    await tester.ensureVisible(find.text('Eclipse'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Eclipse'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Save'), findsNothing);
    expect(find.text('Close'), findsOneWidget);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Paid'), warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('style_eclipse'), findsNothing);
    // Admins can still wear a hidden card, to try it on their own profile.
    await tester.tap(find.text('Use on my profile'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(api.worn, ['eclipse']);
    await tester.tap(find.text('Close'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(api.changes, isEmpty);
    await tester.pump(const Duration(seconds: 4));
  });
}
