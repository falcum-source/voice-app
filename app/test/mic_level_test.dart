import 'package:destinova/mic_chain.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('legacy Windows runner uses the channel until readings go stale', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    const channel = MethodChannel('destinova/mic');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(channel, null);
    });
    final readings = [
      {'heardAgo': -1, 'loudAgo': -1},
      {'heardAgo': 0, 'loudAgo': -1},
      {'heardAgo': 300, 'loudAgo': 310},
      {'heardAgo': 301, 'loudAgo': 311},
      {'heardAgo': 30},
    ];
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'loudness');
      return readings.removeAt(0);
    });
    for (final expected in [null, -1, 310, null, null]) {
      expect(await micLoudAgo(), expected);
    }
    expect(readings, isEmpty);
    messenger.setMockMethodCallHandler(channel, null);
    expect(await micLoudAgo(), isNull);
  });
}
