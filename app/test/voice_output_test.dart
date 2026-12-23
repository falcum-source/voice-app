// ignore_for_file: implementation_imports, invalid_use_of_internal_member
import 'package:destinova/api.dart';
import 'package:destinova/voice.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:livekit_client/src/proto/livekit_models.pb.dart' as lk;
import 'package:shared_preferences/shared_preferences.dart';

class _Api extends Api {
  _Api() : super('https://test.invalid');

  @override
  Future<VoicePass> voicePass(String roomId) async => VoicePass('url', 'token', roomId);
}

/// A call without a server: it's connected at once.
class _Room extends Room {
  _Room(RoomOptions options, this.connected) : super(roomOptions: options);
  final void Function() connected;
  LocalParticipant? _me;

  @override
  LocalParticipant? get localParticipant => _me;

  @override
  ConnectionState get connectionState => _me == null ? ConnectionState.disconnected : ConnectionState.connected;

  @override
  Future<void> connect(
    String url,
    String token, {
    ConnectOptions? connectOptions,
    @Deprecated('') RoomOptions? roomOptions,
    @Deprecated('') FastConnectOptions? fastConnectOptions,
  }) async {
    _me = await LocalParticipant.createFromInfo(room: this, info: lk.ParticipantInfo(sid: 'sid', identity: 'me'));
    connected();
  }

  @override
  Future<void> disconnect() async {}
}

/// Which speakers or headphones a call in the Windows app plays on.
void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  final calls = <String>[]; // since the call connected
  late List<String> there; // the sound outputs the voice engine has
  late String windowsDefault;
  late VoiceController voice;

  setUp(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    calls.clear();
    there = ['speakers', 'headset'];
    windowsDefault = 'headset';
    SharedPreferences.setMockInitialValues({});
    for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/mic', 'destinova/desktop']) {
      messenger.setMockMethodCallHandler(MethodChannel(name), (call) async {
        final args = call.arguments;
        switch (call.method) {
          case 'defaultDeviceId' when (args as Map)['input'] == 0:
            return windowsDefault;
          case 'outputDevice':
            return {'formFactor': 1, 'name': 'Speakers'};
          case 'getSources':
            calls.add('list');
            return {
              'sources': [
                for (final id in there) {'deviceId': id, 'label': id, 'kind': 'audiooutput', 'groupId': ''},
              ],
            };
          case 'selectAudioOutput':
            final id = (args as Map)['deviceId'] as String;
            calls.add('play on $id');
            if (!there.contains(id)) throw PlatformException(code: 'Bad Arguments', message: 'Not found device id: $id');
          case 'getUserMedia':
            throw PlatformException(code: 'test', message: 'no microphone here');
        }
        return null;
      });
    }
    await Hardware.instance.enumerateDevices(); // it lists them once by itself when it's made
    voice = VoiceController()..makeRoom = (options) => _Room(options, calls.clear);
    voice.processing = voice.processing.copyWith(noiseEngine: 1); // without the model that is downloaded first
  });

  tearDown(() async {
    await voice.leave();
    debugDefaultTargetPlatformOverride = null;
  });

  Future<void> join() async {
    await voice.join(_Api(), groupId: 'group', roomId: 'one', roomName: 'one', gameAudio: false);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(voice.connected, isTrue);
  }

  test("a call plays on Windows' default without listing every device", () async {
    await join();
    expect(calls, ['play on headset']);
    expect(Hardware.instance.selectedAudioOutput?.deviceId, 'headset');
    // It's known now: looking again finds nothing to change.
    calls.clear();
    await voice.checkHeadphones();
    expect(calls.where((c) => c.startsWith('play')), isEmpty);
  });

  test('a call plays on the output picked in Settings', () async {
    voice.outputId = 'speakers';
    await join();
    expect(calls, ['play on speakers']);
  });

  test("an output that isn't there is left alone, and taken once it's back", () async {
    final before = Hardware.instance.selectedAudioOutput = const MediaDevice('speakers', 'speakers', 'audiooutput', '');
    there = ['speakers'];
    await join();
    expect(calls, ['play on headset']);
    expect(Hardware.instance.selectedAudioOutput, before);
    // Not taken for the one in use: the next look at the devices tries again.
    there = ['speakers', 'headset'];
    calls.clear();
    await voice.checkHeadphones();
    expect(calls, contains('play on headset'));
  });

  test('no default at all changes nothing', () async {
    windowsDefault = '';
    await join();
    expect(calls, isEmpty);
  });
}
