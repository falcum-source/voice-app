import 'dart:async';
import 'dart:ui' as ui;

import 'package:destinova/ui/framing_animation.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

class _Frame implements ui.FrameInfo {
  _Frame() {
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder);
    final picture = recorder.endRecording();
    image = picture.toImageSync(2, 2);
    picture.dispose();
  }
  @override
  late final ui.Image image;
  @override
  Duration get duration => const Duration(milliseconds: 40);
}

class _Codec implements ui.Codec {
  _Codec(this.frameCount);
  @override
  final int frameCount;
  @override
  int get repetitionCount => -1;
  bool disposed = false;
  final frames = <_Frame>[];
  int get live => frames.where((frame) => !frame.image.debugDisposed).length;
  Completer<void>? waiting;

  @override
  Future<ui.FrameInfo> getNextFrame() async {
    if (waiting != null) await waiting!.future;
    expectSync(disposed, isFalse);
    final frame = _Frame();
    frames.add(frame);
    return frame;
  }

  @override
  void dispose() {
    expectSync(disposed, isFalse);
    disposed = true;
  }
}

void main() {
  testWidgets('small animations reuse their frames and pause while hidden', (tester) async {
    final visible = ValueNotifier(true);
    final codec = _Codec(3);
    final animation = FramingAnimation(() async => codec, visible);
    await animation.load((_) {});
    expect(codec.disposed, isTrue);
    expect(codec.live, 3);
    final first = animation.value;
    visible.value = false;
    await tester.pump(const Duration(seconds: 1));
    expect(animation.value, same(first));
    visible.value = true;
    for (var i = 1; i <= 3; i++) {
      await tester.pump(const Duration(milliseconds: 40));
      expect(animation.value, same(codec.frames[i % 3].image));
    }
    expect(codec.frames.length, 3);
    animation.dispose();
    expect(codec.live, 0);
  });

  testWidgets('large previews keep two frames and wrap at frame 150', (tester) async {
    final visible = ValueNotifier(true);
    final codecs = <_Codec>[];
    final animation = FramingAnimation(
      () async {
        codecs.add(_Codec(200));
        return codecs.last;
      },
      visible,
      cacheBytes: 32,
    );
    await animation.load((_) {});
    await tester.pump();
    expect(codecs.single.live, 2);
    visible.value = false;
    await tester.pump(const Duration(seconds: 1));
    expect(codecs.single.frames.length, 2);
    visible.value = true;
    for (var i = 1; i <= 150; i++) {
      await tester.pump(const Duration(milliseconds: 40));
      expect(codecs.fold<int>(0, (n, c) => n + c.live), 2);
      expect(animation.value, same(codecs[i ~/ 150].frames[i % 150].image));
    }
    expect(codecs.first.disposed, isTrue);
    animation.dispose();
    expect(codecs.last.disposed, isTrue);
    expect(codecs.last.live, 0);
  });

  testWidgets('closing while a frame is decoding releases it once ready', (tester) async {
    final codec = _Codec(3);
    final visible = ValueNotifier(false);
    final animation = FramingAnimation(() async => codec, visible, cacheBytes: 1);
    await animation.load((_) {});
    codec.waiting = Completer<void>();
    visible.value = true;
    await tester.pump(const Duration(milliseconds: 80));
    animation.dispose();
    expect(codec.disposed, isFalse);
    codec.waiting!.complete();
    await tester.pump();
    expect(codec.disposed, isTrue);
    expect(codec.live, 0);
  });
}
