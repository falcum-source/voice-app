// What the others in a call send reaches the whole window only when something it shows has changed: push to talk mutes
// and unmutes the microphone at every press, and everyone repeats what they said when someone joins.
import 'dart:convert';

import 'package:destinova/voice.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Peer extends Fake implements RemoteParticipant {
  _Peer(this.identity);
  @override
  final String identity;
}

class _You extends Fake implements LocalParticipant {
  @override
  String get identity => 'you';
}

class _Track extends Fake implements TrackPublication {
  _Track(this.source);
  @override
  final TrackSource source;
}

void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  late VoiceController voice;
  late int window, rings;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/mic', 'destinova/audioRoutes']) {
      messenger.setMockMethodCallHandler(MethodChannel(name),
          (call) async => call.method == 'getSources' ? <String, Object>{'sources': <Object>[]} : null);
    }
    window = rings = 0;
    voice = VoiceController()
      ..addListener(() => window++)
      ..speakers.addListener(() => rings++);
  });

  void says(String id, Map<String, Object?> state, {String topic = 'voice-state'}) =>
      voice.heard(DataReceivedEvent(participant: _Peer(id), data: utf8.encode(jsonEncode(state)), topic: topic));

  test('a talk key pressed by someone who says their own state only moves their ring', () {
    says('new', {'micOff': false, 'deafened': false});
    window = 0;
    voice.trackMuteChanged(_Peer('new'), _Track(TrackSource.microphone));
    voice.trackMuteChanged(_You(), _Track(TrackSource.microphone));
    expect((window, rings), (0, 2));
  });

  test('anything else that goes silent or comes back is shown', () {
    says('new', {'micOff': false, 'deafened': false});
    window = 0;
    // An older app says nothing itself: whether they're muted is read from their microphone.
    voice.trackMuteChanged(_Peer('old'), _Track(TrackSource.microphone));
    expect(window, 1);
    for (final source in [TrackSource.camera, TrackSource.screenShareVideo, TrackSource.screenShareAudio, TrackSource.unknown]) {
      window = 0;
      voice.trackMuteChanged(_Peer('new'), _Track(source));
      voice.trackMuteChanged(_You(), _Track(source));
      expect(window, 2, reason: '$source');
    }
    expect(rings, 0);
  });

  test('what someone repeats is shown once, and every change to it', () {
    final state = <String, Object?>{
      'micOff': false,
      'deafened': false,
      'watching': ['a', 'b'],
      'plays': ['h264'],
    };
    int shown(Map<String, Object?> change, {String id = 'peer'}) {
      window = 0;
      says(id, {...state, ...change});
      says(id, {...state, ...change});
      return window;
    }

    expect(shown({}), 1, reason: 'the first is news, whatever it says');
    expect(shown({}, id: 'other'), 1);
    expect(shown({}), 0);
    expect(shown({'watching': ['b', 'a']}), 0);
    expect(shown({'micOff': true}), 1);
    expect(shown({'deafened': true}), 1);
    expect(shown({'watching': ['a']}), 1);
    expect(shown({'watching': <String>[]}), 1);
    expect(shown({'plays': ['h264', 'h265']}), 1);
    expect(shown({'plays': null}), 1);
    expect(shown({}), 1);
    window = 0;
    says('peer', {'micOff': true}, topic: 'something-else');
    expect(window, 0);
  });
}
