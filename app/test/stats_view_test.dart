import 'package:destinova/api.dart';
import 'package:destinova/main.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/earnings_view.dart';
import 'package:destinova/ui/growth_view.dart';
import 'package:destinova/ui/stats_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _StatsApi extends Fake implements Api {
  _StatsApi({this.owner = false});

  // What everyone paid together, in cents, and how many they were.
  (int, int) paid = (123456, 40);

  @override
  bool owner;

  @override
  Future<Map<String, dynamic>> adminEarnings() async {
    Map<String, dynamic> f(int gross, int net, int sales) => {
      'sales': sales,
      'gross': gross,
      'fees': 30,
      'vat': 17,
      'net': net,
      'refunds': 0,
      'refunded': 0,
      'buyers': sales,
    };
    return {
      'currency': 'EUR',
      'today': f(99, 60, 1),
      'week': f(398, 300, 2),
      'month': f(398, 300, 2),
      'thisMonth': f(398, 300, 2),
      'all': {...f(paid.$1, 100000, paid.$2), 'refunds': 1, 'refunded': 399},
      'months': [
        {'key': '2026-12', ...f(398, 300, 2)},
      ],
      'bySource': [
        {'key': 'apple', 'label': 'Apple', ...f(299, 254, 1)},
      ],
      'byKind': [
        {'key': 'bundle', ...f(299, 254, 1)},
      ],
      'byItem': [
        {'key': 'bundle:glow', ...f(299, 254, 1)},
      ],
      'perDay': [
        for (var i = 0; i < 30; i++)
          {'day': '2026-11-${(i + 1).toString().padLeft(2, '0')}', 'gross': i * 10, 'net': i, 'sales': 1},
      ],
      'latest': [
        {
          'source': 'paypal',
          'kind': 'style',
          'item': 'royal-flush',
          'amount': 99,
          'currency': 'EUR',
          'at': 0,
          'refunded': true,
          'estimated': false,
        },
      ],
      'otherCurrencies': 0,
      'estimated': 0,
      'fees': ['Apple (15%)'],
      'webVat': 0.21,
      'members': {'apple': 2, 'paypal': 1, 'gift': 4},
      'supporters': 7,
      'shopLaunchedAt': null,
    };
  }

  bool failing = false;

  @override
  Future<Map<String, dynamic>> adminStatsHistory(String range) async => failing
      ? throw ApiException(0, 'Couldn’t reach the server.')
      : {
    'label': 'last 7 days',
    'summary': {
      'now': {'onlinePeak': 15},
      'before': {'onlinePeak': 10},
    },
    'points': [],
  };
}

class _State extends Fake implements AppState {
  _State({bool owner = false}) : api = _StatsApi(owner: owner);

  @override
  final _StatsApi api;
}

void main() {
  for (final width in [288.0, 720.0]) {
    testWidgets('Statistics sections and warnings at width $width', (tester) async {
      final stats = <String, dynamic>{
        'users': {'total': 12345, 'today': 1, 'week': 5, 'month': 12, 'suspended': 0, 'unverified': 2},
        'active': {'day': 10, 'week': 12, 'month': 15},
        'messages': {'today': 21, 'total': 12000},
        'online': 7,
        'servers': 3,
        'groupChats': 6,
        'dms': 12,
        'signupsTodayByPlatform': {'windows': 0, 'android': 0, 'ios': 0, 'browser': 1, 'unknown': 0},
        'signupsPerDay': [
          {'day': '2026-12-01', 'count': 1},
        ],
        'newest': [],
        'apps': {
          'windows': {
            'total': 9,
            'month': 4,
            'from': {
              'microsoft': {'total': 3, 'month': 2},
              'none': {'total': 5, 'month': 2},
              'unknown': {'total': 1, 'month': 0},
            },
          },
          'android': {
            'total': 2,
            'month': 1,
            'from': {
              'none': {'total': 2, 'month': 1},
            },
          },
        },
        'machine': {
          'warnings': ['Memory is almost full'],
          'cpu': 15,
          'cores': 4,
          'memory': {'used': 95, 'total': 100},
          'uptime': 3600,
          'serverUptime': 60,
        },
      };
      await tester.pumpWidget(
        MaterialApp(
          home: AppScope(
            state: _State(),
            child: Scaffold(
              body: SingleChildScrollView(
                child: SizedBox(
                  width: width,
                  child: StatsDashboard(stats: stats),
                ),
              ),
            ),
          ),
        ),
      );
      expect(find.text('Right now'), findsOneWidget);
      expect(find.text('—'), findsNWidgets(2));
      expect(find.text('Resources'), findsNothing);
      await tester.tap(find.text('Memory is almost full'));
      await tester.pumpAndSettle();
      expect(find.text('95%'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNWidgets(2));
      await tester.tap(find.text('Growth'));
      await tester.pumpAndSettle();
      expect(find.text('+50%'), findsOneWidget);
      expect(find.text('Memory is almost full'), findsOneWidget);
      await tester.tap(find.text('Overview'));
      await tester.pumpAndSettle();
      expect(find.text('Registered'), findsOneWidget);
      expect(find.text('Sign-ups today by app (UTC)'), findsOneWidget);
      expect(find.text('Browser'), findsOneWidget);
      expect(find.text('App unknown'), findsNothing);
      expect(find.text('Microsoft Store'), findsOneWidget);
      expect(find.text('3 · 2 last 30 days'), findsOneWidget);
      expect(find.text('Google Play'), findsOneWidget);
      expect(find.text('Not known yet (older app)'), findsOneWidget);
    });
  }

  testWidgets('Earnings: only the owners see the tab, with totals, places, items and the newest sales', (tester) async {
    final stats = <String, dynamic>{
      'users': {'total': 1, 'today': 0, 'week': 0, 'month': 0, 'suspended': 0, 'unverified': 0},
      'active': {'day': 0, 'week': 0, 'month': 0},
      'messages': {'today': 0, 'total': 0},
      'online': 0,
      'servers': 0,
      'groupChats': 0,
      'dms': 0,
      'signupsPerDay': [],
      'newest': [],
    };
    Widget page(bool owner) => MaterialApp(
      home: AppScope(
        state: _State(owner: owner),
        child: Scaffold(
          body: SingleChildScrollView(child: StatsDashboard(stats: stats)),
        ),
      ),
    );
    await tester.pumpWidget(page(false));
    expect(find.text('Earnings'), findsNothing);
    await tester.pumpWidget(page(true));
    await tester.tap(find.text('Earnings'));
    await tester.pumpAndSettle();
    expect(find.text('€1.234,56'), findsWidgets);
    expect(find.text('App Store'), findsOneWidget);
    expect(find.text('Glow pack'), findsOneWidget);
    expect(find.text('Royal Flush card'), findsOneWidget);
    expect(find.text('Paid Streamer plans'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
    expect(find.text('Streamer gifts'), findsOneWidget);
    expect(find.text('4'), findsOneWidget);
    expect(find.text('Paying Supporters now'), findsOneWidget);
    expect(find.text('7'), findsOneWidget);
  });

  testWidgets("the owners' four tabs keep their words whole on a narrow phone", (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(336, 740);
    addTearDown(tester.view.reset);
    final stats = <String, dynamic>{
      'users': {'total': 1, 'today': 0, 'week': 0, 'month': 0, 'suspended': 0, 'unverified': 0},
      'active': {'day': 0, 'week': 0, 'month': 0},
      'messages': {'today': 0, 'total': 0},
      'online': 0,
      'servers': 0,
      'groupChats': 0,
      'dms': 0,
      'signupsPerDay': [],
      'newest': [],
    };
    await tester.pumpWidget(
      MaterialApp(
        home: AppScope(
          state: _State(owner: true),
          child: Scaffold(
            body: SingleChildScrollView(child: StatsDashboard(stats: stats)),
          ),
        ),
      ),
    );
    for (final tab in ['Overview', 'Growth', 'Earnings', 'Server']) {
      expect(tester.renderObject<RenderBox>(find.text(tab)).size.height, lessThan(30), reason: '$tab is on one line');
    }
  });

  testWidgets('Earnings: the average per buyer is rounded to the nearest cent', (tester) async {
    final state = _State(owner: true)..api.paid = (599, 3);
    await tester.pumpWidget(
      MaterialApp(
        home: AppScope(
          state: state,
          child: const Scaffold(body: SingleChildScrollView(child: EarningsSection())),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('€5,99'), findsWidgets);
    expect(find.text('€2,00'), findsOneWidget);
  });

  testWidgets('Growth: a period that can’t be loaded says so above the one still shown', (tester) async {
    final state = _State();
    await tester.pumpWidget(
      MaterialApp(
        home: AppScope(
          state: state,
          child: const Scaffold(body: SingleChildScrollView(child: GrowthSection())),
        ),
      ),
    );
    await tester.pumpAndSettle();
    state.api.failing = true;
    await tester.tap(find.byType(ChoiceChip).last);
    await tester.pumpAndSettle();
    expect(find.text('+50%'), findsOneWidget);
    expect(find.text('Couldn’t reach the server.'), findsOneWidget);
  });
}
