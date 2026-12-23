import 'dart:async';

import 'package:destinova/android_voice.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _channel = MethodChannel('destinova/voice');

class _Session {
  _Session(this.tester) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (call) async {
      if (call.method == 'inVoice') {
        actions.add('back ${call.arguments}');
      } else if (call.method == 'startCall') {
        final args = call.arguments as Map;
        calls.add(args['request'] as int);
        actions.add('call ${args['name']}');
        return startCall?.future ?? true;
      } else {
        expect(call.method, 'endCall');
        actions.add('end');
      }
      return null;
    });
    session = AndroidVoiceSession(
      onEnd: () async {
        actions.add('hang up');
        await session.stop();
      },
      foreground: ({required on, required name, required microphone}) async {
        actions.add(on ? 'start $name ${microphone ? 'mic' : 'listen'}' : 'stop $name');
        if (on) await startService?.future;
      },
    );
  }
  final WidgetTester tester;
  late final AndroidVoiceSession session;
  final actions = <String>[];
  final calls = <int>[];
  Completer<bool>? startCall;
  Completer<void>? startService;

  Future<void> start(String room, {bool game = false, bool mic = true}) =>
      session.start(name: room, gameAudio: game, microphone: mic);

  Future<void> native(String method, int call) async {
    final finished = Completer<void>();
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      _channel.name,
      _channel.codec.encodeMethodCall(MethodCall(method, call)),
      (_) => finished.complete(),
    );
    await finished.future;
  }
}

void main() {
  testWidgets('a hang-up while Android starts the call does not leave a service or headset call running', (
    tester,
  ) async {
    final voice = _Session(tester);
    voice.startCall = Completer<bool>();
    final joining = voice.start('one');
    await tester.pump();
    expect(voice.actions, ['back true', 'call one']);
    final leaving = voice.session.stop();
    expect(voice.session.phoneCall, isFalse);
    voice.startCall!.complete(true);
    await Future.wait([joining, leaving]);
    expect(voice.actions, ['back true', 'call one', 'back false', 'end']);
    expect(voice.session.phoneCall, isFalse);
  });

  testWidgets('changing rooms waits for a pending foreground service before starting the next one', (tester) async {
    final voice = _Session(tester);
    voice.startService = Completer<void>();
    final first = voice.start('one');
    await tester.pump();
    final leaving = voice.session.stop();
    final next = voice.start('two');
    await tester.pump();
    expect(voice.actions, ['back true', 'call one', 'start one mic', 'back false', 'back true']);
    voice.startService!.complete();
    await Future.wait([first, leaving, next]);
    expect(voice.actions.skip(5), ['end', 'stop one', 'call two', 'start two mic']);
    await voice.native('callEnded', voice.calls.first);
    expect(voice.session.phoneCall, isTrue);
    expect(voice.actions, isNot(contains('hang up')));
    await voice.native('callEnded', voice.calls.last);
    expect(voice.actions.skip(9), ['hang up', 'back false', 'stop two']);
    expect(voice.session.phoneCall, isFalse);
  });

  testWidgets('a rejected system call keeps the voice room and its notification', (tester) async {
    final voice = _Session(tester);
    await voice.start('team');
    await voice.native('callFailed', voice.calls.single);
    expect(voice.session.phoneCall, isFalse);
    expect(voice.actions, ['back true', 'call team', 'start team mic']);
    await voice.session.stop();
    expect(voice.actions.last, 'stop team');
  });

  testWidgets('a failed background service can be retried on unmute without another call', (tester) async {
    final voice = _Session(tester);
    voice.startService = Completer<void>();
    final first = voice.start('team', mic: false);
    await tester.pump();
    voice.startService!.completeError(StateError('Service unavailable'));
    await first;
    voice.startService = null;
    await voice.session.enableMicrophone();
    expect(voice.actions, ['back true', 'call team', 'start team listen', 'start team mic']);
    await voice.session.stop();
    expect(voice.actions.last, 'stop team');
  });

  testWidgets('only a failed start is retried when returning to the app', (tester) async {
    final voice = _Session(tester);
    voice.startService = Completer<void>();
    final first = voice.start('team');
    await tester.pump();
    voice.startService!.completeError(StateError('App in background'));
    await first;
    voice.startService = null;
    await Future.wait([voice.session.resume(), voice.session.resume()]);
    await voice.session.resume();
    expect(voice.actions, ['back true', 'call team', 'start team mic', 'start team mic']);
    await voice.session.stop();
    await voice.session.resume();
    expect(voice.actions.last, 'stop team');
  });

  testWidgets('a listener can enable the microphone without starting a second call', (tester) async {
    final voice = _Session(tester);
    await voice.start('team', mic: false);
    expect(voice.actions.last, 'start team listen');
    await voice.session.enableMicrophone();
    await voice.session.enableMicrophone();
    await voice.session.stop();
    expect(voice.actions, [
      'back true',
      'call team',
      'start team listen',
      'stop team',
      'start team mic',
      'back false',
      'end',
      'stop team',
    ]);
  });

  testWidgets('game audio uses only playback when muted and a late permission cannot revive a call', (tester) async {
    final voice = _Session(tester);
    await voice.start('game', mic: false, game: true);
    await voice.session.stop();
    await voice.session.enableMicrophone();
    expect(voice.actions, ['back true', 'start game listen', 'back false', 'stop game']);
    expect(voice.calls, isEmpty);
  });

  testWidgets('the phone hears the room and whether you can talk, and a start it refused is tried again', (tester) async {
    final asked = <Object?>[];
    var refuse = true;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (call) async {
      if (call.method == 'inVoice') return null;
      asked.add(call.arguments ?? call.method);
      if (refuse) throw PlatformException(code: 'ForegroundServiceStartNotAllowedException');
      return null;
    });
    final session = AndroidVoiceSession(onEnd: () async {});
    await session.start(name: 'team', gameAudio: true, microphone: true);
    refuse = false;
    await session.resume();
    await session.resume();
    await session.stop();
    await session.start(name: null, gameAudio: true, microphone: false);
    expect(asked, [
      {'title': 'In voice: team', 'microphone': true},
      {'title': 'In voice: team', 'microphone': true},
      'stopService',
      {'title': 'In voice', 'microphone': false},
    ]);
  });
}
