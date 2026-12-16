import 'package:flutter_secure_storage/flutter_secure_storage.dart';

const _session = FlutterSecureStorage(
  iOptions: IOSOptions(accountName: 'Destinova.session', accessibility: KeychainAccessibility.unlocked_this_device),
);
// Only the key pair is visible to the notification extension. Its Keychain
// query must match this service, group and account (e2ee.key).
const _keys = FlutterSecureStorage(
  iOptions: IOSOptions(
    accountName: 'Destinova.encryption',
    groupId: 'group.com.destinovacall.app',
    // Allow encrypted previews while locked after the first unlock. The session stays unlocked-only.
    accessibility: KeychainAccessibility.first_unlock_this_device,
  ),
);

FlutterSecureStorage _storage(String name) => name == 'e2ee.key' ? _keys : _session;

Future<String?> read(String name) => _storage(name).read(key: name);

Future<void> save(String name, String? value) => _storage(name).write(key: name, value: value);
