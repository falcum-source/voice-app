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

  test('joining asks for everyone\'s sound, also past one the browser refuses, and makes no audio engine for it', () async {
    final asked = <String>[];
    web.HTMLAudioElement person(String name, {bool refused = false}) {
      final audio = web.HTMLAudioElement();
      audio['play'] = (() {
        asked.add(name);
        return (refused ? Future<JSAny?>.error(StateError('a click first')) : Future<JSAny?>.value()).toJS;
      }).toJS;
      return audio;
    }

    final container = web.HTMLDivElement()
      ..id = 'livekit_audio_container'
      ..append(person('refused', refused: true))
      ..append(person('second'))
      ..append(person('third'));
    final chat = person('a voice message in a chat');
    web.document.body!
      ..append(container)
      ..append(chat);
    final engine = globalContext['AudioContext'] as JSFunction;
    var engines = 0;
    globalContext['AudioContext'] = (() {
      engines++;
      return engine.callAsConstructor<JSObject>();
    }).toJS;
    addTearDown(() {
      globalContext['AudioContext'] = engine;
      container.remove();
      chat.remove();
    });

    expect(playCallSound(), isTrue);
    expect(asked, ['refused', 'second', 'third']);
    expect(engines, 0);
    // The refusal arrives before the test is over: nothing is thrown.
    await Future<void>.delayed(Duration.zero);
    container.remove();
    expect(playCallSound(), isTrue);
    expect(asked, hasLength(3));
  });

  test('Safari and a phone\'s browser keep LiveKit\'s own way', () {
    final navigator = globalContext['navigator'] as JSObject;
    void browser(String vendor, String agent) {
      for (final (name, value) in [('vendor', vendor), ('userAgent', agent)]) {
        (globalContext['Object'] as JSObject).callMethod<JSAny?>(
          'defineProperty'.toJS,
          navigator,
          name.toJS,
          JSObject()
            ..['value'] = value.toJS
            ..['configurable'] = true.toJS,
        );
      }
    }

    // Its own again after the test.
    addTearDown(() {
      navigator.delete('vendor'.toJS);
      navigator.delete('userAgent'.toJS);
    });
    browser('Apple Computer, Inc.', 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) Version/26.0 Safari/605.1.15');
    expect(playCallSound(), isFalse);
    browser('Apple Computer, Inc.', 'Mozilla/5.0 (iPhone; CPU iPhone OS 26_0 like Mac OS X) FxiOS/143.0 Safari/605.1.15');
    expect(playCallSound(), isFalse);
    browser('Google Inc.', 'Mozilla/5.0 (Linux; Android 10; K) Chrome/143.0.0.0 Mobile Safari/537.36');
    expect(playCallSound(), isFalse);
    browser('', 'Mozilla/5.0 (Android 15; Mobile; rv:150.0) Gecko/150.0 Firefox/150.0');
    expect(playCallSound(), isFalse);
    browser('', 'Mozilla/5.0 (X11; Linux x86_64; rv:150.0) Gecko/20100101 Firefox/150.0');
    expect(playCallSound(), isTrue);
  });
}
