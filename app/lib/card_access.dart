// Which card styles the app shows you (server/card-catalog.mjs, `cards` in GET /api/shop, shop or not): the owner
// keeps new batches hidden until they make them free or put them in the shop, and can hide a style that's out. The
// owners (ADMIN_EMAILS) and Destinova's admins see every style. See cardStyleShown in ui/card_styles.dart.
import 'package:flutter/foundation.dart';

@immutable
class CardAccess {
  const CardAccess({
    this.all = false,
    this.manage = false,
    this.hidden = const {},
    this.added = const {},
    this.known = false,
  });

  /// You see and use every style, hidden ones too: the owners and Destinova's admins (never a review account).
  final bool all;

  /// You change which are hidden, free or for sale (Settings → Admin → Cards): the owners.
  final bool manage;

  /// Styles the app has out that the owner hid (not ones you have).
  final Set<String> hidden;

  /// Styles of batches that aren't out yet that the owner made available (or that you have).
  final Set<String> added;

  /// Whether the server said (an older server doesn't: then nothing from a batch shows, the rest as before).
  final bool known;

  /// Yours now. Listen to it to rebuild when it changes.
  static final ValueNotifier<CardAccess> now = ValueNotifier(const CardAccess());

  /// Takes the server's `cards`; anything else is "nothing said".
  static void take(Object? json) {
    if (json is! Map) {
      if (now.value.known) now.value = const CardAccess();
      return;
    }
    Set<String> ids(Object? list) => {
      if (list is List)
        for (final id in list)
          if (id is String) id,
    };
    final next = CardAccess(
      all: json['all'] == true,
      manage: json['manage'] == true,
      hidden: ids(json['hidden']),
      added: ids(json['added']),
      known: true,
    );
    final was = now.value;
    if (was.all != next.all ||
        was.manage != next.manage ||
        !setEquals(was.hidden, next.hidden) ||
        !setEquals(was.added, next.added) ||
        !was.known) {
      now.value = next;
    }
  }

  /// On signing out.
  static void clear() => take(null);
}
