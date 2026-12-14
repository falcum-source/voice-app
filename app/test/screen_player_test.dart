import 'package:destinova/voice.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show MediaStreamTrack;
import 'package:livekit_client/livekit_client.dart' show VideoTrack;
import 'package:shared_preferences/shared_preferences.dart';

class _MediaTrack extends Fake implements MediaStreamTrack {
  _MediaTrack(this.id);
  @override
  final String id;
}

class _Video extends Fake implements VideoTrack {
  _Video(String id) : mediaStreamTrack = _MediaTrack(id);
  @override
  final MediaStreamTrack mediaStreamTrack;
}

class _Voice extends VoiceController {
  @override
  final screens = <SharedScreen>[];

  void refresh() => notifyListeners();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('destinova/screenPlayer');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  test('Only watched remote shares reach the system player, including replacement tracks', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    SharedPreferences.setMockInitialValues({});
    // LiveKit enumerates devices when the voice controller starts.
    const rtc = MethodChannel('FlutterWebRTC.Method');
    messenger.setMockMethodCallHandler(rtc, (call) async => call.method == 'getSources' ? {'sources': []} : null);
    final changes = <String?>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'watch');
      changes.add(call.arguments as String?);
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(rtc, null);
      messenger.setMockMethodCallHandler(channel, null);
      debugDefaultTargetPlatformOverride = null;
    });

    final voice = _Voice();
    voice.screens.addAll([
      SharedScreen(id: 'me', name: 'Me', track: _Video('local'), isYou: true),
      SharedScreen(id: 'a', name: 'A', track: _Video('one'), isYou: false),
      SharedScreen(id: 'b', name: 'B', track: _Video('two'), isYou: false),
    ]);
    voice.refresh();
    voice.watch('me');
    voice.watch('a');
    voice.refresh();
    voice.watch('b');
    voice.preferScreen('a');
    voice.screens[1] = SharedScreen(id: 'a', name: 'A', track: _Video('replacement'), isYou: false);
    voice.refresh();
    voice.stopWatching('a');
    voice.screens.clear();
    voice.refresh();
    await messenger.platformMessagesFinished;
    expect(changes, ['one', 'two', 'one', 'replacement', 'two', null]);
  });
}
