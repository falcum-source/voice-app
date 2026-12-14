import 'package:destinova/api.dart';
import 'package:destinova/main.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/stats_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _StatsApi extends Fake implements Api {
  @override
  Future<Map<String, dynamic>> adminStatsHistory(String range) async => {
    'label': 'last 7 days',
    'summary': {
      'now': {'onlinePeak': 15},
      'before': {'onlinePeak': 10},
    },
    'points': [],
  };
}

class _State extends Fake implements AppState {
  @override
  final api = _StatsApi();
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
      expect(find.text('Microsoft Store'), findsOneWidget);
      expect(find.text('3 · 2 last 30 days'), findsOneWidget);
      expect(find.text('Google Play'), findsOneWidget);
      expect(find.text('Not known yet (older app)'), findsOneWidget);
    });
  }
}
