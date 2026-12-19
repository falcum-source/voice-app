// Beta testers' free cards (beta_claims.dart, ui/beta_cards_view.dart; server/shop.mjs): the banner only for testers
// with the switch on, the page with beta-only, unreleased and out cards, and claiming one.
import 'dart:async';

import 'package:destinova/api.dart' show User;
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

  // Nobody signed in: a card is shown on a made-up profile.
  @override
  User? get user => null;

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
// The claim question shows the card on your profile, which keeps moving: wait for the dialog instead of for stillness.
Future<void> settle(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 400));
}

Finder _card(String id) => find.byWidgetPredicate((w) => w is CardStyleSample && w.style.id == id);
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
    await settle(tester);
    expect(find.text('Use 1 of your 7 free cards on ${_name(_unreleased.id)}? It\'s yours for good.'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await settle(tester);
    expect(state.claimed, isEmpty);
    await tester.tap(find.text('Claim free').at(1));
    await settle(tester);
    await tester.tap(find.text('Claim'));
    await settle(tester);
    expect(state.claimed, [_unreleased.id]);
    expect(find.text('6 of 10 free cards left'), findsOneWidget);
    expect(find.text('Yours'), findsNWidgets(2));

    // A beta-only card: free.
    await tester.tap(find.text('Claim free').first);
    await settle(tester);
    expect(find.textContaining('doesn\'t use one of your free cards'), findsOneWidget);
    await tester.tap(find.text('Claim'));
    await settle(tester);
    expect(state.claimed, [_unreleased.id, 'neon']);
    expect(find.text('6 of 10 free cards left'), findsOneWidget);

    // None left: nothing more to claim with them.
    BetaClaims.take(_beta(left: 0));
    await tester.pump();
    expect(find.text('None left'), findsNWidgets(2));
  });

  testWidgets('tapping a card shows it on your profile first, with a button to claim it', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final state = _State();
    Features.take([betaClaimsFeature]);
    BetaClaims.take(_beta());
    await tester.pumpWidget(_app(state, const BetaCardsScreen()));
    await tester.pump();
    final wait = const Duration(milliseconds: 400);
    expect(find.byType(CardOnMyProfile), findsNothing);
    // Holo, one they can claim: its picture opens it on the profile.
    await tester.tap(_card('holo'));
    await tester.pump(wait);
    expect(find.byType(CardOnMyProfile), findsOneWidget);
    expect(find.text('Your name'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pump(wait);
    await tester.pump(wait);
    expect(find.byType(CardOnMyProfile), findsNothing);
    expect(state.claimed, isEmpty);
    // "Claim free" there goes on to the usual question (which shows the card too).
    await tester.tap(_card('holo'));
    await tester.pump(wait);
    await tester.tap(find.text('Claim free').last);
    await tester.pump(wait);
    await tester.pump(wait);
    expect(find.text('Use 1 of your 7 free cards on ${_name('holo')}? It\'s yours for good.'), findsOneWidget);
    expect(find.byType(CardOnMyProfile), findsOneWidget);
    await tester.tap(find.text('Claim'));
    await tester.pump(wait);
    await tester.pump(wait);
    expect(state.claimed, ['holo']);
    // Gold is theirs already: it can be looked at, with nothing to claim.
    await tester.tap(_card('gold'));
    await tester.pump(wait);
    expect(find.byType(CardOnMyProfile), findsOneWidget);
    expect(find.descendant(of: find.byType(AlertDialog), matching: find.text('Claim free')), findsNothing);
  });

  testWidgets('the thank-you popup: says how many free cards and opens the page with every card', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late BuildContext page;
    final home = Builder(
      builder: (context) {
        page = context;
        return const Scaffold(body: SizedBox());
      },
    );
    await tester.pumpWidget(_app(_State(), home));
    final wait = const Duration(milliseconds: 400);
    // Not a tester with free cards: nothing shows.
    unawaited(showBetaThanks(page));
    await tester.pump(wait);
    expect(find.text('Thanks for testing Destinova'), findsNothing);

    Features.take([betaClaimsFeature]);
    BetaClaims.take(_beta(left: 10));
    unawaited(showBetaThanks(page));
    await tester.pump(wait);
    expect(find.text('Thanks for testing Destinova'), findsOneWidget);
    expect(find.textContaining('10 free cards are yours'), findsOneWidget);
    await tester.tap(find.text('Later'));
    await tester.pump(wait);
    await tester.pump(wait);
    expect(find.byType(BetaCardsScreen), findsNothing);

    unawaited(showBetaThanks(page));
    await tester.pump(wait);
    await tester.tap(find.text('See all the cards'));
    await tester.pump(wait);
    await tester.pump(wait);
    expect(find.byType(BetaCardsScreen), findsOneWidget);
    expect(find.text('Unreleased'), findsOneWidget);
  });

  testWidgets('without free cards the page says so', (tester) async {
    await tester.pumpWidget(_app(_State(), const BetaCardsScreen()));
    await tester.pump();
    expect(find.text('Free cards are for Destinova\'s beta testers.'), findsOneWidget);
  });
}
