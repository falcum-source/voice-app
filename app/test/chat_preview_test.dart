import 'dart:convert';
import 'dart:typed_data';

import 'package:destinova/api.dart';
import 'package:destinova/pictures.dart';
import 'package:destinova/ui/chat_preview.dart';
import 'package:destinova/ui/settled.dart';
import 'package:destinova/ui/video_view.dart';
import 'package:destinova/ui/window_active.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'pump_preview.dart';

class _Physics extends ScrollPhysics {
  const _Physics(this.fast, {super.parent});
  final bool Function() fast;
  @override
  _Physics applyTo(ScrollPhysics? ancestor) =>
      _Physics(fast, parent: buildParent(ancestor));
  @override
  bool recommendDeferredLoading(
    double velocity,
    ScrollMetrics metrics,
    BuildContext context,
  ) => fast();
}

class _Api extends Api {
  _Api() : super('http://test');
  final loads = <String>[];
  @override
  Future<(Uint8List?, bool)> picturePreview(ChatPicture picture, int width) async => (await this.picture(picture), false);
  @override
  Future<Uint8List?> picture(ChatPicture picture) async {
    loads.add(picture.id);
    return null;
  }
}

void main() {
  testWidgets(
    'a fling skips transient previews, keeps hits and loads the final viewport once',
    (tester) async {
      var fast = true;
      final controller = ScrollController();
      addTearDown(controller.dispose);
      final requests = <int>[];
      final hit = keepSettled(Future<Uint8List?>.value(Uint8List(5)));
      await tester.pump();
      await tester.pumpWidget(
        MaterialApp(
          home: ListView.builder(
            controller: controller,
            physics: _Physics(() => fast),
            itemCount: 400,
            itemExtent: 150,
            itemBuilder: (context, index) => PreviewBytes(
              key: ValueKey(index),
              available: index == 0,
              load: () {
                requests.add(index);
                return hit;
              },
              builder: (context, snapshot) =>
                  Text('$index-${snapshot.data?.length}'),
            ),
          ),
        ),
      );
      expect(find.text('0-5'), findsOneWidget);
      expect(requests, [0]);
      controller.jumpTo(15000);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(requests, [0]);
      fast = false;
      await tester.pump(const Duration(milliseconds: 60));
      expect(find.text('100-5'), findsOneWidget);
      expect(requests.skip(1).every((n) => n >= 98 && n < 107), isTrue);
      expect(requests.toSet(), hasLength(requests.length));
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'video poster waits through a fling and the player never starts by scrolling',
    (tester) async {
      var fast = true;
      final api = _Api();
      addTearDown(Pictures.instance.forget);
      await tester.pumpWidget(
        MaterialApp(
          home: ListView(
            physics: _Physics(() => fast),
            children: [
              ChatVideo.sent(
                ChatPicture('clip', 640, 360, video: true, poster: true),
                api: api,
              ),
            ],
          ),
        ),
      );
      final rect = tester.getRect(find.byType(ChatVideo));
      expect(api.loads, isEmpty);
      fast = false;
      await tester.pump(const Duration(milliseconds: 60));
      await tester.pump();
      expect(api.loads, ['clip/poster']);
      expect(find.byType(ChatVideoPlayer), findsNothing);
      expect(tester.getRect(find.byType(ChatVideo)), rect);
    },
  );

  testWidgets('only visible animated tiles resume after scrolling', (
    tester,
  ) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: ListView.builder(
          controller: controller,
          itemExtent: 200,
          itemCount: 20,
          itemBuilder: (context, i) => WhileActive(
            stillWhileScrolling: true,
            child: SizedBox(key: ValueKey(i)),
          ),
        ),
      ),
    );
    await tester.pump();
    bool enabled(int i) => TickerMode.valuesOf(
      tester.element(find.byKey(ValueKey(i), skipOffstage: false)),
    ).enabled;
    expect(enabled(0), isTrue);
    expect(enabled(3), isFalse);
    noteChatScrolled();
    controller.jumpTo(200);
    await tester.pump();
    expect(enabled(3), isFalse);
    await tester.pump(const Duration(milliseconds: 260));
    await tester.pump();
    expect(enabled(3), isTrue);
    expect(enabled(0), isFalse);
  });

  test(
    'preview decoding is bounded and nearby sizes reuse the same key',
    () async {
      final bytes = Uint8List(1);
      final panel = previewProvider(bytes, 5000, animated: false);
      expect((panel.width, panel.height), (1600, 1600));
      expect(panel.policy, ResizeImagePolicy.fit);
      expect(previewProvider(bytes, 5000, animated: true).height, 1024);
      Future<Object> key(int width) => previewProvider(
        bytes,
        width,
        animated: false,
      ).obtainKey(ImageConfiguration.empty);
      expect(await key(321), await key(334));
    },
  );

  testWidgets('a GIF entering during scrolling still paints its first frame', (
    tester,
  ) async {
    final bytes = base64Decode(
      'R0lGODdhJQAVAIEAAMgeHgAAAAAAAAAAACwAAAAAJQAVAEAILwABCBxIsKDBgwgTKlzIsKHDhxAjSpxIsaLFixgzatzIsaPHjyBDihxJsqRJkgEBADs=',
    );
    noteChatScrolled();
    await tester.pumpWidget(
      MaterialApp(home: chatPreviewImage(bytes, 120, fit: BoxFit.cover)),
    );
    expect(
      TickerMode.valuesOf(tester.element(find.byType(Image))).enabled,
      isFalse,
    );
    await pumpPreview(tester, previewProvider(bytes, 120, animated: true));
    await tester.pump();
    expect(tester.widget<RawImage>(find.byType(RawImage)).image, isNotNull);
    await tester.pump(const Duration(milliseconds: 260));
    expect(
      TickerMode.valuesOf(tester.element(find.byType(Image))).enabled,
      isTrue,
    );
  });
}
