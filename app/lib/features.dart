// Feature switches (see server/features.mjs): a new feature can be in a live build but only on for the owners,
// Destinova's admins and people the owner picks, until the owner turns it on for everyone (Settings → Feature
// switches), with no new build. Code checks one with `Features.on('key')`; the switch itself is declared on the server
// (FEATURES in server/features.mjs). A key the server doesn't send is off.
import 'package:flutter/foundation.dart';

abstract final class Features {
  /// The keys that are on for the signed-in person. Listen to it to rebuild when they change.
  static final ValueNotifier<Set<String>> keys = ValueNotifier(const {});

  /// Whether the feature switch [key] is on for you.
  static bool on(String key) => keys.value.contains(key);

  /// Takes the server's list (`features` in GET /api/me or GET /api/features); anything else turns all off.
  static void take(Object? json) {
    final next = json is List
        ? {
            for (final k in json)
              if (k is String) k,
          }
        : <String>{};
    if (!setEquals(next, keys.value)) keys.value = Set.unmodifiable(next);
  }

  /// On signing out.
  static void clear() => take(null);
}
