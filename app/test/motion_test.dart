import 'package:destinova/ui/motion.dart';
import 'package:destinova/ui/swipe_back.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets(
    'a channel switch drops old rows immediately and live updates keep the new entrance',
    (tester) async {
      var builds = 0;
      Widget history(String id, {bool still = false}) => MediaQuery(
        data: MediaQueryData(disableAnimations: still),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: PanelEntrance(
            key: ValueKey(id),
            history: true,
            child: Builder(
              builder: (_) {
                builds++;
                return Text(id);
              },
            ),
          ),
        ),
      );
      double opacity() => tester.widget<Opacity>(find.byType(Opacity)).opacity;
      await tester.pumpWidget(history('first'));
      final start = opacity();
      await tester.pump(const Duration(milliseconds: 45));
      final halfway = opacity();
      expect(halfway, greaterThan(start));
      expect(builds, 1);
      await tester.pumpWidget(history('first'));
      expect(opacity(), halfway);
      await tester.pumpWidget(history('second'));
      expect(find.text('first'), findsNothing);
      expect(opacity(), start);
      await tester.pumpWidget(history('third', still: true));
      expect(find.text('second'), findsNothing);
      expect(opacity(), 1);
      await tester.pumpAndSettle();
    },
  );

  testWidgets('quick loads skip the spinner, slow loads show it', (
    tester,
  ) async {
    await tester.pumpWidget(const ChannelLoading());
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.byType(CircularProgressIndicator), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 160));
    await tester.pumpWidget(const MaterialApp(home: ChannelLoading()));
    await tester.pump(const Duration(milliseconds: 160));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  for (final still in [false, true]) {
    testWidgets(
      'menus return a selection and sheets dismiss with reduced motion $still',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: still),
              child: child!,
            ),
            home: const Scaffold(body: Text('home')),
          ),
        );
        final context = tester.element(find.text('home'));
        expect(popupMotion(context).duration == Duration.zero, still);
        expect(sheetMotion(context).duration == Duration.zero, still);
        final result = showMenu<String>(
          context: context,
          popUpAnimationStyle: popupMotion(context),
          position: const RelativeRect.fromLTRB(50, 50, 500, 500),
          items: const [PopupMenuItem(value: 'a', child: Text('Choose'))],
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Choose'));
        await tester.pumpAndSettle();
        expect(await result, 'a');
        final sheet = showModalBottomSheet<void>(
          context: context,
          sheetAnimationStyle: sheetMotion(context),
          builder: (_) => const SizedBox(height: 180, child: Text('Options')),
        );
        await tester.pumpAndSettle();
        await tester.drag(find.text('Options'), const Offset(0, 220));
        await tester.pumpAndSettle();
        expect(find.text('Options'), findsNothing);
        await sheet;
      },
    );
  }

  testWidgets('phone chat follows a swipe, cancels and can be reopened', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: Text('home'))),
    );
    final context = tester.element(find.text('home'));
    void open() => Navigator.of(context).push(
      SwipeBackRoute<void>(builder: (_) => const Scaffold(body: Text('chat'))),
    );
    open();
    await tester.pumpAndSettle();
    expect(find.text('chat'), findsOneWidget);
    await tester.timedDragFrom(
      const Offset(40, 200),
      const Offset(125, 0),
      const Duration(milliseconds: 500),
    );
    await tester.pumpAndSettle();
    expect(find.text('chat'), findsOneWidget);
    await tester.flingFrom(const Offset(40, 200), const Offset(520, 0), 1400);
    await tester.pumpAndSettle();
    expect(find.text('chat'), findsNothing);
    open();
    await tester.pumpAndSettle();
    expect(find.text('chat'), findsOneWidget);
  });

  testWidgets('a chat taken away in the middle of a swipe back leaves the page under it usable', (tester) async {
    for (final settling in [false, true]) {
      await tester.pumpWidget(MaterialApp(key: UniqueKey(), home: const Scaffold(body: Text('home'))));
      final nav = Navigator.of(tester.element(find.text('home')));
      final route = SwipeBackRoute<void>(builder: (_) => const Scaffold(body: Text('chat')));
      nav.push(route);
      await tester.pumpAndSettle();
      final finger = await tester.startGesture(const Offset(40, 200));
      await finger.moveBy(const Offset(40, 0));
      await finger.moveBy(const Offset(60, 0));
      await tester.pump();
      expect(nav.userGestureInProgress, isTrue);
      if (settling) {
        await finger.up();
        await tester.pump(const Duration(milliseconds: 20));
        expect(nav.userGestureInProgress, isTrue);
      }
      // As when the window is made wide, the server is left or a notification opens another chat.
      nav.removeRoute(route);
      await tester.pumpAndSettle();
      if (!settling) await finger.up();
      await tester.pumpAndSettle();
      expect(find.text('chat'), findsNothing);
      expect(nav.userGestureInProgress, isFalse, reason: settling ? 'let go' : 'finger still down');
    }
  });

  testWidgets('letting go of a swipe back closes only its own chat, not a page that opened over it', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: Text('home'))));
    final nav = Navigator.of(tester.element(find.text('home')));
    Future<TestGesture> swipe() async {
      nav.push(SwipeBackRoute<void>(builder: (_) => const Scaffold(body: Text('chat'))));
      await tester.pumpAndSettle();
      final finger = await tester.startGesture(const Offset(40, 200));
      await finger.moveBy(const Offset(40, 0));
      await finger.moveBy(const Offset(500, 0));
      await tester.pump();
      expect(nav.userGestureInProgress, isTrue);
      return finger;
    }

    var finger = await swipe();
    nav.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('call'))));
    await tester.pump(const Duration(milliseconds: 20));
    await finger.up();
    await tester.pumpAndSettle();
    expect(find.text('call'), findsOneWidget);
    expect(nav.userGestureInProgress, isFalse);
    nav.pop();
    await tester.pumpAndSettle();
    expect(find.text('chat'), findsOneWidget);
    nav.pop();
    await tester.pumpAndSettle();

    finger = await swipe();
    nav.popUntil((route) => route.isFirst); // a notification opens another chat
    await tester.pump(const Duration(milliseconds: 20));
    await finger.up();
    await tester.pumpAndSettle();
    expect(find.text('home'), findsOneWidget);
    expect(nav.userGestureInProgress, isFalse);
  });
}
