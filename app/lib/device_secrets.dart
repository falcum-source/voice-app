import 'package:shared_preferences/shared_preferences.dart';

import 'secret_store_native.dart' if (dart.library.js_interop) 'secret_store_web.dart' as store;

/// Serialize changes so a delayed write can't resurrect a key after logout.
/// Storage failures leave the app usable in memory, never writing plaintext.
class DeviceSecrets {
  static Future<void>? _pending;

  static Future<void> save(String name, String? value) {
    final write = (_pending ?? Future<void>.value()).then((_) => store.save(name, value)).catchError((Object _) {
      // If replacing an entry failed, don't silently reuse the previous account.
      return store.save(name, null).catchError((Object _) {});
    });
    _pending = write;
    return write.whenComplete(() {
      if (identical(write, _pending)) _pending = null;
    });
  }

  static Future<String?> read(String name) async {
    await _pending;
    try {
      return await store.read(name);
    } catch (_) {
      return null;
    }
  }

  // Test-site guests have no recovery password. Verify each migration
  // before deleting the legacy copy and retry on the next launch if needed.
  static Future<bool> migrate(SharedPreferences prefs) async {
    for (final name in ['e2ee.key', 'token']) {
      if (!prefs.containsKey(name)) continue;
      final old = prefs.getString(name);
      await save(name, old);
      if (await read(name) != old || !await prefs.remove(name)) return false;
    }
    return true;
  }
}
