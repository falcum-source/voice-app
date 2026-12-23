// The parts of the Windows window that are shown from one kept picture while nothing in them changes.
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:destinova/ui/home_screen.dart' show GroupRail, MembersView, RoomsPanel;
import 'package:destinova/ui/still_panel.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'home_server.dart';

/// Notes where a layer puts its parts, and draws nothing.
class _Scene implements ui.SceneBuilder {
  final pushed = <(String, Offset)>[];
  int open = 0;

  @override
  ui.OffsetEngineLayer pushOffset(double dx, double dy, {ui.OffsetEngineLayer? oldLayer}) {
    pushed.add(('offset', Offset(dx, dy)));
    open++;
    return _Engine();
  }

  @override
  ui.OpacityEngineLayer pushOpacity(int alpha, {Offset? offset = Offset.zero, ui.OpacityEngineLayer? oldLayer}) {
    expect(alpha, 255);
    pushed.add(('picture', offset!));
    open++;
    return _Engine();
  }

  @override
  void pop() => open--;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Engine implements ui.OffsetEngineLayer, ui.OpacityEngineLayer {
  @override
  void dispose() {}
}

void main() {
  final windows = TargetPlatformVariant.only(TargetPlatform.windows);

  List<StillLayer> panels(WidgetTester tester) {
    final out = <StillLayer>[];
    void walk(Layer layer) {
      if (layer is StillLayer) out.add(layer);
      if (layer is! ContainerLayer) return;
      for (var child = layer.firstChild; child != null; child = child.nextSibling) {
        walk(child);
      }
    }
    walk(tester.binding.renderViews.first.debugLayer!);
    return out;
  }

  StillLayer panel(WidgetTester tester) => panels(tester).single;

  /// Something elsewhere in the window moves.
  Future<void> moves(WidgetTester tester, [int frames = 1]) async {
    for (var i = 0; i < frames; i++) {
      tester.binding.scheduleFrame();
      await tester.pump(const Duration(milliseconds: 16));
    }
  }

  Future<Uint8List> pixels(WidgetTester tester) async {
    final layer = tester.binding.renderViews.first.debugLayer! as OffsetLayer;
    final data = await tester.runAsync(() async {
      final image = await layer.toImage(Offset.zero & tester.view.physicalSize);
      final data = await image.toByteData();
      image.dispose();
      return data!.buffer.asUint8List();
    });
    return data!;
  }

  int difference(Uint8List a, Uint8List b) {
    expect(a.length, b.length);
    var most = 0;
    for (var i = 0; i < a.length; i++) {
      final d = (a[i] - b[i]).abs();
      if (d > most) most = d;
    }
    return most;
  }

  Widget at(Offset place, ValueNotifier<Color> colour, {double width = 200, Offset inside = Offset.zero}) {
    final rows = Column(
      children: [
        const SizedBox(height: 3.2),
        for (var i = 0; i < 6; i++)
          RepaintBoundary(
            child: Container(
              margin: const EdgeInsets.only(bottom: 4.83),
              height: 21,
              decoration: BoxDecoration(color: Colors.blue.withValues(alpha: .4), borderRadius: BorderRadius.circular(6)),
            ),
          ),
        ValueListenableBuilder(
          valueListenable: colour,
          builder: (_, c, _) => ColoredBox(color: c, child: const SizedBox(width: 50, height: 11)),
        ),
      ],
    );
    return Directionality(
      textDirection: TextDirection.ltr,
      child: ColoredBox(
        color: const Color(0xFF223344),
        child: Stack(
          children: [
            Positioned(
              left: place.dx,
              top: place.dy,
              width: width,
              height: 200,
              child: RepaintBoundary(
                child: Padding(padding: EdgeInsets.only(left: inside.dx, top: inside.dy), child: StillPanel.around(rows)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  testWidgets('a panel is kept once it has stood still, and drawn again as soon as something in it changes', (tester) async {
    final colour = ValueNotifier(Colors.red as Color);
    addTearDown(colour.dispose);
    await tester.pumpWidget(at(const Offset(30, 20), colour));
    expect(panel(tester).kept, isFalse);
    await moves(tester, StillLayer.wait);
    expect(panel(tester).kept, isFalse);
    await moves(tester);
    expect(panel(tester).kept, isTrue);
    await moves(tester, 20);
    expect(panel(tester).kept, isTrue);

    colour.value = Colors.green;
    await tester.pump();
    expect(panel(tester).kept, isFalse);
    await moves(tester, StillLayer.wait);
    expect(panel(tester).kept, isFalse);
    await moves(tester);
    expect(panel(tester).kept, isTrue);

    // What changes in nearly every frame is never put in a picture.
    for (var i = 0; i < 20; i++) {
      colour.value = Color(0xFF000000 + i);
      await moves(tester, 1 + i % 3);
      expect(panel(tester).kept, isFalse);
    }

    // Nothing drawn, nothing kept: it doesn't ask for frames itself.
    await tester.pump();
    expect(tester.binding.hasScheduledFrame, isFalse);
  }, variant: windows);

  testWidgets('elsewhere there is no panel around it', (tester) async {
    const child = SizedBox();
    expect(StillPanel.around(child), same(child));
  }, variant: TargetPlatformVariant.all(excluding: {TargetPlatform.windows}));

  for (final ratio in [1.0, 1.25, 1.5, 1.75, 2.0]) {
    testWidgets('its picture starts at an even pixel and everything in it stays where it was, at $ratio', (tester) async {
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = ratio;
      tester.view.physicalSize = const Size(640, 480);
      final colour = ValueNotifier(Colors.red as Color);
      addTearDown(colour.dispose);
      for (final place in const [Offset.zero, Offset(72, 33), Offset(65.4, 20.6), Offset(41.3, 33.7)]) {
        final inside = Offset(place.dx * .37, place.dy * .21);
        await tester.pumpWidget(at(place - inside, colour, width: 171.3, inside: inside));
        final drawn = await pixels(tester);
        await moves(tester, StillLayer.wait + 2);
        final layer = panel(tester);
        expect(layer.kept, isTrue);
        expect(difference(await pixels(tester), drawn), lessThanOrEqualTo(1), reason: '$place');

        // The frame in which it goes over to its picture again.
        colour.value = Color(0xFF000000 + place.dx.round());
        await tester.pump();
        await moves(tester, StillLayer.wait);
        final scene = _Scene();
        layer
          ..updateSubtreeNeedsAddToScene()
          ..addToScene(scene);
        expect(scene.open, 0);
        final [(_, outer), (picture, _), (_, inner), ...] = scene.pushed;
        expect(picture, 'picture');
        // On the screen's pixels: where the panel is, and its picture.
        final start = (place - inside + outer) * ratio, origin = start + inner * ratio;
        expect(origin.dx, closeTo(place.dx * ratio, .001));
        expect(origin.dy, closeTo(place.dy * ratio, .001));
        expect(start.dx, closeTo((start.dx / 2).round() * 2, .001));
        expect(start.dy, closeTo((start.dy / 2).round() * 2, .001));
        expect(inner.dx * ratio, inInclusiveRange(0, 2.001));
        expect(inner.dy * ratio, inInclusiveRange(0, 2.001));
        await tester.pumpWidget(const SizedBox());
      }
    }, variant: windows);
  }

  testWidgets('a panel that moves is drawn as it is, and kept again where it stops', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1.25;
    tester.view.physicalSize = const Size(640, 480);
    final colour = ValueNotifier(Colors.red as Color);
    addTearDown(colour.dispose);
    await tester.pumpWidget(at(const Offset(40, 20), colour));
    await moves(tester, StillLayer.wait + 2);
    expect(panel(tester).kept, isTrue);
    for (var i = 1; i < 8; i++) {
      await tester.pumpWidget(at(Offset(40.0 + i, 20), colour));
      expect(panel(tester).kept, isFalse);
    }
    await moves(tester, StillLayer.wait + 1);
    expect(panel(tester).kept, isTrue);
  }, variant: windows);

  testWidgets('list items exactly halfway two pixels stay on the ones they are on', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.physicalSize = const Size(640, 480);

    /// How much further down than the panel's own place what's in it is drawn, in 8192nds of a pixel; null if it
    /// isn't kept.
    Future<int?> further(List<(double, double)> items, {double ratio = 1.25}) async {
      tester.view.devicePixelRatio = ratio;
      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: Stack(
          children: [
            Positioned(
              left: 0,
              top: 40 / ratio, // (on the screen at 40)
              width: 200,
              height: 200,
              child: StillPanel.around(Stack(
                children: [
                  for (final (top, height) in items)
                    Positioned(
                      top: (top - 40) / ratio,
                      height: height,
                      width: 200,
                      child: const RepaintBoundary(child: ColoredBox(color: Colors.blue)),
                    ),
                ],
              )),
            ),
          ],
        ),
      ));
      final layer = panel(tester);
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      layer.markNeedsAddToScene();
      await moves(tester, 1 + StillLayer.wait);
      final scene = _Scene();
      layer
        ..updateSubtreeNeedsAddToScene()
        ..addToScene(scene);
      final kept = layer.kept;
      await tester.pumpWidget(const SizedBox());
      if (!kept) return null;
      final (_, inner) = scene.pushed[2];
      return (inner.dy * ratio * 8192).round();
    }

    expect(await further([(40, 30), (72.5, 30), (120.25, 30)]), 0);
    // Starting above the panel: down on the screen, so also in the picture.
    expect(await further([(22.5, 30), (72.5, 30)]), 1);
    // Above the window: up on both.
    expect(await further([(-22.5, 300)]), 0);
    // Both: as it is, without a picture. But not for one that can't be seen.
    expect(await further([(-22.5, 300), (22.5, 30)]), isNull);
    expect(await further([(-22.5, 30), (22.5, 30)]), 1);
    expect(await further([(-22.5, 300), (22.5, 10)]), 0);
    // Halfway at 110%, which never comes out exactly, could go either way.
    expect(await further([(72.5, 30)], ratio: 1.1), isNull);
    expect(await further([(72.6, 30)], ratio: 1.1), 0);
  }, variant: windows);

  testWidgets('the servers, the channels and the members are such panels, and work as before', (tester) async {
    await withHome(tester, HomeServer(members: 60), (state) async {
      for (final type in [GroupRail, RoomsPanel, MembersView]) {
        expect(find.ancestor(of: find.byType(type), matching: find.byType(StillPanel)), findsOneWidget, reason: '$type');
      }
      expect(find.byType(StillPanel), findsNWidgets(3));
      Future<void> still() async {
        for (var i = 0; i < 40; i++) {
          tester.binding.scheduleFrame();
          await tester.pump(const Duration(milliseconds: 100)); // (hovers, a tooltip and a scrollbar fade out)
        }
        expect(panels(tester).map((p) => p.kept), [true, true, true]);
      }

      // Another channel, pressed in the kept picture.
      await still();
      await tester.tap(find.descendant(of: find.byType(RoomsPanel), matching: find.text('channel2')));
      await frames(tester);
      expect(state.chat?.channelId, 'c2');

      // Hovering, a tooltip, the scroll wheel and a right-click.
      await still();
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.descendant(of: find.byType(GroupRail), matching: find.byIcon(Icons.add))));
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Create or join a server'), findsOneWidget);
      final list = find.descendant(of: find.byType(MembersView), matching: find.byType(Scrollable));
      await mouse.moveTo(tester.getCenter(list));
      await still();
      final position = tester.state<ScrollableState>(list).position;
      await tester.sendEventToBinding(PointerScrollEvent(position: tester.getCenter(list), scrollDelta: const Offset(0, 120)));
      await tester.pump();
      expect(panels(tester).last.kept, isFalse);
      await frames(tester);
      expect(position.pixels, 120);
      await still();
      final row = find.descendant(of: find.byType(MembersView), matching: find.byType(ListTile)).at(6);
      await tester.tapAt(tester.getCenter(row), buttons: kSecondaryButton);
      await frames(tester);
      expect(find.byWidgetPredicate((w) => w is PopupMenuItem), findsWidgets);
    });
  }, variant: windows);

  for (final ratio in [1.25, 1.5]) {
    testWidgets('they start at an even pixel at $ratio with the channels dragged wider', (tester) async {
      await withHome(tester, HomeServer(), (state) async {
        tester.view.devicePixelRatio = ratio;
        tester.view.physicalSize = const Size(1801, 1051);
        state.setChannelsWidth(247.3);
        await frames(tester);
        final boxes = [for (final e in find.byType(StillPanel).evaluate()) e.renderObject! as RenderBox];
        final layers = panels(tester);
        expect(layers, hasLength(3));
        // The frame in which they go over to their pictures. (The last one: what is noted here can't be drawn again.)
        for (final layer in layers) {
          // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
          layer.markNeedsAddToScene();
        }
        await moves(tester, 1 + StillLayer.wait);
        for (final layer in layers) {
          final scene = _Scene();
          layer
            ..updateSubtreeNeedsAddToScene()
            ..addToScene(scene);
          expect(layer.kept, isTrue);
          // ignore: invalid_use_of_protected_member
          final box = boxes.singleWhere((b) => b.debugLayer == layer);
          final (_, inner) = scene.pushed[2];
          final start = (box.localToGlobal(Offset.zero) - inner) * ratio;
          expect(start.dx, closeTo((start.dx / 2).round() * 2, .001));
          expect(start.dy, closeTo((start.dy / 2).round() * 2, .001));
        }
      });
    }, variant: windows);
  }
}
