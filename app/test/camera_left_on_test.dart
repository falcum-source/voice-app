// Your camera only films while it's on for the others: one that couldn't be sent, or that was still starting, being
// changed or being sent again as you left or turned it off, is switched off, and the button says what is so.
// ignore_for_file: implementation_imports, invalid_use_of_internal_member
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_client/livekit_client.dart';

import 'fake_call.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const moment = Duration(milliseconds: 200);

  void room(String name, Future<void> Function(FakeCall call) body,
      {List<TargetPlatform> on = const [TargetPlatform.iOS, TargetPlatform.android, TargetPlatform.windows]}) {
    for (final platform in on) {
      test('$name (${platform.name})', () {
        final call = FakeCall(platform)..sends = true;
        return call.run(() async {
          await body(call);
          // Whatever happened, a camera goes on and off again after it.
          call
            ..publishing = null
            ..filming = null;
          if (!call.voice.connected) await call.join(id: 'after');
          if (call.voice.cameraOn) unawaited(call.voice.setCamera(false));
          await call.pass(moment);
          expect(call.on, isEmpty);
          final on = call.voice.setCamera(true);
          await call.pass(moment);
          expect(await on, isNull);
          expect(call.voice.cameraOn, isTrue);
          expect(call.on, hasLength(1));
          expect(call.sent.single.track!.id, call.on.single);
          await call.voice.setCamera(false);
          expect(call.voice.cameraOn, isFalse);
          expect(call.on, isEmpty);
          expect(call.sent, isEmpty);
        });
      });
    }
  }

  /// Turns it on for the others, as you start with in most of these.
  Future<void> filming(FakeCall call) async {
    final on = call.voice.setCamera(true);
    await call.pass(moment);
    expect(await on, isNull);
    expect(call.voice.cameraOn, isTrue);
    expect(call.on, hasLength(1));
  }

  Future<void> away(FakeCall call) async {
    for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      binding.handleAppLifecycleStateChanged(state);
    }
    await call.pass(moment);
  }

  Future<void> back(FakeCall call) async {
    for (final state in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      binding.handleAppLifecycleStateChanged(state);
    }
    await call.pass(moment);
  }

  const phones = [TargetPlatform.iOS, TargetPlatform.android];
  tearDown(() => binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed));

  // Starting.
  room('refused by the voice server', (call) async {
    call.publishing = () async => throw TrackPublishException('refused');
    final said = call.voice.setCamera(true);
    await call.pass(moment);
    expect(await said, 'Couldn’t turn your camera on.');
    expect(call.voice.cameraOn, isFalse);
    expect(call.cameras, hasLength(1));
    expect(call.on, isEmpty);
  });

  room('it does not start, or gives no picture', (call) async {
    call.filming = () async =>
        throw PlatformException(code: 'getUserMedia', message: 'getUserMedia(): The camera could not start');
    final said = call.voice.setCamera(true);
    await call.pass(moment);
    expect(await said, 'Your camera couldn’t start. Another app may be using it.');
    expect(call.voice.cameraOn, isFalse);
    expect(call.sent, isEmpty);
  });

  // A phone has no list of cameras to pick from. Linux stands for the website here.
  const listed = [TargetPlatform.windows, TargetPlatform.linux];
  bool picked(Map asked) => '$asked'.contains('desk camera');

  room('the connection drops as the camera you picked goes out', on: listed, (call) async {
    call.voice.cameraId = 'desk camera';
    var times = 0;
    call.publishing = () async {
      if (times++ == 0) throw TrackPublishException();
    };
    final said = call.voice.setCamera(true);
    await call.pass(moment);
    expect(await said, isNull);
    expect(call.voice.cameraOn, isTrue);
    expect(call.cameras, hasLength(2));
    expect(call.cameras.values.map(picked), everyElement(isTrue), reason: 'it did open, so no other one films');
    expect(call.on, [call.cameras.keys.last]);
  });

  room('the camera you picked is unplugged', on: listed, (call) async {
    call.voice.cameraId = 'desk camera';
    var times = 0;
    call.filming = () async {
      if (times++ == 0) throw PlatformException(code: 'getUserMedia', message: 'getUserMedia(): No such camera');
    };
    final said = call.voice.setCamera(true);
    await call.pass(moment);
    expect(await said, isNull);
    expect(call.voice.cameraOn, isTrue);
    expect(call.cameras.values.map(picked), [false], reason: 'the default one instead');
  });

  for (final (what, end) in <(String, Future<void> Function(FakeCall call))>[
    ('hung up', (call) async => unawaited(call.voice.leave())),
    ('moved to another room', (call) async {
      unawaited(call.voice.leave(switching: true));
      await call.join(id: 'two');
    }),
    ('muted by a moderator', (call) => call.silence(true)),
    ('removed from the call', (call) => call.remove()),
  ]) {
    Future<void> after(FakeCall call) async {
      expect(call.voice.cameraOn, isFalse, reason: what);
      expect(call.on, isEmpty, reason: what);
      await call.silence(false);
    }

    room('$what while the camera opens', (call) async {
      final opens = Completer<void>();
      call.filming = () => opens.future;
      final said = call.voice.setCamera(true);
      await call.pass(moment);
      await end(call);
      await call.pass(moment);
      opens.complete();
      await call.pass(moment);
      await said;
      expect(call.cameras, hasLength(1));
      await after(call);
    });

    room('$what while the voice server is asked', (call) async {
      final asked = Completer<void>();
      call.publishing = () => asked.future;
      final said = call.voice.setCamera(true);
      await call.pass(moment);
      expect(call.on, hasLength(1));
      await end(call);
      await call.pass(moment);
      expect(call.on, isEmpty, reason: 'its light goes off at once, not once the server gives up');
      asked.complete();
      await call.pass(moment);
      await said;
      expect(call.cameras, hasLength(1));
      await after(call);
    });

    room('$what while changing cameras', (call) async {
      await filming(call);
      final opens = Completer<void>();
      call.filming = () => opens.future;
      final change = call.voice.switchCamera();
      await call.pass(moment);
      expect(call.on, isEmpty, reason: 'the first one closes before the next opens');
      await end(call);
      await call.pass(moment);
      opens.complete();
      await call.pass(moment);
      await change;
      expect(call.cameras, hasLength(2));
      await after(call);
    });

    room('$what while it is sent again after a lost connection', (call) async {
      await filming(call);
      final asked = Completer<void>();
      call.publishing = () => asked.future;
      await call.reconnect(full: true);
      expect(call.voice.cameraOn, isTrue, reason: 'it films on');
      await end(call);
      await call.pass(moment);
      expect(call.on, isEmpty);
      asked.complete();
      await call.pass(moment);
      await after(call);
    });
  }

  room('left while the phone asks whether it may film', (call) async {
    final asked = Completer<void>();
    call.permitting = () => asked.future;
    final said = call.voice.setCamera(true);
    await call.pass(moment);
    unawaited(call.voice.leave());
    await call.pass(moment);
    asked.complete();
    await call.pass(moment);
    expect(await said, isNull);
    expect(call.cameras, isEmpty, reason: 'no camera opens for a call you left');
  }, on: [TargetPlatform.android]);

  room('the picked camera is gone and you left: no other one opens', (call) async {
    call.voice.cameraId = 'picked';
    final opens = Completer<void>();
    call.filming = () => opens.future;
    final said = call.voice.setCamera(true);
    await call.pass(moment);
    unawaited(call.voice.leave());
    await call.pass(moment);
    call.filming = null;
    opens.completeError(TrackCreateException('NotReadableError'));
    await call.pass(moment);
    await said;
    expect(call.cameras, isEmpty);
  }, on: [TargetPlatform.windows]);

  room('the picked camera is gone: the default one films', (call) async {
    call.voice.cameraId = 'picked';
    var asked = 0;
    call.filming = () async {
      if (asked++ == 0) throw TrackCreateException('NotReadableError');
    };
    await filming(call);
    expect(call.cameras.values.single['optional'], isNull);
  }, on: [TargetPlatform.windows]);

  // Off and on, and changing.
  room('turned off while changing cameras', (call) async {
    await filming(call);
    final opens = Completer<void>();
    call.filming = () => opens.future;
    final change = call.voice.switchCamera();
    await call.pass(moment);
    final off = call.voice.setCamera(false);
    await call.pass(moment);
    await off;
    expect(call.voice.cameraOn, isFalse);
    opens.complete();
    await call.pass(moment);
    await change;
    expect(call.voice.cameraOn, isFalse);
    expect(call.on, isEmpty);
  });

  room('turned off and on again while changing cameras', (call) async {
    await filming(call);
    final opens = Completer<void>();
    call.filming = () => opens.future;
    final change = call.voice.switchCamera();
    await call.pass(moment);
    unawaited(call.voice.setCamera(false));
    await call.pass(moment);
    final on = call.voice.setCamera(true);
    await call.pass(moment);
    opens.complete();
    await call.pass(moment);
    await change;
    expect(await on, isNull);
    expect(call.voice.cameraOn, isTrue);
    expect(call.on, hasLength(1));
    expect(call.sent.single.track!.id, call.on.single);
    expect(call.cameras[call.on.single]!['facingMode'], 'environment');
  });

  room('the other camera does not start', (call) async {
    final said = <String>[];
    call.voice.onMicError = said.add;
    await filming(call);
    call.filming = () async => throw PlatformException(code: 'getUserMedia', message: 'could not start');
    final change = call.voice.switchCamera();
    await call.pass(moment);
    await change;
    expect(call.voice.cameraOn, isFalse, reason: 'the first one is off already');
    expect(call.on, isEmpty);
    expect(said, ['Your camera couldn’t start. Another app may be using it.']);
    expect(call.voice.frontCamera, isTrue, reason: 'the button to change is on your picture: back to what works');
  });

  for (final times in [2, 3, 6]) {
    room('front to back $times times quickly', (call) async {
      await filming(call);
      var open = 0, most = 0;
      call.filming = () async {
        most = most < ++open ? open : most;
        await Future<void>.delayed(const Duration(milliseconds: 500));
        open--;
      };
      for (var i = 0; i < times; i++) {
        unawaited(call.voice.switchCamera());
        await call.pass(const Duration(milliseconds: 50));
      }
      await call.pass(const Duration(seconds: 8));
      expect(most, 1, reason: 'one opens at a time');
      expect(call.voice.cameraOn, isTrue);
      expect(call.on, hasLength(1));
      expect(call.sent.single.track!.id, call.on.single);
      expect(call.voice.frontCamera, times.isEven);
      expect(call.cameras[call.on.single]!['facingMode'], times.isEven ? 'user' : 'environment');
    }, on: phones);
  }

  room('picking two other cameras one after the other', (call) async {
    await filming(call);
    call.filming = () => Future<void>.delayed(const Duration(milliseconds: 500));
    for (final id in ['one', 'two']) {
      unawaited(call.voice.setCameraDevice(MediaDevice(id, id, 'videoinput', null)));
      await call.pass(const Duration(milliseconds: 50));
    }
    await call.pass(const Duration(seconds: 3));
    expect(call.voice.cameraOn, isTrue);
    expect(call.on, hasLength(1));
    expect(call.cameras[call.on.single]!['optional'], [{'sourceId': 'two'}]);
  }, on: [TargetPlatform.windows]);

  room('picking another camera while the first starts', (call) async {
    call.voice.cameraId = 'one';
    call.filming = () => Future<void>.delayed(const Duration(milliseconds: 500));
    final on = call.voice.setCamera(true);
    await call.pass(moment);
    unawaited(call.voice.setCameraDevice(const MediaDevice('two', 'two', 'videoinput', null)));
    await call.pass(const Duration(seconds: 3));
    expect(await on, isNull);
    expect(call.voice.cameraOn, isTrue);
    expect(call.on, hasLength(1));
    expect(call.cameras[call.on.single]!['optional'], [{'sourceId': 'two'}]);
  }, on: [TargetPlatform.windows]);

  // A lost connection.
  room('turned off while it is sent again after a lost connection', (call) async {
    await filming(call);
    final asked = Completer<void>();
    call.publishing = () => asked.future;
    await call.reconnect(full: true);
    unawaited(call.voice.setCamera(false));
    await call.pass(moment);
    expect(call.on, isEmpty);
    expect(call.voice.cameraOn, isFalse);
    asked.complete();
    await call.pass(moment);
    expect(call.voice.cameraOn, isFalse, reason: 'not on for the others either');
    expect(call.sent, isEmpty);
  });

  room('not taken any more after a lost connection', (call) async {
    await filming(call);
    call.publishing = () async => throw TrackPublishException('timeout');
    await call.reconnect(full: true);
    await call.pass(moment);
    expect(call.voice.cameraOn, isFalse);
    expect(call.on, isEmpty);
  });

  room('changing cameras as the connection comes back', (call) async {
    await filming(call);
    final opens = Completer<void>();
    call.filming = () => opens.future;
    final change = call.voice.switchCamera();
    await call.pass(moment);
    await call.reconnect(full: true);
    opens.complete();
    await call.pass(moment);
    await change;
    expect(call.voice.cameraOn, isTrue);
    expect(call.on, hasLength(1));
    expect(call.sent.single.track!.id, call.on.single);
  }, on: phones);

  // Android closes a camera beside the app, which goes on.
  room('the next camera opens once the one before has closed', (call) async {
    await filming(call);
    var closed = Completer<void>();
    call.closing = () => closed.future;
    // On in the next call straight away.
    unawaited(call.voice.leave(switching: true));
    await call.join(id: 'two');
    expect(call.voice.connected, isTrue, reason: 'the camera holds nothing else up');
    final on = call.voice.setCamera(true);
    await call.pass(moment);
    expect(call.cameras, hasLength(1));
    closed.complete();
    await call.pass(moment);
    expect(await on, isNull);
    expect(call.cameras, hasLength(2));
    expect(call.on, hasLength(1));

    // Front to back.
    closed = Completer<void>();
    final change = call.voice.switchCamera();
    await call.pass(moment);
    expect(call.cameras, hasLength(2));
    closed.complete();
    await call.pass(moment);
    await change;
    expect(call.cameras, hasLength(3));

    // One that never says it has closed doesn't keep the next one off for good.
    closed = Completer<void>();
    unawaited(call.voice.leave(switching: true));
    await call.join(id: 'three');
    final after = call.voice.setCamera(true);
    await call.pass(const Duration(seconds: 11));
    expect(await after, isNull);
    expect(call.cameras, hasLength(4));
    call.closing = null;
  }, on: [TargetPlatform.android]);

  // Another app on the phone.
  room('another app comes in front while the camera starts, is changed, or is sent again', (call) async {
    final opens = Completer<void>();
    call.filming = () => opens.future;
    final on = call.voice.setCamera(true);
    await call.pass(moment);
    await away(call);
    opens.complete();
    await call.pass(moment);
    await on;
    expect(call.voice.cameraOn, isFalse);
    expect(call.on, isEmpty);
    await back(call);
    expect(call.voice.cameraOn, isFalse, reason: 'you turn it on again yourself');

    call.filming = null;
    await filming(call);
    final flips = Completer<void>();
    call.filming = () => flips.future;
    final change = call.voice.switchCamera();
    await call.pass(moment);
    await away(call);
    flips.complete();
    await call.pass(moment);
    await change;
    expect(call.voice.cameraOn, isFalse);
    expect(call.on, isEmpty);
    await back(call);

    call.filming = null;
    await filming(call);
    final asked = Completer<void>();
    call.publishing = () => asked.future;
    await call.reconnect(full: true);
    await away(call);
    expect(call.on, isEmpty);
    asked.complete();
    await call.pass(moment);
    expect(call.voice.cameraOn, isFalse);
    expect(call.on, isEmpty);
    await back(call);
  }, on: phones);
}
