import 'package:destinova/api.dart';
import 'package:destinova/state.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  Future<AppState> start(WidgetTester tester, [Map<String, Object> saved = const {}]) async {
    for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/audioRoutes', 'destinova/desktop']) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        MethodChannel(name),
        (call) async => call.method == 'getSources' ? <String, Object>{'sources': <Object>[]} : null,
      );
    }
    SharedPreferences.setMockInitialValues(saved);
    final state = AppState(await SharedPreferences.getInstance(), Api('http://localhost:1'));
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
}
