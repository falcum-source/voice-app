// Settings → Admins: the switch that launches the shop for everyone. It shows where it stands, asks before it
// launches, and can't be turned off from the app while SHOP_EVERYONE=1 is set on the server.
import 'package:destinova/api.dart';
import 'package:destinova/main.dart' show AppScope;
import 'package:destinova/state.dart' show AppState;
import 'package:destinova/ui/admins_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Api extends Fake implements Api {
  _Api(this.launch);
  Map<String, dynamic> launch;
  final sent = <bool>[];
  bool failing = false;

  @override
  Future<Map<String, dynamic>> siteAdmins() async => failing
      ? throw ApiException(0, 'Couldn’t reach the server.')
      : {
          'canManage': true,
          'owners': <String>['boss'],
          'admins': [],
          'testers': [],
        };
  @override
  Future<Map<String, dynamic>> givenMemberships() async => {
    'days': [30],
    'members': [],
  };
  @override
  Future<Map<String, dynamic>> shopLaunch() async => launch;
  @override
  Future<Map<String, dynamic>> setShopLaunch(bool on) async {
    sent.add(on);
    return launch = {...launch, 'on': on, 'at': on ? DateTime(2027, 2, 1).millisecondsSinceEpoch : null, 'by': 'boss'};
  }
}

class _State extends Fake implements AppState {
  _State(this.api);
  @override
  final Api api;
}

Future<void> _show(WidgetTester tester, _Api api) async {
  await tester.pumpWidget(
    AppScope(
      state: _State(api),
      child: const MaterialApp(home: AdminsScreen()),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('off by default; launching asks first, then shows when', (tester) async {
    final api = _Api({'on': false, 'at': null, 'by': null, 'env': false, 'enabled': true, 'testers': 42, 'styles': 22});
    await _show(tester, api);
    expect(find.text('Launch the shop for everyone'), findsOneWidget);
    expect(find.textContaining('Not launched'), findsOneWidget);
    expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value, false);

    // Cancelled: nothing is sent.
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    expect(find.text('Launch the shop for everyone?'), findsOneWidget);
    expect(find.textContaining('42 tester accounts keep every style'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(api.sent, isEmpty);

    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Launch'));
    await tester.pumpAndSettle();
    expect(api.sent, [true]);
    expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value, true);
    expect(find.textContaining('Launched on 1 Feb 2027 by boss'), findsOneWidget);
  });

  testWidgets('a refresh that fails says so and keeps the page', (tester) async {
    final api = _Api({'on': false, 'at': null, 'by': null, 'env': false, 'enabled': true, 'testers': 42, 'styles': 22});
    await _show(tester, api);
    api.failing = true;
    await tester.fling(find.text('boss'), const Offset(0, 400), 1000);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('boss'), findsOneWidget);
    expect(find.text('Couldn’t reach the server.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 8));
  });

  testWidgets('launched with SHOP_EVERYONE=1: on, and locked', (tester) async {
    final api = _Api({
      'on': true,
      'at': DateTime(2027, 2, 1).millisecondsSinceEpoch,
      'by': null,
      'env': true,
      'enabled': true,
    });
    await _show(tester, api);
    final tile = tester.widget<SwitchListTile>(find.byType(SwitchListTile));
    expect(tile.value, true);
    expect(tile.onChanged, isNull);
    expect(find.textContaining('SHOP_EVERYONE=1'), findsOneWidget);
  });
}
