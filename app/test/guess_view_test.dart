import 'package:destinova/api.dart';
import 'package:destinova/chat.dart';
import 'package:destinova/guess.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/guess_view.dart';
import 'package:destinova/ui/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Api extends Api {
  _Api() : super('http://test', token: 'me');
  int clips = 0;
  List<String> ranks = ['Iron', 'Bronze', 'Silver'];

  @override
  Future<GuessList> guessClips(String channelId) async => GuessList.fromJson({
    'settings': {'ranks': ranks},
    'clips': [
      for (var n = clips; n > 0; n--)
        {
          'id': 'clip-$n',
          'number': n,
          'author': {'id': 'other', 'username': 'Ari#0001'},
          'createdAt': 0,
        },
    ],
  });
}

class _State extends Fake implements AppState {
  _State(this.api);
  @override
  final Api api;
}

class _Chat extends Fake with ChangeNotifier implements ChannelChat {
  @override
  String get channelId => 'guess';
  @override
  String get myId => 'me';
  void changed() => notifyListeners();
}

void main() {
  // The app's own font: the tests' stand-in is far wider.
  setUpAll(
    () => (FontLoader('Inter')
          ..addFont(rootBundle.load('assets/fonts/Inter-Regular.ttf'))
          ..addFont(rootBundle.load('assets/fonts/Inter-SemiBold.ttf')))
        .load(),
  );

  testWidgets('clips are played oldest first, and a new one doesn’t take the place of the one on screen', (tester) async {
    final api = _Api()..clips = 40;
    final chat = _Chat();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: GuessView(_State(api), chat))));
    await tester.pumpAndSettle();
    expect(find.text('#1'), findsOneWidget);

    api.clips = 41;
    chat.changed();
    await tester.pumpAndSettle();
    expect(find.text('Play (41)'), findsOneWidget);
    expect(find.text('#1'), findsOneWidget);

    await tester.ensureVisible(find.text('Skip for now'));
    await tester.tap(find.text('Skip for now'));
    await tester.pumpAndSettle();
    expect(find.text('#2'), findsOneWidget);
    chat.dispose();
  });

  testWidgets('skipping and locking in a rank with a long name fit on phones', (tester) async {
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    tester.view.devicePixelRatio = 1;
    final api = _Api()
      ..clips = 1
      ..ranks = ['Newcomer', 'Professional contender'];
    for (final (width, text) in [(320.0, 1.0), (360.0, 1.0), (390.0, 1.5)]) {
      tester.view.physicalSize = Size(width, 900);
      tester.platformDispatcher.textScaleFactorTestValue = text;
      final chat = _Chat();
      await tester.pumpWidget(
        MaterialApp(theme: buildTheme(), home: Scaffold(body: GuessView(_State(api), chat, key: UniqueKey()))),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Professional contender').first);
      await tester.tap(find.text('Professional contender').first);
      await tester.pumpAndSettle();
      expect(find.text('Lock in Professional contender'), findsOneWidget);
      expect(tester.takeException(), isNull, reason: '$width wide, text × $text');
      chat.dispose();
    }
  });
}
