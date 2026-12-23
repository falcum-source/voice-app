// A dot for what's new in a channel of the open server: there as soon as something is, once however much there is, gone
// when you've read it, and back for whatever comes after.
import 'package:destinova/state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show FontWeight, Size, Text;

import 'home_server.dart';

void main() {
  for (final (name, size) in const [('a wide window', Size(1440, 900)), ('a phone', Size(400, 850))]) {
    testWidgets('$name: a channel keeps one dot until it is read, and gets it back for something new', (tester) async {
      final server = HomeServer();
      server.also['/api/groups/other'] = () => {
        'group': {...server.group, 'id': 'other', 'name': 'Other', 'channels': <Json>[
          {'id': 'x', 'name': 'elsewhere', 'kind': 'text', 'position': 0, 'unread': 0, 'mentions': 0, 'canSend': true},
        ]},
        'mark': 'other',
      };
      await withHome(tester, server, size: size, (AppState state) async {
        final row = find.text('channel1', findRichText: true);
        bool dot() => tester.widgetList<Text>(find.text('channel1')).any((t) => t.style?.fontWeight == FontWeight.w800);
        Future<void> look() async {
          server.quiet();
          await frames(tester);
        }

        void open(String id) => state.openChannel(state.group!.channels.firstWhere((c) => c.id == id));
        // Something new in it that the app isn't told about, as a message in another channel is.
        void message({bool forYou = false}) {
          final channel = server.channel('c1');
          channel['unread'] = (channel['unread'] as int) + 1;
          if (forYou) channel['mentions'] = (channel['mentions'] as int) + 1;
        }

        void read() => server.channel('c1').addAll({'unread': 0, 'mentions': 0});
        await look();
        expect([row.evaluate().length, dot()], [1, isFalse]);
        var drawn = 0;
        state.addListener(() => drawn++);
        message();
        await look();
        expect([dot(), drawn], [isTrue, 1]);
        // More of them: the dot is there already, so nothing is drawn.
        final shown = state.group;
        for (var i = 0; i < 3; i++) {
          message();
          await look();
        }
        expect([dot(), drawn, identical(state.group, shown)], [isTrue, 1, isTrue]);
        // Those for you are still counted, each of them.
        for (var i = 1; i <= 2; i++) {
          message(forYou: true);
          await look();
          expect([dot(), drawn, find.text('$i').evaluate()], [isTrue, 1 + i, isNotEmpty]);
        }

        void leave() => state.wideLayout ? open('c0') : state.closeChannel();
        // Read, and left before the app has heard from the server that it's read. (The second time, what the server says
        // after the new message is just what it said before all that.)
        for (var i = 0; i < 2; i++) {
          open('c1');
          read();
          await frames(tester);
          leave();
          await frames(tester);
          expect(dot(), isFalse);
          message();
          await look();
          expect(dot(), isTrue);
        }

        // The same with the app having looked while you were reading.
        open('c1');
        read();
        await look();
        leave();
        await frames(tester);
        expect(dot(), isFalse);
        await look();
        expect(dot(), isFalse);
        message();
        await look();
        expect(dot(), isTrue);

        // Read, then on to another server; what comes meanwhile is there when you're back.
        open('c1');
        read();
        await frames(tester);
        leave();
        await state.openGroup('other');
        await frames(tester);
        expect(row, findsNothing);
        message();
        await state.openGroup('team');
        await frames(tester);
        expect(dot(), isTrue);
        await tester.pump(const Duration(seconds: 2)); // (the server list is asked for again after leaving one)
      });
    });
  }
}
