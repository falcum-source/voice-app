import 'dart:async';
import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:destinova/device_secrets.dart';
import 'package:destinova/e2ee.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SharedPreferences prefs;
  late E2ee encryption;
  late String public;
  late String record;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    final pair = await X25519().newKeyPair();
    public = base64.encode((await pair.extractPublicKey()).bytes);
    record = jsonEncode({'private': base64.encode(await pair.extractPrivateKeyBytes()), 'public': public});
    SharedPreferences.setMockInitialValues({'e2ee.key': record, 'token': 'old-session', 'theme': 'dark'});
    prefs = await SharedPreferences.getInstance();
    await DeviceSecrets.migrate(prefs);
    encryption = E2ee(prefs);
    encryption.send = (method, path, [body]) async => switch (path) {
      '/api/me/keys' => {
        'key': {'publicKey': public},
      },
      '/api/me/chat-keys' => {'keys': []},
      _ => throw StateError(path),
    };
  });

  test('migration removes both plaintext records and restores only a verified pair', () async {
    expect(prefs.getKeys(), {'theme'});
    expect(await DeviceSecrets.read('token'), 'old-session');
    await encryption.start();
    expect(encryption.unlocked, isTrue);
    encryption.forget();
    expect(await DeviceSecrets.read('e2ee.key'), isNull);
    expect(encryption.unlocked, isFalse);
  });

  test('a different private key with the expected public label stays locked', () async {
    final other = await X25519().newKeyPair();
    await DeviceSecrets.save(
      'e2ee.key',
      jsonEncode({'private': base64.encode(await other.extractPrivateKeyBytes()), 'public': public}),
    );
    await encryption.start();
    expect(encryption.unlocked, isFalse);
    expect(encryption.needsPassword, isTrue);
    expect(await DeviceSecrets.read('e2ee.key'), isNull);
  });

  test('startup leaves the notification key available until sign-out', () async {
    final response = Completer<Map<String, dynamic>>();
    encryption.send = (method, path, [body]) => response.future;
    final start = encryption.start();
    expect(await DeviceSecrets.read('e2ee.key'), record);
    response.complete({
      'key': {'publicKey': public},
    });
    await start;
    expect(await DeviceSecrets.read('e2ee.key'), record);
    encryption.forget();
    expect(await DeviceSecrets.read('e2ee.key'), isNull);
  });

  test('late startup cannot restore a signed-out key', () async {
    final response = Completer<Map<String, dynamic>>();
    encryption.send = (method, path, [body]) => response.future;
    final start = encryption.start();
    encryption.forget();
    response.complete({
      'key': {'publicKey': public},
    });
    await start;
    expect(encryption.unlocked, isFalse);
    expect(await DeviceSecrets.read('e2ee.key'), isNull);
  });

  test('registration sends a wrapped key and saves no plaintext in preferences', () async {
    Map<String, dynamic>? uploaded;
    encryption.send = (method, path, [body]) async {
      if (method == 'PUT') uploaded = body;
      return {};
    };
    await encryption.start(password: 'test-password');
    expect(encryption.unlocked, isTrue);
    final local = jsonDecode((await DeviceSecrets.read('e2ee.key'))!);
    expect(uploaded!['publicKey'], local['public']);
    expect(base64.decode(uploaded!['privateKey']), hasLength(60));
    expect(jsonEncode(uploaded), isNot(contains(local['private'])));
    expect(prefs.containsKey('e2ee.key'), isFalse);
  });
}
