import 'package:destinova/api.dart';
import 'package:destinova/push.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _PushApi implements Api {
  @override
  String? token = 'session';
  bool enabled = false;
  int saves = 0;

  @override
  Future<bool> savePushToken(String token, {bool sandbox = false}) async {
    saves++;
    return enabled;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('iOS renews unchanged tokens after resume and recovers when APNs returns', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    const channel = MethodChannel('destinova/push');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var registrations = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'register') registrations++;
      return null;
    });
    addTearDown(() {
      channel.setMethodCallHandler(null);
      messenger.setMockMethodCallHandler(channel, null);
      debugDefaultTargetPlatformOverride = null;
    });
    var now = DateTime.utc(2026);
    final api = _PushApi();
    final push = Push(api, now: () => now);
    Future<void> token() async {
      await messenger.handlePlatformMessage(channel.name,
          channel.codec.encodeMethodCall(const MethodCall('token', 'device')), (_) {});
    }

    await push.set(true);
    await token();
    expect(push.active, isFalse);
    api.enabled = true;
    await push.set(true);
    expect(registrations, 1);
    now = now.add(const Duration(minutes: 1));
    await push.set(true);
    await token();
    expect(push.active, isTrue);
    expect(api.saves, 2);
    now = now.add(const Duration(minutes: 1));
    await push.set(true);
    await token();
    expect(api.saves, 3);
    push.signedOut();
    await token();
    expect(api.saves, 3);
    expect(push.active, isFalse);
  });
}
