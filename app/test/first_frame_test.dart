// The wait between a tap and the first moving picture on a phone: what the first frame of a page is made of.
import 'package:destinova/ui/chat_view.dart' show ChatScreen;
import 'package:destinova/ui/home_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'home_server.dart';

const _phone = Size(400, 800);

void main() {
  final phones = TargetPlatformVariant({TargetPlatform.iOS, TargetPlatform.android});

  BuildContext home(WidgetTester tester) => tester.element(find.byType(HomeScreen, skipOffstage: false));

  /// A refresh of a 120 Hz screen.
  Future<void> refresh(WidgetTester tester) => tester.pump(const Duration(microseconds: 8334));

  HomeServer server() => HomeServer(channels: 8)
    ..also['/api/channels/c0/read'] = () => <String, Object>{};

  testWidgets('a page is on its way from its very first frame', (tester) async {
    await withHome(tester, server(), size: _phone, whole: true, (state) async {
      await frames(tester, 40);
      double left() => tester.getTopLeft(find.byType(ChatScreen)).dx;
      openChannel(home(tester), state, state.group!.channels.first);
      await refresh(tester);
      // (these finders leave out what is built out of sight)
      expect(find.byType(ChatScreen), findsOneWidget);
      expect(left(), _phone.width, reason: 'where its slide begins');
      final at = <double>[];
      for (var i = 0; i < 4; i++) {
        await refresh(tester);
        at.add(left());
      }
      expect(at.first, lessThan(_phone.width), reason: 'the second frame moves it');
      expect([for (var i = 1; i < at.length; i++) at[i - 1] - at[i]], everyElement(greaterThan(1)));
      await frames(tester, 20);
      Navigator.of(home(tester)).pop();
      await frames(tester, 20);
      expect(find.byType(ChatScreen), findsNothing);
      expect(find.byType(HomeScreen), findsOneWidget);
    });
  }, variant: phones);
}
