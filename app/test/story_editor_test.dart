import 'dart:convert';

import 'package:destinova/ui/story_editor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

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
  });
  testWidgets('compose, transform, preview, revise and share a Story', (
    tester,
  ) async {
    String? posted;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                posted = await Navigator.push<String>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => StoryEditor(
                      base64Decode(
                        'R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw==',
                      ),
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
      await tester.enterText(find.byType(TextFormField), value);
      await tap(find.text('Done'));
    }

    await tap(find.text('Start'));
    await add('Text', 'First');
    await tap(find.byTooltip('Larger'));
    await tap(find.byTooltip('Rotate right'));
    await tap(find.byTooltip('Color 3'));
    await tester.drag(find.text('First'), const Offset(24, 22));
    await tester.pumpAndSettle();
    await add('Link', 'https://example.org/story');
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
    await tap(find.text('↗  example.org'));
    expect(find.text('Open external link?'), findsOneWidget);
    await tap(find.text('Cancel'));
    await tap(find.byTooltip('Share story'));
    final layers = StoryLayer.decode(posted);
    expect(layers.length, 2);
    expect(layers.first.scale, greaterThan(1));
    expect(layers.first.angle, greaterThan(0));
    expect(layers.first.color, 2);
    expect(layers.first.x, greaterThan(.5));
    expect(layers.last.text, 'https://example.org/story');
  });
}
