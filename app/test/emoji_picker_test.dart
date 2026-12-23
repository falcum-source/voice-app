// Opening the emoji picker: made once, with the chat behind it left alone, and always with the newest emojis.
import 'dart:async';

import 'package:destinova/ui/emoji_picker.dart';
import 'package:destinova/ui/home_screen.dart' show HomeScreen;
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'home_server.dart';

void main() {
  final windows = TargetPlatformVariant.only(TargetPlatform.windows);

  Json emoji(String id, String name, [String? savedFrom]) => {'id': id, 'name': name, 'savedFrom': ?savedFrom};
  Json server(String id, String name, List<Json> emojis, {String? icon}) =>
      {'id': id, 'name': name, 'icon': ?icon, 'emojis': emojis};

  testWidgets('emojis loaded again are only told when something about them changed', (tester) async {
    final home = HomeServer();
    var mine = [emoji('a', 'one'), emoji('b', 'two')];
    var servers = [
      server('s1', 'First', [emoji('c', 'three')]),
      server('s2', 'Second', [emoji('d', 'four')], icon: '1'),
    ];
    home.also['/api/me/custom-emojis'] = () => {'mine': mine, 'servers': servers};
    await withHome(tester, home, (state) async {
      var told = 0;
      state.addListener(() => told++);
      Future<int> load() async {
        told = 0;
        unawaited(state.loadMyEmojis());
        await frames(tester, 2);
        return told;
      }

      expect(await load(), 1);
      final first = state.myEmojis;
      expect(await load(), 0);
      expect(state.myEmojis, same(first));
      for (final (what, change) in <(String, void Function())>[
        ('a name', () => mine = [emoji('a', 'uno'), emoji('b', 'two')]),
        ('the order', () => mine = [emoji('b', 'two'), emoji('a', 'uno')]),
        ('one saved from another', () => mine = [emoji('b', 'two', 'x'), emoji('a', 'uno')]),
        ('a server’s icon', () => servers = [servers[0], server('s2', 'Second', [emoji('d', 'four')], icon: '2')]),
        ('a server’s name', () => servers = [servers[0], server('s2', 'Next', [emoji('d', 'four')], icon: '2')]),
        ('a server’s emoji', () => servers = [server('s1', 'First', [emoji('c', 'drei')]), servers[1]]),
        ('the servers’ order', () => servers = [servers[1], servers[0]]),
        ('a server gone', () => servers = [servers[0]]),
        ('one of yours gone', () => mine = [mine[0]]),
      ]) {
        change();
        expect(await load(), 1, reason: what);
        expect([for (final e in state.myEmojis.mine) (e.id, e.name, e.savedFrom)], [for (final e in mine) (e['id'], e['name'], e['savedFrom'])]);
        expect([for (final s in state.myEmojis.servers) (s.id, s.name, s.icon, s.emojis.single.name)], [
          for (final s in servers) (s['id'], s['name'], s['icon'], (s['emojis'] as List<Json>).single['name']),
        ]);
        expect(await load(), 0, reason: '$what, again');
      }
    });
  });

  testWidgets('the picker is made once as it opens, and again for what is typed and what is new', (tester) async {
    final home = HomeServer();
    var mine = [emoji('a', 'one')];
    home.also['/api/me/custom-emojis'] = () => {'mine': mine, 'servers': const <Json>[]};
    await withHome(tester, home, (state) async {
      unawaited(state.loadMyEmojis());
      await frames(tester);
      state.toggleFavoriteEmoji('👍');
      await frames(tester);
      final cells = find.byType(EmojiCell);
      Future<Map<String, int>> during(FutureOr<void> Function() act) => built({'EmojiCell', 'ChatView'}, () async {
        await act();
        await frames(tester);
      });

      void open() => unawaited(pickEmoji(tester.element(find.byType(HomeScreen)), group: state.group, custom: true));
      // The favourite once, and the chat behind it once: a page over it is news to it.
      expect(await during(open), {'EmojiCell': 1, 'ChatView': 1});
      final field = tester.widget<EditableText>(find.byType(EditableText).last);
      expect(field.focusNode.hasFocus, isTrue);
      expect(find.byTooltip('Clear'), findsNothing);

      // Typing searches; a space alone doesn't.
      tester.testTextInput.enterText(' ');
      await frames(tester);
      expect(find.byTooltip('Clear'), findsNothing);
      expect(cells, findsOneWidget);
      tester.testTextInput.enterText('thumbs');
      await frames(tester);
      expect(cells, findsWidgets);
      expect(find.text('Results'), findsOneWidget);
      expect(find.text('👎'), findsOneWidget);
      expect(await during(() => tester.testTextInput.enterText('thumbs ')), isEmpty, reason: 'the same words');
      tester.testTextInput.enterText('nothing like it');
      await frames(tester);
      expect(find.text('No emoji called “nothing like it”.'), findsOneWidget);
      await tester.tap(find.byTooltip('Clear'));
      await frames(tester);
      expect(find.text('Favourites'), findsOneWidget);
      expect(find.byTooltip('Clear'), findsNothing);

      // The tabs, from a search too.
      tester.testTextInput.enterText('thumbs');
      await frames(tester);
      await tester.tap(find.byTooltip('Your emojis and your servers’'));
      await frames(tester);
      expect(field.controller.text, isEmpty);
      expect(find.text('Your emojis'), findsOneWidget);
      expect(cells, findsOneWidget);

      // One added on another device is there the next time it opens, and in the one that's open.
      mine = [emoji('a', 'one'), emoji('b', 'two')];
      unawaited(state.loadMyEmojis());
      await frames(tester);
      expect(cells, findsNWidgets(2));
      Navigator.of(tester.element(cells.first)).pop();
      await frames(tester);
      mine = [emoji('a', 'one'), emoji('b', 'two'), emoji('c', 'three')];
      open();
      await frames(tester);
      await tester.tap(find.byTooltip('Your emojis and your servers’'));
      await frames(tester);
      expect(cells, findsNWidgets(3));

      // A favourite taken off elsewhere goes.
      await tester.tap(find.byTooltip('Favourites'));
      await frames(tester);
      expect(cells, findsOneWidget);
      state.toggleFavoriteEmoji('👍');
      await frames(tester);
      expect(cells, findsNothing);
      Navigator.of(tester.element(find.text('Favourites'))).pop();
      await frames(tester);
    });
  }, variant: windows);

  testWidgets('on a phone the picker moves as a picture, and is itself again once it has opened', (tester) async {
    final phone = defaultTargetPlatform != TargetPlatform.windows;
    await withHome(tester, HomeServer(), (state) async {
      final picked = pickEmoji(tester.element(find.byType(HomeScreen)));
      await tester.pump();
      final moving = find.ancestor(of: find.byType(GridView), matching: find.byType(MatrixTransition)).first;
      final transform = find.descendant(of: moving, matching: find.byType(Transform)).first;
      FilterQuality? quality() => tester.widget<Transform>(transform).filterQuality;
      double scale() => tester.widget<Transform>(transform).transform.entry(0, 0);
      await tester.pump(const Duration(milliseconds: 40));
      expect(scale(), inExclusiveRange(.96, 1));
      expect(quality(), phone ? FilterQuality.medium : isNull);
      await frames(tester);
      expect(scale(), 1);
      expect(quality(), isNull);
      // The panel is nearly solid: a phone doesn't blur what's behind it for every frame the emojis scroll.
      final blurs = find.ancestor(of: find.byType(GridView), matching: find.byType(BackdropFilter));
      expect(blurs, phone ? findsNothing : findsOneWidget);
      // On the way out too.
      Navigator.of(tester.element(find.byType(GridView))).pop('👍');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 90));
      expect(scale(), lessThan(1));
      expect(quality(), phone ? FilterQuality.medium : isNull);
      await frames(tester);
      expect(await picked, '👍');
      expect(find.byType(GridView), findsNothing);
    });
  }, variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS, TargetPlatform.windows}));
}
