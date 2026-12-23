// Something small that changes on its own (a countdown, a cursor, an icon): only that is laid out and painted again, not
// the page it's on.
import 'package:destinova/ui/home_screen.dart' show HomeScreen, RoomsPanel, openChannel;
import 'package:destinova/ui/motion.dart';
import 'package:destinova/ui/settings_screen.dart' show AppearanceSettings;
import 'package:destinova/ui/theme.dart' show Avatar;
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'home_server.dart';

/// What the next frame lays out and paints.
Future<({List<String> laid, int painted, List<String> texts})> nextFrame(WidgetTester tester) async {
  final laid = <String>[], texts = <String>[];
  var painted = 0;
  final print = debugPrint;
  debugPrint = (String? line, {int? wrapWidth}) {
    if (line != null && line.startsWith('Laying out')) laid.add(line);
  };
  debugPrintLayouts = debugProfilePaintsEnabled = true;
  debugOnProfilePaint = (object) {
    painted++;
    if (object is RenderParagraph) texts.add(object.text.toPlainText());
  };
  try {
    await tester.pump(const Duration(milliseconds: 16));
  } finally {
    debugPrintLayouts = debugProfilePaintsEnabled = false;
    debugOnProfilePaint = null;
    debugPrint = print;
  }
  return (laid: laid, painted: painted, texts: texts);
}

void main() {
  final all = TargetPlatformVariant({TargetPlatform.iOS, TargetPlatform.android, TargetPlatform.windows});

  testWidgets('one small thing in a chat or on a settings page', (tester) async {
    final phone = defaultTargetPlatform != TargetPlatform.windows;
    final server = HomeServer()..also['/api/channels/c0/read'] = () => <String, Object>{};
    await withHome(tester, server, size: phone ? const Size(400, 800) : const Size(1440, 900), (state) async {
      await frames(tester, 20);
      final home = tester.element(find.byType(HomeScreen));
      if (phone) openChannel(home, state, state.group!.channels.first);
      await frames(tester, 40);
      expect((await nextFrame(tester)).painted, 0, reason: 'nothing moves');
      Future<void> small(Finder text) async {
        tester.element(text).markNeedsBuild();
        final frame = await nextFrame(tester);
        expect(frame.painted, lessThan(10));
        expect(frame.laid, hasLength(lessThan(3)));
        expect(frame.laid.where((r) => r.contains('RenderFlex')), isEmpty, reason: 'the columns around it');
      }

      await small(find.text(server.newest));
      Navigator.of(home).push(MaterialPageRoute<void>(builder: (_) => const AppearanceSettings()));
      await frames(tester, 40);
      expect((await nextFrame(tester)).painted, 0, reason: 'nothing moves');
      await small(find.byType(Text).at(1));
    });
  }, variant: all);

  for (final manager in [false, true]) {
    testWidgets('the mouse going down the channels lights up one after the other${manager ? ' (who can move them)' : ''}',
        (tester) async {
      final server = HomeServer(channels: 30);
      if (manager) server.group['permissions'] = ['manage_channels'];
      await withHome(tester, server, size: const Size(1440, 900), (state) async {
        await frames(tester, 20);
        expect(find.descendant(of: find.byType(RoomsPanel), matching: find.byType(ReorderableListView)), manager ? findsWidgets : findsNothing);
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        addTearDown(mouse.removePointer);
        await frames(tester);
        Finder channel(int i) => find.descendant(of: find.byType(RoomsPanel), matching: find.text('channel$i'));
        for (final i in [3, 4, 5]) {
          await mouse.moveTo(tester.getCenter(channel(i)));
          var moving = 0;
          for (var frame = 0; frame < 12; frame++) {
            final channels = (await nextFrame(tester)).texts.where((text) => text.startsWith('channel'));
            expect(channels, everyElement(anyOf('channel$i', 'channel${i - 1}')), reason: 'frame $frame');
            if (channels.isNotEmpty) moving++;
          }
          expect(moving, greaterThan(1));
        }
      });
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  }

  testWidgets('a channel added above leaves the rows under it as they are', (tester) async {
    final server = HomeServer(channels: 3);
    (server.room('r1')['inVoice'] as List).add(<String, dynamic>{'id': 'u5', 'username': 'person5#1005'});
    await withHome(tester, server, size: const Size(1440, 900), (state) async {
      await frames(tester, 20);
      final person = find.descendant(
        of: find.byType(RoomsPanel),
        matching: find.byWidgetPredicate((w) => w is Avatar && w.name == 'person5#1005'),
      );
      final before = tester.element(person);
      server.change(() => (server.group['channels'] as List).add({...server.channel('c0'), 'id': 'new', 'name': 'the new one', 'position': -1}));
      await frames(tester, 20);
      expect(find.text('the new one'), findsOneWidget);
      expect(tester.element(person), same(before));
    });
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('something coming in is painted by itself', (tester) async {
    Widget page(int change) => MaterialApp(
      home: Column(
        children: [
          for (var i = 0; i < 40; i++) const SizedBox(height: 4, child: ColoredBox(color: Colors.red)),
          MotionIn(change: change, child: const Text('here')),
        ],
      ),
    );
    await tester.pumpWidget(page(0));
    await tester.pumpAndSettle();
    await tester.pumpWidget(page(1));
    await tester.pump();
    for (var i = 0; i < 10; i++) {
      expect((await nextFrame(tester)).painted, inInclusiveRange(1, 9));
    }
    await tester.pumpAndSettle();
    expect((await nextFrame(tester)).painted, 0);
  });
}
