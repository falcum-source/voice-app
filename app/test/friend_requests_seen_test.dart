import 'package:destinova/api.dart';
import 'package:destinova/l10n/language.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/friends_view.dart' show FriendsScreen;
import 'package:destinova/ui/theme.dart' show buildTheme;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _LinkApi extends Api {
  _LinkApi() : super('http://localhost:1');

  @override
  Future<String> friendLinkCode({bool fresh = false}) async => fresh ? throw ApiException.unreachable() : 'OldCode';
}

void main() {
  Future<AppState> start(WidgetTester tester, [Map<String, Object> saved = const {}, Api? api]) async {
    for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/audioRoutes', 'destinova/desktop']) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        MethodChannel(name),
        (call) async => call.method == 'getSources' ? <String, Object>{'sources': <Object>[]} : null,
      );
    }
    SharedPreferences.setMockInitialValues(saved);
    final state = AppState(await SharedPreferences.getInstance(), api ?? Api('http://localhost:1'));
    return state;
  }

  final ann = User('a', 'Ann#0001'), bob = User('b', 'Bob#0002');

  testWidgets('the Home button stops counting a friend request once the Friends page has shown it', (tester) async {
    final state = await start(tester);
    var told = 0;
    state.addListener(() => told++);
    state.friends = Friends([], [ann], []);
    expect(state.newFriendRequests, 1);

    state.friendsShown(true);
    expect(state.newFriendRequests, 0);
    expect(state.friends.incoming, hasLength(1), reason: 'the Friends row still counts it');
    await tester.pump();
    expect(told, 1, reason: 'the Home button is drawn again without its number');

    // One that comes in while the page is open is in sight too.
    state.friends = Friends([], [ann, bob], []);
    expect(state.newFriendRequests, 0);
    state.friendsShown(false);

    expect(state.prefs.getStringList('friendRequestsSeen'), ['a', 'b']);
    await tester.pump(const Duration(seconds: 1)); // (the voice side's start-up timer)
    state.dispose();
  });

  testWidgets('a request that comes in away from the Friends page counts, and one answered is forgotten', (tester) async {
    final state = await start(tester);
    state.friends = Friends([], [ann], []);
    state.friendsShown(true);
    state.friendsShown(false);
    await tester.pump();

    state.friends = Friends([], [ann, bob], []);
    expect(state.newFriendRequests, 1);

    // Ann's is declined; she asks again later: new again.
    state.friends = Friends([], [bob], []);
    state.friends = Friends([], [ann, bob], []);
    expect(state.newFriendRequests, 2);
    await tester.pump(const Duration(seconds: 1)); // (the voice side's start-up timer)
    state.dispose();
  });

  testWidgets('a new friend link that could not be made says so: the old one still works', (tester) async {
    final state = await start(tester, const {}, _LinkApi())..user = User('me', 'Me#0003');
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLanguage.names.keys,
        home: FriendsScreen(state),
      ),
    );
    await tester.tap(find.text(tester.element(find.byType(FriendsScreen)).l10n.friendLink));
    await tester.pumpAndSettle();
    expect(find.textContaining('OldCode'), findsOneWidget);
    await tester.tap(find.text('New link (old one stops working)'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('OldCode'), findsOneWidget);
    expect(find.textContaining('Can’t reach the server'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpWidget(const SizedBox.shrink());
    state.dispose();
  });
}
