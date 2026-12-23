import 'dart:convert';
import 'dart:typed_data';

import 'package:destinova/api.dart' show OutgoingPicture;
import 'package:destinova/ui/story_editor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

OutgoingPicture _gif(Uint8List bytes) => OutgoingPicture(bytes, 'image/gif', 1, 1);

void main() {
  test('story layers retain transforms, Unicode and safe links', () {
    final item = StoryLayer('text', 'Hello 🌙')
      ..scale = 1.2
      ..angle = -.5
      ..color = 2
      ..style = 4
      ..x = .2;
    expect(
      StoryLayer.decode(StoryLayer.encode([item])).single.toJson(),
      item.toJson(),
    );
    expect(StoryLayer.decode('!bad'), isEmpty);
    for (final unsafe in [
      'javascript:alert(1)',
      'file:///tmp',
      'https://user@site.org',
      'data:text/html,test',
    ]) {
      expect(storyUrl(unsafe), isNull);
    }
    expect(storyUrl('https://example.org/a')?.host, 'example.org');
    // A link's own wording; one that can't be shown falls back to the site's name.
    final link = StoryLayer('link', 'https://example.org/a');
    expect(link.toJson().containsKey('label'), isFalse);
    StoryLayer read(String label) => StoryLayer.decode(StoryLayer.encode([link..label = label])).single;
    expect(read('Get the app 🌙').label, 'Get the app 🌙');
    expect(read('two\nlines\u202e').label, 'two lines');
    expect(read('x' * 161).label, isEmpty);
  });
  testWidgets('compose, transform, preview, revise and share a Story', (
    tester,
  ) async {
    StoryDraft? posted;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                posted = await Navigator.push<StoryDraft>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => StoryEditor(
                      _gif(base64Decode(
                        'R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw==',
                      )),
                    ),
                  ),
                );
              },
              child: const Text('Start'),
            ),
          ),
        ),
      ),
    );
    Future<void> tap(Finder f) async {
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    Future<void> add(String kind, String value) async {
      await tap(find.byTooltip(kind));
      await tester.enterText(find.byType(TextFormField).first, value);
      await tap(find.text('Done'));
    }

    Future<void> word(String value) async {
      await tap(find.byTooltip('Edit element'));
      expect(find.text('https://example.org/story'), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextFormField, 'Wording (optional)'), value);
      await tap(find.text('Done'));
    }

    await tap(find.text('Start'));
    expect(find.text('Share as Destinova'), findsNothing);
    await add('Text', 'First');
    await tap(find.byTooltip('Larger'));
    await tap(find.byTooltip('Rotate right'));
    await tap(find.byTooltip('Color 3'));
    await tester.drag(find.text('First'), const Offset(24, 22));
    await tester.pumpAndSettle();
    await add('Link', 'https://example.org/story');
    expect(find.text('↗  example.org'), findsOneWidget);
    await word('Get the app');
    expect(find.text('↗  Get the app'), findsOneWidget);
    // Emptied, it's the site's name again.
    await word('');
    expect(find.text('↗  example.org'), findsOneWidget);
    await word('Get the app');
    await tap(find.byTooltip('Sticker'));
    await tap(find.text('🔥'));
    await tap(find.byTooltip('Show tool names'));
    expect(find.text('Sticker'), findsOneWidget);
    await tap(find.byTooltip('Preview'));
    expect(find.byTooltip('Delete element'), findsNothing);
    expect(find.text('Preview · 24 hours'), findsOneWidget);
    await tap(find.byTooltip('Back to editing'));
    await tap(find.byTooltip('Delete element'));
    await tap(find.byTooltip('Preview'));
    await tap(find.text('↗  Get the app'));
    // Whatever it says, the real address is shown before it opens.
    expect(find.text('Open external link?'), findsOneWidget);
    expect(find.text('https://example.org/story'), findsOneWidget);
    await tap(find.text('Cancel'));
    await tap(find.byTooltip('Share story'));
    expect(posted!.official, isFalse);
    final layers = StoryLayer.decode(posted!.layers);
    expect(layers.length, 2);
    expect(layers.first.scale, greaterThan(1));
    expect(layers.first.angle, greaterThan(0));
    expect(layers.first.color, 2);
    expect(layers.first.x, greaterThan(.5));
    expect(layers.last.text, 'https://example.org/story');
    expect(layers.last.label, 'Get the app');
  });
  testWidgets('the camera button swaps in a new picture and Share sends it', (tester) async {
    final first = base64Decode('R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw==');
    final second = Uint8List.fromList([...first]);
    StoryDraft? posted;
    var asked = 0;
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = const Size(780, 1688);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                posted = await Navigator.push<StoryDraft>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => StoryEditor(
                      _gif(first),
                      username: 'me#0001',
                      retake: (_) async {
                        asked++;
                        return _gif(second);
                      },
                    ),
                  ),
                );
              },
              child: const Text('Start'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Start'));
    await tester.pumpAndSettle();
    // Close top left, the tools in a column on the right edge, Share bottom right.
    final size = tester.getSize(find.byType(Scaffold).last);
    final close = tester.getCenter(find.byTooltip('Close'));
    expect(close.dx, lessThan(size.width / 3));
    expect(close.dy, lessThan(size.height / 4));
    final tools = ['Text', 'Sticker', 'Link', 'Preview', 'Camera'].map((t) => tester.getCenter(find.byTooltip(t)));
    for (final c in tools) {
      expect(c.dx, closeTo(tools.first.dx, .5));
      expect(c.dx, greaterThan(size.width * 2 / 3));
    }
    expect(tools.map((c) => c.dy).toList(), orderedEquals([...tools.map((c) => c.dy)]..sort()));
    final share = tester.getCenter(find.byTooltip('Share story'));
    expect(share.dx, greaterThan(size.width * 2 / 3));
    expect(share.dy, greaterThan(size.height * 3 / 4));
    expect(find.text('Share'), findsOneWidget);

    await tester.tap(find.byTooltip('Camera'));
    await tester.pumpAndSettle();
    expect(asked, 1);
    await tester.tap(find.byTooltip('Share story'));
    await tester.pumpAndSettle();
    expect(posted?.picture.bytes, same(second));
    expect(posted?.layers, '');
  });

  testWidgets('sharing as Destinova requires explicit confirmation', (tester) async {
    final picture = base64Decode('R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw==');
    StoryDraft? posted;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async {
              posted = await Navigator.push<StoryDraft>(
                context,
                MaterialPageRoute(builder: (_) => StoryEditor(_gif(picture), canPostOfficial: true)),
              );
            },
            child: const Text('Start'),
          ),
        ),
      ),
    ));
    Future<void> tap(String label) async {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    await tap('Start');
    await tap('Share as Destinova');
    await tap('Cancel');
    expect(posted, isNull);
    await tap('Share as Destinova');
    await tap('Share with everyone');
    expect(posted?.official, isTrue);
    expect(posted?.picture.bytes, same(picture));
  });
}
