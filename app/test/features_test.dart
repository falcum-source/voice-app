import 'package:destinova/api.dart';
import 'package:destinova/features.dart';
import 'package:destinova/main.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/feature_switches_view.dart';
import 'package:destinova/ui/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SwitchApi extends Api {
  _SwitchApi({required this.canManage}) : super('https://test.invalid');
  final bool canManage;
  String state = 'testers';
  bool stopped = false;
  final people = <Map<String, dynamic>>[];
  final changes = <String>[];

  Map<String, dynamic> get _list => {
    'canManage': canManage,
    'states': ['off', 'testers', 'everyone'],
    'features': [
      {
        'key': 'stop-new-testers',
        'name': 'Stop adding new testers',
        'description': 'Leave off until 0.1.41 is fully released.',
        'state': stopped ? 'everyone' : 'off',
      },
      {'key': 'new-thing', 'name': 'New thing', 'description': 'A test feature.', 'state': state, 'people': people},
    ],
  };

  @override
  Future<Map<String, dynamic>> featureSwitches() async => _list;
  @override
  Future<Map<String, dynamic>> stopNewTesters(bool stop) async {
    stopped = stop;
    return _list;
  }

  @override
  Future<Map<String, dynamic>> setFeatureState(String key, String state) async {
    changes.add('$key=$state');
    this.state = state;
    return _list;
  }

  @override
  Future<Map<String, dynamic>> addFeaturePerson(String key, String name) async {
    changes.add('$key+$name');
    people.add({'id': 'u1', 'username': '$name#0001'});
    return _list;
  }

  @override
  Future<void> refreshFeatures() async => Features.take(state == 'off' ? [] : ['new-thing']);
}

Future<_SwitchApi> _open(WidgetTester tester, {required bool canManage}) async {
  SharedPreferences.setMockInitialValues({});
  final api = _SwitchApi(canManage: canManage);
  final state = AppState(await SharedPreferences.getInstance(), api);
  tester.view.physicalSize = const Size(400, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    AppScope(
      state: state,
      child: MaterialApp(theme: buildTheme(), home: const FeatureSwitchesScreen()),
    ),
  );
  await tester.pumpAndSettle();
  return api;
}

void main() {
  tearDown(Features.clear);

  testWidgets('closing enrollment requires confirmation of the full release', (tester) async {
    final api = await _open(tester, canManage: true);
    await tester.tap(find.text('Stop adding new testers'));
    await tester.pumpAndSettle();
    expect(find.text('Is 0.1.41 fully released?'), findsOneWidget);
    expect(api.stopped, isFalse);
    await tester.tap(find.text('Confirm and stop'));
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value, isTrue);
  });

  test('a switch is on only when the server sends its key', () {
    expect(Features.on('new-thing'), isFalse);
    Features.take(['new-thing', 3, null]);
    expect(Features.on('new-thing'), isTrue);
    expect(Features.on('other-thing'), isFalse);
    expect(Features.keys.value, {'new-thing'});
  });

  test('an old server without the list, or signing out, turns everything off', () {
    Features.take(['new-thing']);
    Features.take(null);
    expect(Features.on('new-thing'), isFalse);
    Features.take(['new-thing']);
    Features.clear();
    expect(Features.keys.value, isEmpty);
  });

  test('listeners only hear real changes', () {
    var heard = 0;
    void listener() => heard++;
    Features.keys.addListener(listener);
    Features.take(['a', 'b']);
    Features.take(['b', 'a']);
    Features.take(['a']);
    Features.keys.removeListener(listener);
    expect(heard, 2);
  });

  testWidgets('the owner picks who gets a switch, and Everyone asks first', (tester) async {
    final api = await _open(tester, canManage: true);
    expect(find.text('New thing'), findsOneWidget);
    expect(find.text('Owner, admins and chosen people'), findsOneWidget);

    await tester.tap(find.text('Add people'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'ana');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Add'));
    await tester.pumpAndSettle();
    expect(find.text('ana#0001'), findsOneWidget);

    await tester.tap(find.text('Owner, admins and chosen people'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Everyone'));
    await tester.pumpAndSettle();
    expect(find.text('Turn on New thing for everyone?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(api.changes, ['new-thing+ana']);

    await tester.tap(find.text('Owner, admins and chosen people'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Everyone'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Turn on'));
    await tester.pumpAndSettle();
    expect(api.changes, ['new-thing+ana', 'new-thing=everyone']);
    expect(find.text('Everyone'), findsOneWidget);
    expect(Features.on('new-thing'), isTrue);
  });

  testWidgets('an admin who is not an owner only looks', (tester) async {
    final api = await _open(tester, canManage: false);
    expect(find.text('Add people'), findsNothing);
    expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).onChanged, isNull);
    expect(tester.widget<ListTile>(find.widgetWithText(ListTile, 'Owner, admins and chosen people')).onTap, isNull);
    expect(api.changes, isEmpty);
    await tester.pump(const Duration(seconds: 1)); // the app's own start-up timer
  });
}
