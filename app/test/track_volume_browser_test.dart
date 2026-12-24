@TestOn('browser')
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:destinova/track_volume_web.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:web/web.dart' as web;

class _Track extends Fake implements RemoteAudioTrack {
  @override
  String getCid() => 'volume-test';
}

void main() {
  test('a boost that is still starting cannot undo a later mute or volume change', () async {
    final track = _Track();
    final context = web.AudioContext();
    final original = context.createMediaStreamDestination().stream;
    final element = web.HTMLAudioElement()
      ..id = 'livekit_audio_${track.getCid()}'
      ..srcObject = original;
    web.document.body!.append(element);
    addTearDown(() async {
      forgetTrackVolumes();
      element.remove();
      await context.close().toDart;
    });

    for (final latest in [0.0, .35]) {
      final starting = setTrackVolume(track, 2);
      await setTrackVolume(track, latest);
      await starting;
      expect(element.volume, closeTo(latest, .0001));
      expect(element.srcObject, original);
    }
    await setTrackVolume(track, 2);
    expect(element.volume, 1);
    await setTrackVolume(track, 0);
    expect(element.volume, 0);
    expect(element.srcObject, original);

    final pending = setTrackVolume(track, 2);
    forgetTrackVolumes();
    await pending;
    expect(element.volume, 0);
    expect(element.srcObject, original);
  });

  test('a video in the browser\'s own small window is seen, whatever the tab says', () {
    final document = globalContext['document'] as JSObject;
    expect(videoPoppedOut(), isFalse);
    JSAny? shown = web.HTMLVideoElement();
    (globalContext['Object'] as JSObject).callMethod<JSAny?>(
      'defineProperty'.toJS,
      document,
      'pictureInPictureElement'.toJS,
      JSObject()
        ..['get'] = (() => shown).toJS
        ..['configurable'] = true.toJS,
    );
    // The browser's own again after the test.
    addTearDown(() => document.delete('pictureInPictureElement'.toJS));
    expect(videoPoppedOut(), isTrue);
    shown = null;
    expect(videoPoppedOut(), isFalse);
  });
}
