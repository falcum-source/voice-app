import 'package:destinova/stream_overlay.dart';
import 'package:destinova/ui/scene_canvas.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('camera center drag wins against scrolling and overlapping artwork', (tester) async {
    final camera = OverlayItem(id: 'cam', kind: 'camera', x: .25, y: .25, size: .25);
    final cover = OverlayItem(id: 'cover', kind: 'image', x: .25, y: .25, size: .25);
    final scroll = ScrollController();
    var saves = 0;
    OverlayItem? selected;
    await tester.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: ListView(controller: scroll, children: [
        SizedBox(
          height: 400,
          child: SceneCanvas(
            items: [camera, cover],
            selected: camera,
            onSelect: (item) => selected = item,
            onSave: () => saves++,
            background: const ColoredBox(color: Color(0xff111111)),
            buildLayer: (item, h) => SizedBox.square(dimension: item.size * h),
          ),
        ),
        const SizedBox(height: 1000),
      ]),
    ));
    final drag = await tester.startGesture(const Offset(250, 150));
    await drag.moveBy(const Offset(8, -60));
    await tester.pump();
    expect(selected, camera);
    expect(camera.x, closeTo(.26, .001));
    expect(camera.y, closeTo(.10, .001));
    expect(scroll.offset, 0);
    expect(cover.y, .25);
    final second = await tester.startGesture(const Offset(308, 90), pointer: 7);
    await second.moveBy(const Offset(25, 0));
    await tester.pump();
    expect(camera.size, closeTo(.375, .001));
    await second.up();
    expect(saves, 0);
    await drag.up();
    await tester.pump();
    expect(saves, 1);
    await tester.dragFrom(const Offset(600, 300), const Offset(0, -100));
    await tester.pumpAndSettle();
    expect(scroll.offset, greaterThan(0));
    await tester.pumpWidget(const SizedBox());
    scroll.dispose();
  });
}
