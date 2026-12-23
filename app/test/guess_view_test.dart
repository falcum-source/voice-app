import 'dart:async';
import 'dart:io';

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
  final posted = <(String, int)>[];

  /// The sizes of what was uploaded; with [uploading], once that's done.
  final uploads = <int>[];
  Completer<void>? uploading;

  @override
  Future<ChatPicture> uploadPicture(String channelId, OutgoingPicture picture) async {
    uploads.add(picture.bytes.length);
    await uploading?.future;
    return ChatPicture(picture.type, picture.width, picture.height, video: picture.video);
  }

  @override
  Future<GuessClip> postGuessClip(
    String channelId, {
    required String videoId,
    required int rank,
    String note = '',
    String? ign,
  }) async {
    posted.add((videoId, rank));
    return GuessClip.fromJson({
      'id': 'new',
      'number': 1,
      'author': {'id': 'me', 'username': 'me#0001'},
      'createdAt': 0,
      'mine': true,
    });
  }

  @override
  Future<GuessList> guessClips(String channelId) async => GuessList.fromJson({
    'canPost': true,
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

  // Taps [what], which picks files, and waits until they're there: they're really read and copied, which takes longer
  // on a busy computer, and a wheel turns until it's done.
  Future<void> pickWith(WidgetTester tester, String what) async {
    await tester.runAsync(() async {
      await tester.tap(find.text(what));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump();
    for (var i = 0; i < 400 && tester.binding.hasScheduledFrame; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
      await tester.pump(const Duration(milliseconds: 25));
    }
    await tester.pumpAndSettle();
  }

  // Opens "Post clip" and picks [files] for it.
  Future<void> pickFor(WidgetTester tester, List<String> files) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/image_picker'),
      (call) async => files,
    );
    await tester.tap(find.text('Post clip').first);
    await tester.pumpAndSettle();
    await pickWith(tester, 'Drop a clip here, or click to choose');
  }

  final folder = Directory.systemTemp.createTempSync('guess_view_test');
  tearDownAll(() => folder.deleteSync(recursive: true));
  final video = File('${folder.path}/clip.mp4')
    ..writeAsBytesSync(Uint8List(64)..setAll(4, 'ftypisom'.codeUnits));

  testWidgets('a photo picked along with the clip doesn’t keep it from being posted', (tester) async {
    final api = _Api();
    final chat = _Chat();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: GuessView(_State(api), chat))));
    await tester.pumpAndSettle();
    await pickFor(tester, ['assets/ranks/gold.png', video.path]);
    expect(find.text('Clip ready'), findsOneWidget);
    await tester.ensureVisible(find.text('Bronze').last);
    await tester.tap(find.text('Bronze').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Post clip').last);
    await tester.pumpAndSettle();
    expect(api.posted, [('video/mp4', 1)]);
    chat.dispose();
  });

  testWidgets('a picked clip and what to do with it fit on phones', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    for (final width in [320.0, 360.0, 412.0, 800.0]) {
      tester.view.physicalSize = Size(width, 900);
      final chat = _Chat();
      await tester.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          theme: buildTheme(),
          home: Scaffold(body: GuessView(_State(_Api()), chat)),
        ),
      );
      await tester.pumpAndSettle();
      await pickFor(tester, [video.path]);
      expect(find.text('Clip ready'), findsOneWidget);
      expect(find.text('Remove').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull, reason: '$width wide');
      chat.dispose();
    }
  });

  testWidgets('Replace keeps the clip when no other is picked, and posts the other one', (tester) async {
    final api = _Api();
    final chat = _Chat();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: GuessView(_State(api), chat))));
    await tester.pumpAndSettle();
    await pickFor(tester, [video.path]);
    final other = File('${folder.path}/other.mp4')..writeAsBytesSync(Uint8List(80)..setAll(4, 'ftypisom'.codeUnits));
    for (final files in [<String>[], [other.path]]) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/image_picker'),
        (call) async => files,
      );
      await pickWith(tester, 'Replace');
      expect(find.text('Clip ready'), findsOneWidget);
      expect(find.text('Add one video clip.'), findsNothing);
    }
    await tester.ensureVisible(find.text('Bronze').last);
    await tester.tap(find.text('Bronze').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Post clip').last);
    await tester.pumpAndSettle();
    expect(api.uploads, [80]);
    chat.dispose();
  });

  testWidgets('a clip being posted isn’t left by a click beside it', (tester) async {
    final api = _Api()..uploading = Completer();
    final chat = _Chat();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: GuessView(_State(api), chat))));
    await tester.pumpAndSettle();
    await pickFor(tester, [video.path]);
    await tester.ensureVisible(find.text('Bronze').last);
    await tester.tap(find.text('Bronze').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Post clip').last);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tapAt(const Offset(4, 4));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Your rank stays hidden until someone guesses.'), findsOneWidget);
    api.uploading!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Your rank stays hidden until someone guesses.'), findsNothing);
    expect(api.posted, hasLength(1));
    // Not being posted, it closes as any.
    await tester.tap(find.text('Post clip').first);
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();
    expect(find.text('Your rank stays hidden until someone guesses.'), findsNothing);
    chat.dispose();
  });
}
