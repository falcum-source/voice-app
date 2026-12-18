// Beta testers' free cards (beta_claims.dart, ui/beta_cards_view.dart; server/shop.mjs): the banner only for testers
// with the switch on, the page with beta-only, unreleased and out cards, and claiming one.
import 'package:destinova/beta_claims.dart';
import 'package:destinova/features.dart';
import 'package:destinova/main.dart' show AppScope;
import 'package:destinova/state.dart' show AppState;
import 'package:destinova/ui/beta_cards_view.dart';
import 'package:destinova/ui/card_styles.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _State extends Fake implements AppState {
  final claimed = <String>[];
  @override
  Future<void> loadShop() async {}

  @override
  Future<void> betaClaim(String style) async {
    claimed.add(style);
    final was = BetaClaims.now.value!;
    final betaOnly = was.betaOnly.contains(style);
    BetaClaims.take({
      'claims': was.claims,
      'left': betaOnly ? was.left : was.left - 1,
      'claimed': [...was.claimed, if (!betaOnly) style],
      'betaOnly': was.betaOnly,
      'owned': [...was.owned, if (betaOnly) style],
      'unreleased': [...was.unreleased],
      'claimable': [...was.claimable.where((id) => id != style)],
    });
  }
}

final _unreleased = upcomingCardBatches.values.first.first;
String _name(String id) => allCardStyles.firstWhere((s) => s.id == id).name;

Map<String, dynamic> _beta({int left = 7}) => {
  'claims': 10,
  'left': left,
  'claimed': ['gold'],
  'betaOnly': ['neon', 'not-in-this-app'],
  'owned': <String>[],
  'unreleased': [_unreleased.id],
  'claimable': [_unreleased.id, 'holo'],
};

Widget _app(AppState state, Widget home) => AppScope(
  state: state,
  child: MaterialApp(home: home),
);

void main() {
  tearDown(() {
    BetaClaims.clear();
    Features.clear();
  });

  test('takes the server\'s beta: nothing said is no free cards', () {
    BetaClaims.take(_beta());
    final b = BetaClaims.now.value!;
    expect((b.claims, b.left), (10, 7));
    expect(b.claimable, {_unreleased.id, 'holo'});
    expect(b.unreleased, {_unreleased.id});
    BetaClaims.take(null);
    expect(BetaClaims.now.value, isNull);
    BetaClaims.take({'left': 3});
    expect(BetaClaims.now.value, isNull);
  });

  testWidgets('the banner: only with the switch on and free cards from the server', (tester) async {
    await tester.pumpWidget(_app(_State(), const Scaffold(body: BetaCardsBanner())));
    expect(find.textContaining('Beta tester'), findsNothing);
    BetaClaims.take(_beta());
    await tester.pump();
    // The server said, but the switch isn't on for this app's person.
    expect(find.textContaining('Beta tester'), findsNothing);
    Features.take([betaClaimsFeature]);
    await tester.pump();
    expect(find.text('Beta tester: 7 of 10 free cards left'), findsOneWidget);
    BetaClaims.clear();
    await tester.pump();
    expect(find.textContaining('Beta tester'), findsNothing);
  });

  testWidgets('the page: beta-only cards free, unreleased and out cards with a free card each', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final state = _State();
    Features.take([betaClaimsFeature]);
    BetaClaims.take(_beta());
    await tester.pumpWidget(_app(state, const BetaCardsScreen()));
    await tester.pump();
    expect(find.text('7 of 10 free cards left'), findsOneWidget);
    expect(find.text('Beta testers only · free'), findsOneWidget);
    expect(find.text('Unreleased'), findsOneWidget);
    expect(find.text('Out now'), findsOneWidget);
    expect(find.text('Beta testers only'), findsOneWidget);
    // Gold was got with a free card; holo and the unreleased one can be claimed; neon is free.
    expect(find.text('Yours'), findsOneWidget);
    expect(find.text('Claim free'), findsNWidgets(3));

    // An unreleased card: one free card, after saying so.
    await tester.tap(find.text('Claim free').at(1));
    await tester.pumpAndSettle();
    expect(find.text('Use 1 of your 7 free cards on ${_name(_unreleased.id)}? It\'s yours for good.'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(state.claimed, isEmpty);
    await tester.tap(find.text('Claim free').at(1));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Claim'));
    await tester.pumpAndSettle();
    expect(state.claimed, [_unreleased.id]);
    expect(find.text('6 of 10 free cards left'), findsOneWidget);
    expect(find.text('Yours'), findsNWidgets(2));

    // A beta-only card: free.
    await tester.tap(find.text('Claim free').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('doesn\'t use one of your free cards'), findsOneWidget);
    await tester.tap(find.text('Claim'));
    await tester.pumpAndSettle();
    expect(state.claimed, [_unreleased.id, 'neon']);
    expect(find.text('6 of 10 free cards left'), findsOneWidget);

    // None left: nothing more to claim with them.
    BetaClaims.take(_beta(left: 0));
    await tester.pump();
    expect(find.text('None left'), findsNWidgets(2));
  });

  testWidgets('without free cards the page says so', (tester) async {
    await tester.pumpWidget(_app(_State(), const BetaCardsScreen()));
    await tester.pump();
    expect(find.text('Free cards are for Destinova\'s beta testers.'), findsOneWidget);
  });
}
