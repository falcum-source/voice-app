import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:destinova/api.dart';
import 'package:destinova/device_secrets.dart';
import 'package:destinova/e2ee.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _password = 'a test pass phrase 🔐';

Future<Map<String, dynamic>> _stored() async {
  final pair = await X25519().newKeyPair();
  final salt = SecretKeyData.random(length: 16).bytes;
  final private = await pair.extractPrivateKeyBytes();
  final lock = await Pbkdf2(
    macAlgorithm: Hmac.sha256(),
    iterations: 2000,
    bits: 256,
  ).deriveKeyFromPassword(password: _password, nonce: salt);
  final box = await AesGcm.with256bits().encrypt(private, secretKey: lock);
  return {
    'publicKey': base64.encode((await pair.extractPublicKey()).bytes),
    'privateKey': base64.encode(box.concatenation()),
    'salt': base64.encode(salt),
    'iterations': 2000,
  };
}

/// [key] locked for [publicKey] as the app does it (a one-time key pair, X25519 and HKDF).
Future<String> _lock(List<int> key, String publicKey) async {
  final oneTime = await X25519().newKeyPair();
  final oneTimePublic = (await oneTime.extractPublicKey()).bytes;
  final recipient = base64.decode(publicKey);
  final lock = await Hkdf(hmac: Hmac.sha256(), outputLength: 32).deriveKey(
    secretKey: await X25519().sharedSecretKey(
      keyPair: oneTime,
      remotePublicKey: SimplePublicKey(recipient, type: KeyPairType.x25519),
    ),
    nonce: [...oneTimePublic, ...recipient],
    info: utf8.encode('destinova chat key'),
  );
  return base64.encode([...oneTimePublic, ...(await AesGcm.with256bits().encrypt(key, secretKey: lock)).concatenation()]);
}

Future<String> _scramble(String chat, List<int> key, String text) async => base64.encode(
  (await AesGcm.with256bits().encrypt(
    utf8.encode(text),
    secretKey: SecretKey(key),
    aad: utf8.encode('destinova:$chat'),
  )).concatenation(),
);

Map<String, dynamic> _members(String? publicKey) => {
  'members': [
    {'id': 'me', 'publicKey': publicKey},
  ],
  'keys': [],
  'version': 0,
};

void main() {
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
  });

  test('a message and file survive restart, require the correct password on a new device and stay bound to the conversation', () async {
    final prefs = await SharedPreferences.getInstance();
    Map<String, dynamic>? stored;
    Map<String, dynamic>? wrapped;
    E2ee device(SharedPreferences? settings) {
      final keys = E2ee(settings);
      keys.send = (method, path, [body]) async {
        if (path == '/api/me/keys') {
          if (method == 'PUT') stored = body!;
          return {'key': stored};
        }
        if (path == '/api/me/chat-keys') {
          return {
            'keys': [?wrapped],
          };
        }
        if (path == '/api/dms/different/keys') return _members(null);
        expect(path, '/api/dms/chat/keys');
        if (method == 'POST') {
          final copy = (body!['keys'] as List).single;
          wrapped = {'chatId': 'chat', 'version': body['version'], 'key': copy['key']};
        }
        return {
          ..._members(stored!['publicKey'] as String),
          'version': wrapped?['version'] ?? 0,
          'keys': [?wrapped],
        };
      };
      return keys;
    }

    final writer = device(prefs);
    await writer.start(password: _password);
    expect(stored!['iterations'], 310000);
    expect(writer.unlocked, isTrue);
    final key = (await writer.keyToSend('chat'))!;
    final cipher = await writer.encryptText('chat', key, 'Test message');
    final original = Uint8List.fromList(List.generate(70000, (i) => i % 251));
    final encrypted = await writer.encryptBytes('chat', key, original);
    expect(cipher, isNot(contains('Test message')));
    expect(encrypted.length, original.length + 28);
    final reopened = device(prefs);
    await reopened.start();
    expect(reopened.unlocked, isTrue);
    expect(await reopened.decryptText('chat', 1, cipher), 'Test message');
    expect(await reopened.openPicture('chat', 1, encrypted), orderedEquals(original));
    expect(await reopened.decryptText('different', 1, cipher), isNull);
    final fresh = device(null);
    await fresh.start();
    expect(fresh.needsPassword, isTrue);
    expect(await fresh.unlockWith('wrong'), isFalse);
    expect(fresh.unlocked, isFalse);
    expect(await fresh.unlockWith(_password), isTrue);
    expect(await fresh.decryptText('chat', 1, cipher), 'Test message');
    expect(await fresh.openPicture('chat', 1, encrypted), orderedEquals(original));
    fresh.forget();
    reopened.forget();
    writer.forget();
    expect(await writer.decryptText('chat', 1, cipher), isNull);
  });

  test('a damaged private key is never shared with notification previews or used for new chat keys', () async {
    final prefs = await SharedPreferences.getInstance();
    final keys = E2ee(prefs);
    keys.forget();
    final stored = await _stored();
    await DeviceSecrets.save(
      'e2ee.key',
      jsonEncode({'public': stored['publicKey'], 'private': base64.encode(Uint8List(32))}),
    );
    keys.send = (method, path, [body]) async => path == '/api/me/keys' ? {'key': stored} : {'keys': []};
    await keys.start();
    expect(await DeviceSecrets.read('e2ee.key'), isNull);
    expect(keys.unlocked, isFalse);
    expect(keys.needsPassword, isTrue);
    expect(prefs.containsKey('e2ee.key'), isFalse);
    expect(await keys.unlockWith(_password), isTrue);
    expect(jsonDecode((await DeviceSecrets.read('e2ee.key'))!)['public'], stored['publicKey']);
    expect(keys.unlocked, isTrue);
    keys.forget();
  });

  for (final count in [3, 12]) {
    test('$count conversation keys all open, except a damaged one', () async {
      final keys = E2ee(null);
      final stored = await _stored();
      final secrets = [for (var i = 0; i < count; i++) SecretKeyData.random(length: 32).bytes];
      final locked = [
        for (final (i, secret) in secrets.indexed)
          {'chatId': 'chat$i', 'version': i + 1, 'key': await _lock(secret, stored['publicKey'] as String)},
      ];
      final bytes = base64.decode(locked[1]['key'] as String);
      bytes[40] ^= 1;
      locked[1]['key'] = base64.encode(bytes);
      locked[2]['key'] = 'not a key';
      final asked = <String>[];
      keys.send = (method, path, [body]) async {
        asked.add(path);
        if (path == '/api/me/keys') return {'key': stored};
        if (path == '/api/me/chat-keys') return {'keys': locked};
        throw ApiException(404, 'Not found.');
      };
      expect(await keys.unlockWith(_password), isTrue);
      asked.clear();
      for (final (i, secret) in secrets.indexed) {
        final cipher = await _scramble('chat$i', secret, 'Message $i');
        expect(await keys.decryptText('chat$i', i + 1, cipher), i == 1 || i == 2 ? isNull : 'Message $i');
      }
      // Only the two that couldn't be opened are looked up one by one.
      expect(asked, ['/api/dms/chat1/keys', '/api/dms/chat2/keys']);
      // Loading them again (the next start in the same app) opens nothing twice and loses nothing.
      await keys.loadChatKeys();
      expect(await keys.decryptText('chat0', 1, await _scramble('chat0', secrets.first, 'Again')), 'Again');
      keys.forget();
    });
  }

  test('conversation keys still being opened at sign-out are never kept for the next account', () async {
    final keys = E2ee(null);
    final stored = await _stored(), next = await _stored();
    final secret = SecretKeyData.random(length: 32).bytes;
    final locked = [
      for (var i = 0; i < 40; i++)
        {'chatId': 'chat$i', 'version': 1, 'key': await _lock(secret, stored['publicKey'] as String)},
    ];
    final cipher = await _scramble('chat0', secret, 'Private message');
    var account = stored;
    final asked = Completer<void>();
    keys.send = (method, path, [body]) async {
      if (path == '/api/me/keys') return {'key': account};
      if (path != '/api/me/chat-keys') throw ApiException(404, 'Not found.');
      if (account == next) return {'keys': []};
      scheduleMicrotask(() => asked.isCompleted ? null : asked.complete());
      return {'keys': locked};
    };
    final old = keys.unlockWith(_password);
    await asked.future;
    await Future<void>.delayed(Duration.zero); // the answer is in and its keys are being opened
    keys.forget();
    account = next;
    expect(await keys.unlockWith(_password), isTrue);
    expect(await old, isFalse);
    expect(await keys.decryptText('chat0', 1, cipher), isNull);
    keys.forget();
  });

  test('an unlock finishing after logout cannot restore saved keys or share them with the iOS extension', () async {
    final prefs = await SharedPreferences.getInstance();
    final keys = E2ee(prefs);
    final stored = await _stored();
    final pending = Completer<Map<String, dynamic>>();
    final requests = <String>[];
    keys.send = (method, path, [body]) async {
      requests.add(path);
      if (path == '/api/me/keys') return pending.future;
      return {};
    };
    keys.forget();
    final result = keys.unlockWith(_password);
    keys.forget();
    pending.complete({'key': stored});
    expect(await result, isFalse);
    expect(keys.unlocked || keys.needsPassword || keys.accountHasKey, isFalse);
    expect(await DeviceSecrets.read('e2ee.key'), isNull);
    expect(prefs.containsKey('e2ee.key'), isFalse);
    expect(requests, ['/api/me/keys']);
  });

  test('a previous startup cannot overwrite a more recent unlock or load a different account’s keys', () async {
    final prefs = await SharedPreferences.getInstance();
    final keys = E2ee(prefs);
    final initial = Completer<Map<String, dynamic>>();
    final called = Completer<void>();
    final stored = await _stored();
    keys.send = (method, path, [body]) async {
      if (path != '/api/me/keys') return {};
      if (!called.isCompleted) {
        called.complete();
        return initial.future;
      }
      return {'key': stored};
    };
    final old = keys.start();
    await called.future;
    keys.forget();
    expect(await keys.unlockWith(_password), isTrue);
    initial.complete({'key': null});
    await old;
    expect(keys.unlocked, isTrue);
    expect(keys.needsPassword, isFalse);
    expect(keys.accountHasKey, isTrue);
    expect(jsonDecode((await DeviceSecrets.read('e2ee.key'))!)['public'], stored['publicKey']);
    keys.forget();
  });

  // Timers fire a hundred times sooner, so the wait between two tries doesn't slow the tests.
  Future<void> quickly(Future<void> Function() body) => runZoned(body,
      zoneSpecification: ZoneSpecification(
        createTimer: (self, parent, zone, wait, run) => parent.createTimer(zone, wait ~/ 100, run),
      ));

  test('a server that couldn’t be asked about the key as the app opened doesn’t leave this device locked', () => quickly(() async {
    final prefs = await SharedPreferences.getInstance();
    final stored = await _stored();
    final before = E2ee(prefs)..send = (method, path, [body]) async => path == '/api/me/keys' ? {'key': stored} : {};
    expect(await before.unlockWith(_password), isTrue);
    final opened = E2ee(prefs);
    final failures = [for (var i = 0; i < 3; i++) i.isEven ? ApiException.unreachable() : ApiException(502, 'Restarting')];
    opened.send = (method, path, [body]) async {
      if (path == '/api/me/keys' && failures.isNotEmpty) throw failures.removeAt(0);
      return path == '/api/me/keys' ? {'key': stored} : {};
    };
    final unlocked = Completer<void>();
    opened.addListener(() => unlocked.isCompleted ? null : unlocked.complete());
    await expectLater(opened.start(), throwsA(isA<ApiException>()));
    expect(opened.needsPassword, isTrue);
    // Trying a password meanwhile doesn't end it.
    await expectLater(opened.unlockWith(_password), throwsA(isA<ApiException>()));
    await unlocked.future.timeout(const Duration(seconds: 100));
    expect(failures, isEmpty);
    expect(opened.unlocked, isTrue);
    expect(opened.needsPassword, isFalse);
    expect(opened.accountHasKey, isTrue);
    opened.forget();
  }));

  test('signing out, unlocking with the password or a refusal ends the tries for the saved key', () => quickly(() async {
    for (final (failure, stop) in <(ApiException, Future<void> Function(E2ee))>[
      (ApiException.unreachable(), (keys) async => keys.forget()),
      (ApiException.unreachable(), (keys) => keys.unlockWith(_password)),
      (ApiException(404, 'An older server'), (_) async {}),
    ]) {
      final stored = await _stored();
      final keys = E2ee(null);
      var asked = 0;
      keys.send = (method, path, [body]) async => ++asked == 1 ? throw failure : {'key': stored};
      await expectLater(keys.start(), throwsA(failure));
      await stop(keys);
      final after = asked;
      await Future<void>.delayed(const Duration(seconds: 8));
      expect(asked, after);
    }
  }));

  test('old key requests cannot be shared with a new session or replace its state', () async {
    final keys = E2ee(null);
    final previous = Completer<Map<String, dynamic>>();
    final current = Completer<Map<String, dynamic>>();
    var requests = 0;
    keys.send = (method, path, [body]) => ++requests == 1 ? previous.future : current.future;
    final first = keys.keyToSend('chat');
    keys.forget();
    final second = keys.keyToSend('chat');
    expect(requests, 2);
    previous.complete(_members(null));
    expect(await first, isNull);
    expect(keys.security, isEmpty);
    final third = keys.keyToSend('chat');
    expect(requests, 2);
    current.complete(_members(null));
    expect(await second, isNull);
    expect(await third, isNull);
    expect(keys.security['chat'], ChatSecurity.waitingForOthers);
  });

  test('an encrypted conversation stays locked if local key setup could not finish', () async {
    final api = Api('https://example.test', token: 'test');
    api.e2ee.remember('channel', 'chat');
    final stored = await _stored();
    api.e2ee.send = (method, path, [body]) async => _members(stored['publicKey'] as String);
    final sent = <String>[];
    await http.runWithClient(
      () async {
        await expectLater(api.sendMessage('channel', 'private'), throwsA(isA<ApiException>()));
      },
      () => MockClient((req) async {
        sent.add(req.body);
        return http.Response('{}', 400);
      }),
    );
    expect(sent, isEmpty);
    expect(api.e2ee.security['chat'], ChatSecurity.locked);
    expect(api.e2ee.needsPassword, isTrue);
  });

  test('a changed sign-in prevents even the first outgoing request while composing or editing', () async {
    final api = Api('https://example.test', token: 'start');
    final sent = <String>[];
    await http.runWithClient(
      () async {
        final results = [
          api.sendMessage('text', 'old account'),
          api.editMessage('old', 'old account', channelId: 'text'),
          api.uploadPicture('text', OutgoingPicture(Uint8List(64), 'image/png', 4, 4)),
          api.uploadFile('text', OutgoingFile(Uint8List(64), 'example.txt')),
          api.uploadFile('text', OutgoingFile(Uint8List(64), 'voice.wav', voice: true)),
        ];
        api.token = 'next';
        await Future.wait([for (final result in results) expectLater(result, throwsA(isA<ApiException>()))]);
      },
      () => MockClient((req) async {
        sent.add(req.body);
        return http.Response('{}', 400);
      }),
    );
    expect(sent, isEmpty);
  });

  test('a repeated DM list after signing back in still associates conversations with their encryption keys', () async {
    final api = Api('https://example.test', token: 'first');
    final page = jsonEncode({
      'dms': [
        {'id': 'chat', 'title': 'Test chat', 'ownerId': 'me', 'channelId': 'channel', 'members': []},
      ],
    });
    await http.runWithClient(() async {
      await api.dms();
      expect(api.e2ee.chatOf('channel'), 'chat');
      api.e2ee.forget();
      api.token = null;
      api.token = 'second';
      await api.dms();
      expect(api.e2ee.chatOf('channel'), 'chat');
    }, () => MockClient((_) async => http.Response(page, 200)));
  });
}
