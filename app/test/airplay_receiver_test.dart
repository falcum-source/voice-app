import 'dart:async';
import 'dart:io';

import 'package:destinova/airplay_io.dart';
import 'package:destinova/airplay_receiver.dart';
import 'package:destinova/voice.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

class _Voice extends Fake with ChangeNotifier implements VoiceController {
  @override
  bool sharingScreen = false;

  void endShare() {
    sharingScreen = false;
    notifyListeners();
  }

  bool get watched => hasListeners;
}

class _Process extends Fake implements Process {
  final exit = Completer<int>();
  @override
  Future<int> get exitCode => exit.future;
}

class _Session extends Fake implements AirPlaySession {
  @override
  final _Process process = _Process();
  @override
  Future<void> get ready async {}
  int stops = 0;

  @override
  Future<void> stop() async {
    stops++;
    process.exit.complete(0);
  }
}

void main() {
  void refresh() {}

  late AirPlayReceiver receiver;
  late _Voice voice;
  late _Session session;
  setUp(() {
    receiver = AirPlayReceiver()..attach(refresh);
    voice = _Voice();
    session = _Session();
  });

  test('leaving without a local screen share stops the receiver', () async {
    await receiver.start(() async => session);
    receiver.detach(refresh, voice);
    expect(session.stops, 1);
    expect(voice.watched, isFalse);
  });

  test('leaving while live keeps AirPlay until the local share ends', () async {
    voice.sharingScreen = true;
    await receiver.start(() async => session);
    receiver.detach(refresh, voice);
    expect(session.stops, 0);
    voice.endShare();
    expect(session.stops, 1);
    expect(voice.watched, isFalse);
  });

  test('returning takes back the original receiver and allows manual stop', () async {
    voice.sharingScreen = true;
    await receiver.start(() async => session);
    receiver.detach(refresh, voice);
    receiver.attach(refresh);
    voice.endShare();
    expect(receiver.active, isTrue);
    expect(voice.watched, isFalse);
    await receiver.stop();
    expect(session.stops, 1);
  });

  test('ending a share during launch closes the late process', () async {
    voice.sharingScreen = true;
    final start = receiver.start(() async => session);
    receiver.detach(refresh, voice);
    voice.endShare();
    await start;
    expect(session.stops, 1);
    expect(receiver.active, isFalse);
  });

  test('unexpected receiver exit releases the background listener', () async {
    voice.sharingScreen = true;
    await receiver.start(() async => session);
    receiver.detach(refresh, voice);
    session.process.exit.complete(1);
    await session.process.exitCode;
    expect(receiver.active, isFalse);
    expect(voice.watched, isFalse);
  });
}
