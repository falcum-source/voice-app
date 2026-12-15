import 'package:destinova/ui/chat_view.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('an update post keeps its main points and puts indented lines behind them', () {
    final parts = updatePostParts(
      'Destinova 0.1.35 for Windows\n\n## Added\n- Picture in picture\n  A button on the small player.\n  - Drag to move.\n'
      '- Translate\n\n## Fixed\n- Faster\n',
    );
    final points = parts.where((p) => p.kind == 'point').toList();
    expect(points.map((p) => p.text), ['Picture in picture', 'Translate', 'Faster']);
    expect(points[0].details, ['A button on the small player.', 'Drag to move.']);
    expect(points[1].details, isEmpty);
    expect(parts.where((p) => p.kind == 'heading').map((p) => p.text), ['Added', 'Fixed']);
  });

  test('notes from before (no extra lines) read as plain points', () {
    final parts = updatePostParts('Destinova 0.1.34\n\n## Fixed\n- One\n- Two');
    expect(parts.where((p) => p.kind == 'point').every((p) => p.details.isEmpty), isTrue);
  });
}
